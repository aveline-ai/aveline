defmodule Aveline.Queries.Runner do
  @moduledoc """
  One run of a saved query against a workspace's connection (lifted from
  the Workshop's `Workshop.Queries.Runner`; docs/queries.md, "How a query
  runs"), never against the instance's own database. On one fresh
  connection, dialled for this run alone (`Aveline.Queries.Dial`):

      BEGIN                                    -- the prepare, alone
      SET TRANSACTION READ ONLY; SET LOCAL ... (the settings below)
      SAVEPOINT; PREPARE s_<tag> AS <the saved SQL>; RELEASE; DEALLOCATE s_<tag>
      ROLLBACK
      BEGIN                                    -- the run
      SET TRANSACTION READ ONLY
      SET LOCAL statement_timeout = <the run's timeout>
      SET LOCAL lock_timeout = '1s'
      SET LOCAL idle_in_transaction_session_timeout = <timeout + 5 s>
      SAVEPOINT
      SELECT <each row's JSON text while the running total is within 1 MB>
        FROM (<the saved SQL>) AS workshop_query LIMIT 1001     -- one prepared statement
      RELEASE, or ROLLBACK TO the savepoint after an error or a timeout
      SELECT pg_advisory_unlock_all()          -- session locks it took
      ROLLBACK

  Every statement of a transaction reaches one server connection, so a
  transaction pooler (pgbouncer in transaction mode) is supported.

  The statement goes through the extended protocol (a single unnamed
  prepared statement), which cannot carry a second statement; wrapped as
  a subquery, anything that is not a query is a syntax error before it
  runs. A read-only transaction refuses writes, `SELECT ... FOR UPDATE`
  and `nextval`; the rollback undoes any `set_config` and `pg_notify`;
  session advisory locks are released before the connection goes back.
  What the connection's role may still do in a read-only `SELECT` (read
  every table it can, call a function such as `pg_terminate_backend` on
  its own role's sessions) is the owner's to fence with the login they
  connect (docs/queries.md).

  Before it, `Aveline.Queries.Guard` (on the same connection, its answer
  kept a node per connection version): a role that could do more than
  read is refused with `{:off, sentence}` and nothing runs. The database
  bounds the bytes it sends (`Aveline.Queries.Rules.wrapped/2`), so a run
  brings about 1 MB into the instance at most, whatever the query builds.
  The connection is closed when the run ends (and dies with the run's
  task when `Aveline.Queries.Runs` kills an overrun).

  Answers `{:ok, result}` (columns, rows as JSON-safe cells, `truncated`,
  `ms`) or `{:error, sentence}`: the database's own message for an error
  in the query (its position too), never a stack trace or anything about
  the connection.
  """

  alias Aveline.Queries.{Dial, Guard}
  alias Aveline.Queries.Rules, as: Queries

  @doc """
  Run `sql` on `target` (a connection with its password; `guard_key` its
  `{id, version}`). Call it in the process that may die with the run (a
  task): the connection is linked to it.
  """
  @spec run(Dial.target(), term(), String.t(), String.t()) ::
          {:ok, map()} | {:error, String.t()} | {:off, String.t()}
  def run(target, guard_key, sql, tag) do
    if Queries.query_start?(sql),
      do: run_query(target, guard_key, sql, tag),
      else: {:error, Aveline.Queries.Refusal.not_a_query()}
  end

  defp run_query(target, guard_key, sql, tag) do
    # The remote is not trusted to keep to the cap: past the heap limit this
    # task (and its connection, which has the same limit) is killed, never
    # the node. Runs tells the waiters it was too large.
    Process.flag(:max_heap_size, Queries.max_heap())
    timeout = Queries.timeout_ms()
    started = System.monotonic_time(:millisecond)
    # A dial that fails makes the connection exit: heard as a message.
    Process.flag(:trap_exit, true)

    case Dial.open(target, timeout) do
      {:error, sentence} ->
        {:error, sentence}

      {:ok, pid, dialled} ->
        outcome =
          case Guard.check(guard_key, fn q, params -> Postgrex.query(pid, q, params) end, dialled.read_all) do
            {:off, sentence} -> {:off, sentence}
            {:ok, _warnings} -> transact(pid, sql, tag, timeout)
          end

        ms = System.monotonic_time(:millisecond) - started

        Dial.stop(
          pid,
          case outcome do
            {:off, sentence} -> {:off, sentence}
            {:error, {:ok, %{rows: rows}}} -> result(rows || [], ms, tag)
            {:error, {:error, error, offset}} -> {:error, sentence(error, timeout, offset)}
            {:prepare_failed, error, offset} -> {:error, sentence(error, timeout, offset)}
            _ -> {:error, "The query could not be run."}
          end
        )
    end
  rescue
    error -> {:error, sentence(error, Queries.timeout_ms(), 0)}
  catch
    :exit, _ -> {:error, "The database did not answer in time. Try again."}
  end

  defp transact(pid, sql, tag, timeout) do
    case prepared(pid, sql, tag, timeout) do
      :ok -> wrapped_run(pid, sql, tag, timeout)
      {:error, error, offset} -> {:prepare_failed, error, offset}
    end
  end

  # The run's settings, first in each transaction and only for it (`SET
  # TRANSACTION`, `SET LOCAL`): nothing is set on the session, so nothing
  # depends on a later transaction reaching the same server connection.
  #
  # `search_path` gets pg_catalog first (then the role's own path, so the
  # saved SQL's names still resolve): a function or operator the remote
  # defines in another schema cannot stand in for a catalogue one by name.
  # The wrapper names its schema everywhere besides (`Queries.wrapped/2`).
  defp settings!(conn, timeout) do
    Postgrex.query!(conn, "SET TRANSACTION READ ONLY", [])

    Postgrex.query!(
      conn,
      "SELECT pg_catalog.set_config('search_path', " <>
        "pg_catalog.concat('pg_catalog, ', pg_catalog.current_setting('search_path')), true)",
      []
    )

    Postgrex.query!(conn, "SET LOCAL statement_timeout = #{timeout}", [])
    Postgrex.query!(conn, "SET LOCAL lock_timeout = '1s'", [])
    Postgrex.query!(conn, "SET LOCAL idle_in_transaction_session_timeout = #{timeout + 5_000}", [])
  end

  @doc false
  # First the saved SQL alone, prepared and never executed (parsed and
  # analysed, not planned or run), in a short transaction of its own that
  # ends before the run's opens, so a lock analysis takes is gone in
  # milliseconds: one statement, or refused. Parsing alone, its
  # parentheses are balanced, so it cannot close the wrapper around it.
  #
  # A prepared statement is the session's and a ROLLBACK does not undo it,
  # so PREPARE and DEALLOCATE are in this one transaction (one server
  # connection, even behind a transaction pooler). A PREPARE that fails
  # leaves nothing (its savepoint is rolled back). A transaction killed
  # between the two leaves the name on that server connection until it
  # closes: the connection is dropped on a kill (and a pooler closes a
  # server connection whose client left mid-transaction), and the name is
  # random, so nothing could ever run or collide with it.
  @spec prepared(pid(), String.t(), String.t(), pos_integer()) :: :ok | {:error, term(), non_neg_integer()}
  def prepared(pid, sql, tag, timeout) do
    prepare = "PREPARE s_#{tag} AS "

    answer =
      Postgrex.transaction(
        pid,
        fn conn ->
          settings!(conn, timeout)

          case Postgrex.query(conn, prepare <> Queries.body(sql), [], timeout: timeout + 1_000, mode: :savepoint) do
            {:ok, _} ->
              Postgrex.query!(conn, "DEALLOCATE s_#{tag}", [])
              Postgrex.rollback(conn, :ok)

            {:error, error} ->
              Postgrex.rollback(conn, {:error, error, String.length(prepare)})
          end
        end,
        timeout: timeout + 2_000
      )

    case answer do
      {:error, :ok} -> :ok
      {:error, {:error, error, offset}} -> {:error, error, offset}
    end
  end

  # The run: every statement in one transaction, so one server connection
  # even behind a transaction pooler. The saved query runs under a
  # savepoint (`mode: :savepoint`): whether it answers, fails or is
  # cancelled by the statement timeout, the transaction is usable after
  # it, and `pg_advisory_unlock_all()` then releases any session-level
  # advisory lock the query took, before the final ROLLBACK (which does
  # not undo the unlock: advisory session locks are not transactional).
  defp wrapped_run(pid, sql, tag, timeout) do
    answer =
      Postgrex.transaction(
        pid,
        fn conn ->
          settings!(conn, timeout)

          outcome =
            case Postgrex.query(conn, Queries.wrapped(sql, tag), [], timeout: timeout + 1_000, mode: :savepoint) do
              {:ok, result} -> {:ok, result}
              {:error, error} -> {:error, error, String.length(Queries.wrapper_prefix(tag))}
            end

          Postgrex.query!(conn, "SELECT pg_catalog.pg_advisory_unlock_all()", [])
          Postgrex.rollback(conn, outcome)
        end,
        timeout: timeout + 2_000
      )

    answer
  end

  # A number in the row's JSON longer than 30 characters, or written with
  # an exponent, is kept as its text: no decoder ever meets 5,000 digits
  # or 1e6000. It becomes a string carrying a marker with 64 random bits,
  # fresh each run, and after decoding every string carrying that marker
  # becomes `{:number_text, text}` (a cell shows it as text; JSON inside a
  # cell writes it back as the number it was). A value in the data cannot
  # know the marker, so it cannot pass for one.
  @json_token ~r/"(?:[^"\\]++|\\.)*+"|-?[0-9][0-9.eE+\-]*+/

  defp as_text_numbers(text, marker) do
    Regex.replace(@json_token, text, fn
      "\"" <> _ = string ->
        string

      number ->
        if byte_size(number) > 30 or String.contains?(number, ["e", "E"]),
          do: Jason.encode!(marker <> number),
          else: number
    end)
  end

  defp numbers_back(s, marker) when is_binary(s) do
    case String.split(s, marker, parts: 2) do
      ["", number] -> {:number_text, number}
      _ -> s
    end
  end

  defp numbers_back(%Jason.OrderedObject{values: pairs} = o, marker),
    do: %{o | values: Enum.map(pairs, fn {k, v} -> {k, numbers_back(v, marker)} end)}

  defp numbers_back(l, marker) when is_list(l), do: Enum.map(l, &numbers_back(&1, marker))
  defp numbers_back(v, _), do: v

  # Each row came as its JSON text (the database counted the bytes; a
  # row past the cap came as null, `cut`). Names and order are the first
  # row's (a query of no rows shows no columns); values are decoded with
  # exact decimals.
  defp result(rows, ms, tag) do
    marker = "\u0000" <> tag <> ":"

    cut = Enum.any?(rows, fn [_, cut?] -> cut? end)
    texts = for [text, false] <- rows, is_binary(text), do: text
    truncated = cut or length(texts) > Queries.max_rows()

    decoded =
      texts
      |> Enum.take(Queries.max_rows())
      |> Enum.map(
        &(&1
          |> as_text_numbers(marker)
          |> Jason.decode!(objects: :ordered_objects, floats: :decimals)
          |> numbers_back(marker))
      )

    columns =
      case decoded do
        [%Jason.OrderedObject{values: pairs} | _] -> Enum.map(pairs, fn {k, _} -> k end)
        _ -> []
      end

    rows =
      Enum.map(decoded, fn %Jason.OrderedObject{values: pairs} ->
        Enum.map(pairs, fn {_, v} -> cell(v) end)
      end)

    answer = %{columns: columns, rows: rows, truncated: truncated, ms: ms}

    # A second line behind the database's bound: re-encoded (JSON text
    # quoted again), what arrived can grow, never past twice the cap.
    if byte_size(Jason.encode!(answer)) > 2 * Queries.max_result_bytes(),
      do: {:error, "The result is too large to show: choose fewer columns or rows."},
      else: {:ok, answer}
  end

  @doc """
  A value as JSON can carry it: a number stays a number (an integer past
  2^53, a decimal, NaN and the infinities go as text, so nothing loses
  precision silently); a date or time as ISO 8601; text as it is; bytes
  that are not text as `\\x` and hex; JSON and arrays as their JSON text;
  anything else as its printed form. Every text is cut at 2,000
  characters.
  """
  @spec cell(term()) :: term()
  def cell(nil), do: nil
  def cell(true), do: true
  def cell(false), do: false

  def cell(n) when is_integer(n),
    do: if(abs(n) <= 9_007_199_254_740_991, do: n, else: Integer.to_string(n))

  def cell(n) when is_float(n), do: n
  # A number from the row's JSON: a number when a float carries it
  # exactly (1.5), else its text (12.340, 1e400).
  def cell(%Decimal{} = d) do
    text = Decimal.to_string(d, :normal)

    try do
      case Float.parse(text) do
        {f, ""} -> if Float.to_string(f) == text, do: f, else: cut(text)
        _ -> cut(text)
      end
    rescue
      _ -> cut(text)
    end
  end

  def cell(%Date{} = d), do: Date.to_iso8601(d)
  def cell(%Time{} = t), do: Time.to_iso8601(t)
  def cell(%NaiveDateTime{} = t), do: NaiveDateTime.to_iso8601(t)
  def cell(%DateTime{} = t), do: DateTime.to_iso8601(t)

  def cell({:number_text, number}), do: cut(number)

  def cell(b) when is_binary(b) do
    cond do
      String.valid?(b) ->
        cut(b)

      byte_size(b) == 16 ->
        uuid(b)

      # Cut before encoding: never hex a large binary whole.
      true ->
        cut(
          "\\x" <>
            Base.encode16(binary_part(b, 0, min(byte_size(b), Queries.max_cell())), case: :lower)
        )
    end
  end

  def cell(%Jason.OrderedObject{} = v), do: v |> json() |> cut()
  def cell(v) when is_map(v) and not is_struct(v), do: v |> json() |> cut()
  def cell(v) when is_list(v), do: v |> json() |> cut()
  def cell(v) when is_atom(v), do: Atom.to_string(v)
  def cell(v), do: v |> printed() |> cut()

  defp json(v) do
    case Jason.encode(exact(v)) do
      {:ok, text} -> text
      _ -> printed(v)
    end
  end

  # JSON inside a row (a json column, an array, a composite) goes back
  # out as it came: its numbers as written, never as quoted text.
  defp exact(%Decimal{} = d), do: Jason.Fragment.new(Decimal.to_string(d))
  defp exact({:number_text, number}), do: Jason.Fragment.new(number)

  defp exact(%Jason.OrderedObject{values: pairs} = o),
    do: %{o | values: Enum.map(pairs, fn {k, v} -> {k, exact(v)} end)}

  defp exact(l) when is_list(l), do: Enum.map(l, &exact/1)
  defp exact(v), do: v

  defp printed(v) do
    if String.Chars.impl_for(v), do: to_string(v), else: inspect(v, limit: 50)
  end

  # A cut that landed inside a character: back to the last whole one.
  defp valid_prefix(bytes) do
    if String.valid?(bytes),
      do: bytes,
      else: valid_prefix(binary_part(bytes, 0, byte_size(bytes) - 1))
  end

  defp uuid(<<a::binary-4, b::binary-2, c::binary-2, d::binary-2, e::binary-6>>),
    do: Enum.map_join([a, b, c, d, e], "-", &Base.encode16(&1, case: :lower))

  defp cut(text) when byte_size(text) > 4 * 2_000 + 4,
    do: text |> binary_part(0, 4 * Queries.max_cell()) |> valid_prefix() |> cut()

  defp cut(text) do
    if String.length(text) > Queries.max_cell(),
      do: String.slice(text, 0, Queries.max_cell()) <> "…",
      else: text
  end

  # What a reader is told. The database's own words for a mistake in the
  # query (and where, by position) help its author; nothing else is said:
  # no stack, no host, no credentials, no internal state.
  defp sentence(%Postgrex.Error{postgres: %{code: :query_canceled}}, timeout, _),
    do: "The query ran past #{timeout} ms and was stopped."

  defp sentence(%Postgrex.Error{postgres: %{code: :lock_not_available}}, _, _),
    do: "The query waited too long for a lock and was stopped."

  defp sentence(%Postgrex.Error{postgres: %{message: message} = pg}, _, offset) do
    at = if pg[:position], do: " (at character #{position(pg[:position], offset)})", else: ""
    String.slice(message, 0, 500) <> at
  end

  defp sentence(%DBConnection.ConnectionError{}, _, _),
    do: "The database did not answer in time. Try again."

  defp sentence(_, _, _), do: "The query could not be run."

  # The wrapper's first line comes before the saved SQL: positions count
  # from the saved SQL's own first character.
  defp position(p, offset) when is_binary(p) do
    case Integer.parse(p) do
      {n, _} -> max(n - offset, 1)
      _ -> p
    end
  end

  defp position(p, offset) when is_integer(p), do: max(p - offset, 1)
  defp position(p, _), do: p
end
