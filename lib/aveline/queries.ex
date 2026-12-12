defmodule Aveline.Queries do
  @moduledoc """
  A workspace's connections and saved queries: the doors (lifted from the
  Workshop's `Workshop.Handlers.Queries`; docs/api.md, "Queries"), the
  same for people (any member) and both kinds of agent, but where noted:

      GET  connections                   the connections, by name (owners also read each URL template)
      POST connections                   an owner: {name, description, url, password, why?}
      POST connections/:name             an owner: {description?, url?, why?}
      POST connections/:name/password    an owner: {password, why?} (a rotation)
      POST connections/:name/delete      an owner: {why?} (refused while a query names it)
      POST connections/:name/test        an owner: dial it and ask the guard, now
      GET  queries                       the list, by name
      GET  queries/:name?v=              a query, current or one version
      GET  queries/:name/history?before= its versions, newest first
      GET  queries/:name/docs            the docs whose charts name it
      POST queries                       {name, description, connection, sql, why}
      POST queries/:name                 a new version {base, why, description?, sql?, connection?}
      POST queries/:name/restore         {version, why}
      POST queries/:name/delete, /undelete {why}
      POST queries/:name/run             {fresh?}: its rows, on its connection

  Agents reach the queries' doors and `GET connections`; the connection's
  writes are an owner's in a browser alone (a member and an agent are told
  the address is not there). A password is never returned by any door
  after it is saved. An agent's answer carrying a query's SQL or its rows
  has `note`. Every version records who wrote it (a person and their role
  then, or an agent and the person behind it), when and why.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1, invalid: 1]

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{Json, Limiter, People, Rules, Scope}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Queries.{Connections, Dial, Guard, Runner, Runs, Store}
  alias Aveline.Queries.Rules, as: Queries

  @type who :: Aveline.Docs.who()
  @type answer :: Json.answer()

  @max_int 2_147_483_647

  defp actor({:person, user_id, role}), do: {:user, user_id, Aveline.Workspaces.Rules.role_name(role)}
  defp actor({:agent, %Agent{} = agent}), do: {:agent, agent}

  defp key({:person, id, _}), do: "user:" <> id
  defp key({:agent, %Agent{id: id}}), do: "agent:#{id}"

  defp note({:agent, _}), do: [{"note", Queries.note()}]
  defp note(_), do: []

  defp may_write({:person, user_id, _}), do: People.acting(user_id)
  defp may_write({:agent, _}), do: :ok

  defp cap({:person, _, _}), do: Docs.person_day()
  defp cap({:agent, %Agent{kind: "builder"}}), do: Docs.builder_day()
  defp cap({:agent, _}), do: Docs.deployer_day()

  # An owner, and the deployer, can act on a connection: they read why a
  # connection's queries are off; everyone else reads that they are.
  defp owner_side?({:person, _, :owner}), do: true
  defp owner_side?({:agent, %Agent{kind: "deployer"}}), do: true
  defp owner_side?(_), do: false

  defp off_sentence(who, full),
    do: if(owner_side?(who), do: full, else: "Queries on this connection are switched off.")

  # ---------- Connections ----------

  @doc "`GET connections`: `{connections}`, by name; owners also read each URL template and why."
  @spec connections_json(Scope.t(), who()) :: answer()
  def connections_json(scope, who) do
    {:ok, ok(note(who) ++ [{"connections", Enum.map(Connections.list(scope), &connection_json(&1, who))}])}
  end

  defp connection_json(c, who) do
    object(
      [
        {"name", c.name},
        {"description", c.description},
        {"host", c.host},
        {"port", c.port},
        {"database", c.database},
        {"queries", c.queries},
        {"version", c.version},
        {"by", by_json(c.by)},
        {"at_ms", c.at_ms}
      ] ++
        if(match?({:person, _, :owner}, who),
          do: [{"url", c.url}, {"why", c.why}, {"has_password", c.has_password}],
          else: []
        )
    )
  end

  # The connection's writes: an owner in a browser, else the unknown answer.
  defp owner(who) do
    case who do
      {:person, user_id, :owner} -> {:ok, user_id}
      _ -> {:error, Rules.not_found()}
    end
  end

  @doc "`POST connections {name, description, url, password, why?}`: an owner's. `{connection}`."
  @spec create_connection_json(Scope.t(), who(), term()) :: answer()
  def create_connection_json(scope, who, body) do
    with {:ok, user_id} <- owner(who),
         :ok <- People.acting(user_id),
         {:ok, f} <- valid(Queries.check_connection(body)) do
      case Connections.create(scope, f, user_id) do
        {:ok, c} -> {:ok, ok([{"connection", connection_json(c, who)}])}
        {:error, :taken} -> {:error, {:conflict, "taken", "A connection has that name already."}}
        {:error, :no_key} -> key_refusal(:no_key)
      end
    end
  end

  @doc "`POST connections/:name {description?, url?, why?}`: an owner's; the password stays. `{connection}`."
  @spec update_connection_json(Scope.t(), who(), term(), term()) :: answer()
  def update_connection_json(scope, who, name, body) do
    with {:ok, user_id} <- owner(who),
         :ok <- People.acting(user_id),
         %{} = body <- (is_map(body) && body) || {:error, invalid("That is not a request.")},
         %{} = current <- (Queries.name?(name) && Connections.get(scope, name)) || {:error, Rules.not_found()},
         {:ok, description} <- valid(Queries.check_description(Map.get(body, "description", current.description))),
         url = Map.get(body, "url", current.url),
         {:ok, parsed} <- valid(Queries.check_template(url)),
         {:ok, why} <- valid(Docs.check_why(body["why"] || "Changed.")) do
      fields = Map.merge(parsed, %{description: description, url: String.trim(url), why: why})

      case Connections.update(scope, name, fields, user_id) do
        {:ok, c} -> {:ok, ok([{"connection", connection_json(c, who)}])}
        {:error, :not_found} -> {:error, Rules.not_found()}
      end
    end
  end

  @doc "`POST connections/:name/password {password, why?}`: an owner rotates it. `{connection}`."
  @spec rotate_json(Scope.t(), who(), term(), term()) :: answer()
  def rotate_json(scope, who, name, body) do
    with {:ok, user_id} <- owner(who),
         :ok <- People.acting(user_id),
         %{} = body <- (is_map(body) && body) || {:error, invalid("That is not a request.")},
         true <- Queries.name?(name) || {:error, Rules.not_found()},
         {:ok, password} <- valid(Queries.check_password(body["password"])),
         {:ok, why} <- valid(Docs.check_why(body["why"] || "Password rotated.")) do
      case Connections.rotate(scope, name, password, user_id, why) do
        {:ok, c} -> {:ok, ok([{"connection", connection_json(c, who)}])}
        {:error, :not_found} -> {:error, Rules.not_found()}
        {:error, :no_key} -> key_refusal(:no_key)
      end
    end
  end

  @doc "`POST connections/:name/delete {why?}`: an owner's; refused while a current query names it. `{}`."
  @spec delete_connection_json(Scope.t(), who(), term(), term()) :: answer()
  def delete_connection_json(scope, who, name, body) do
    with {:ok, user_id} <- owner(who),
         :ok <- People.acting(user_id),
         true <- Queries.name?(name) || {:error, Rules.not_found()},
         {:ok, why} <- valid(Docs.check_why((is_map(body) && body["why"]) || "Deleted.")) do
      case Connections.delete(scope, name, user_id, why) do
        :ok ->
          {:ok, ok([])}

        {:error, :not_found} ->
          {:error, Rules.not_found()}

        {:error, {:in_use, n}} ->
          {:error,
           {:conflict, "in_use",
            "#{n} saved #{if n == 1, do: "query reads", else: "queries read"} it: change them first."}}
      end
    end
  end

  @doc """
  `POST connections/:name/test`: an owner dials the connection now and
  asks the guard: `{test: {reachable, tls, off, warnings, server, error}}`.
  Nothing is kept but what the next run would learn anyway.
  """
  @spec test_connection_json(Scope.t(), who(), term()) :: answer()
  def test_connection_json(scope, who, name) do
    with {:ok, user_id} <- owner(who),
         :ok <- allow([{"query_test:" <> user_id <> ":minute", 10, 60}]),
         %{} = c <- (Queries.name?(name) && Connections.get(scope, name)) || {:error, Rules.not_found()},
         {:ok, password} <- secret(scope, c.id) do
      target = %{host: c.host, port: c.port, database: c.database, url: c.url, password: password}

      # The same slots as runs (Runs: two a node, one a workspace), so
      # tests cannot pile up memory against a hostile server; never cached.
      key = {scope.workspace_id, :test, c.id, make_ref()}

      case Runs.run(key, fn -> {:ok, test_dial(target)} end, true, "test:" <> user_id) do
        {:ok, report, _at} -> {:ok, test_answer(report)}
        {:error, sentence, _at} -> {:ok, test_answer(failed_test(sentence))}
        :busy -> {:error, {:limited, "queries_busy", "Other queries or tests are running. Try again in a moment.", 2}}
        :limited -> {:error, {:limited, "queries_limited", "Too many tests for now. Try again in a minute.", 60}}
      end
    end
  end

  # A test the node stopped: killed at its heap limit (too large), or past
  # its time.
  defp failed_test(sentence) do
    error =
      if sentence == Queries.too_large(), do: sentence, else: "The database did not answer in time."

    %{reachable: false, tls: false, off: nil, warnings: [], server: nil, error: error}
  end

  defp test_answer(report) do
    ok([
      {"test",
       object([
         {"reachable", report.reachable},
         {"tls", report.tls},
         {"off", report.off},
         {"warnings", report.warnings},
         {"server", report.server},
         {"error", report.error}
       ])}
    ])
  end

  defp test_dial(target) do
    # Bounded like a run (Queries.max_heap/0): a server's flood kills this task.
    Process.flag(:max_heap_size, Queries.max_heap())
    Process.flag(:trap_exit, true)

    case Dial.open(target, Queries.timeout_ms()) do
      {:error, sentence} ->
        %{reachable: false, tls: false, off: nil, warnings: [], server: nil, error: sentence}

      {:ok, pid, tls?} ->
        guard = Guard.ask_now(fn q, params -> Postgrex.query(pid, q, params) end)

        server =
          case Postgrex.query(pid, "SHOW server_version", []) do
            {:ok, %{rows: [[v]]}} when is_binary(v) -> String.slice(v, 0, 80)
            _ -> nil
          end

        Dial.stop(pid, %{
          reachable: true,
          tls: tls?,
          off: match?({:off, _}, guard) && elem(guard, 1),
          warnings: if(match?({:ok, _}, guard), do: elem(guard, 1), else: []),
          server: server,
          error: nil
        })
    end
  end

  defp allow(buckets) do
    case Limiter.allow(buckets) do
      :ok -> :ok
      refused -> {:error, People.limited(refused)}
    end
  end

  # ---------- Reads ----------

  @doc "`GET queries`: `{queries, off, warnings}` (`off`, `warnings`: the Workshop's fields; per connection now, so null and [])."
  @spec list_json(Scope.t(), who()) :: answer()
  def list_json(scope, who) do
    {:ok,
     ok(
       note(who) ++
         [{"queries", Enum.map(Store.list(scope, Queries.page()), &item_json/1)}, {"off", nil}, {"warnings", []}]
     )}
  end

  @spec get_json(Scope.t(), who(), term(), term()) :: answer()
  def get_json(scope, who, name, v) do
    with {:ok, query} <- find(scope, name, v) do
      {:ok, ok(note(who) ++ [{"query", query_json(query)}])}
    end
  end

  defp find(scope, name, v) when v in [nil, ""] do
    case Queries.name?(name) && Store.current(scope, name) do
      %{} = q -> {:ok, q}
      _ -> {:error, Rules.not_found()}
    end
  end

  defp find(scope, name, v) do
    with true <- Queries.name?(name),
         {:ok, n} when n <= @max_int <- Rules.parse_bounded(v),
         %{} = q <- Store.version(scope, name, n) do
      {:ok, q}
    else
      _ -> {:error, Rules.not_found()}
    end
  end

  @spec history_json(Scope.t(), who(), term(), term()) :: answer()
  def history_json(scope, who, name, before) do
    with {:ok, current} <- find(scope, name, nil) do
      before =
        case before && Rules.parse_bounded(before) do
          {:ok, n} when n <= @max_int -> n
          _ -> 0
        end

      page = Store.history(scope, name, before, Queries.history_page() + 1)
      more? = length(page) > Queries.history_page()
      page = Enum.take(page, Queries.history_page())

      {:ok,
       ok(
         note(who) ++
           [
             {"query", object([{"name", current.name}, {"latest", current.version}, {"deleted", current.deleted}])},
             {"versions", Enum.map(page, &query_json/1)},
             {"more", if(more?, do: List.last(page).version)}
           ]
       )}
    end
  end

  @spec docs_json(Scope.t(), who(), term()) :: answer()
  def docs_json(scope, who, name) do
    with {:ok, _} <- find(scope, name, nil) do
      docs = Enum.map(Store.docs_using(scope, name), &object([{"slug", &1.slug}, {"title", &1.title}]))
      {:ok, ok(note(who) ++ [{"docs", docs}])}
    end
  end

  # ---------- Writes ----------

  defp connection_field(scope, raw) do
    case is_binary(raw) && Queries.name?(raw) && Connections.get(scope, raw) do
      %{id: id} -> {:ok, id}
      _ -> {:error, invalid("Name a connection of this workspace (`connection`).")}
    end
  end

  @spec create_json(Scope.t(), who(), term()) :: answer()
  def create_json(scope, who, body) do
    with %{} <- body || {:error, invalid("That is not a request.")},
         :ok <- may_write(who),
         {:ok, name} <- valid(Queries.check_name(body["name"])),
         {:ok, description} <- valid(Queries.check_description(body["description"])),
         {:ok, connection_id} <- connection_field(scope, body["connection"]),
         {:ok, sql} <- valid(Queries.check_sql(body["sql"])),
         {:ok, why} <- valid(Queries.check_why(body["why"])) do
      scope
      |> Store.create(
        %{name: name, description: description, sql: sql, connection_id: connection_id, why: why},
        actor(who),
        cap(who)
      )
      |> written(who)
    end
  end

  @spec save_json(Scope.t(), who(), term(), term()) :: answer()
  def save_json(scope, who, name, body) do
    with %{} <- body || {:error, invalid("That is not a request.")},
         :ok <- may_write(who),
         {:ok, base} <- whole(body["base"], "Name the version you read (`base`)."),
         {:ok, why} <- valid(Queries.check_why(body["why"])),
         {:ok, fields} <- fields(scope, body) do
      next(scope, who, name, base, fn current ->
        if current.deleted, do: {:error, deleted_error()}, else: {:ok, Map.put(fields, :why, why)}
      end)
    end
  end

  defp fields(scope, body) do
    checks = [
      {"description", :description, &valid(Queries.check_description(&1))},
      {"sql", :sql, &valid(Queries.check_sql(&1))},
      {"connection", :connection_id, &connection_field(scope, &1)}
    ]

    Enum.reduce_while(checks, {:ok, %{}}, fn {k, field, check}, {:ok, acc} ->
      if Map.has_key?(body, k) do
        case check.(body[k]) do
          {:ok, v} -> {:cont, {:ok, Map.put(acc, field, v)}}
          {:error, e} -> {:halt, {:error, e}}
        end
      else
        {:cont, {:ok, acc}}
      end
    end)
  end

  @spec restore_json(Scope.t(), who(), term(), term()) :: answer()
  def restore_json(scope, who, name, body) do
    with %{} <- body || {:error, invalid("That is not a request.")},
         :ok <- may_write(who),
         {:ok, why} <- valid(Queries.check_why(body["why"])),
         {:ok, n} <- whole(body["version"], "Name the version to restore."),
         %{} = old <- (Queries.name?(name) && Store.version(scope, name, n)) || {:error, Rules.not_found()} do
      next(scope, who, name, nil, fn current ->
        if old.version == current.version,
          do: {:error, invalid("That is the current version already.")},
          else:
            {:ok,
             %{description: old.description, sql: old.sql, connection_id: old.connection_id, deleted: false, why: why}}
      end)
    end
  end

  @spec delete_json(Scope.t(), who(), term(), term(), boolean()) :: answer()
  def delete_json(scope, who, name, body, deleted?) do
    with %{} <- body || {:error, invalid("That is not a request.")},
         :ok <- may_write(who),
         {:ok, why} <- valid(Queries.check_why(body["why"])) do
      next(scope, who, name, nil, fn current ->
        if current.deleted == deleted?,
          do:
            {:error,
             {:conflict, "unchanged",
              if(deleted?, do: "That query is deleted already.", else: "That query is not deleted.")}},
          else: {:ok, %{deleted: deleted?, why: why}}
      end)
    end
  end

  defp next(scope, who, name, base, change) do
    with true <- Queries.name?(name) || {:error, Rules.not_found()} do
      case Store.next(scope, name, base, actor(who), cap(who), change) do
        {:ok, q} ->
          written({:ok, q}, who)

        {:error, :not_found} ->
          {:error, Rules.not_found()}

        {:error, {:changed, current}} ->
          {:error,
           {:conflict, "changed",
            "This query changed since version #{base}: it is at version #{current} now. Read it again.",
            [{"current", current}]}}

        {:error, e} ->
          {:error, write_error(e)}
      end
    end
  end

  defp written({:ok, q}, who), do: {:ok, ok(note(who) ++ [{"query", query_json(q)}])}
  defp written({:error, e}, _), do: {:error, write_error(e)}

  defp write_error(:taken), do: {:conflict, "taken", "A query has that name already."}

  defp write_error({:over_cap, cap}),
    do: {:limited, "docs_budget", "#{cap} query versions a day for each writer. Try again tomorrow.", 3600}

  defp write_error(e), do: e

  defp deleted_error, do: {:conflict, "deleted", "That query is deleted: undelete it first."}

  defp whole(n, _) when is_integer(n) and n > 0 and n <= @max_int, do: {:ok, n}

  defp whole(raw, sentence) when is_binary(raw) do
    case Rules.parse_bounded(raw) do
      {:ok, n} when n > 0 and n <= @max_int -> {:ok, n}
      _ -> {:error, invalid(sentence)}
    end
  end

  defp whole(_, sentence), do: {:error, invalid(sentence)}

  defp valid({:ok, v}), do: {:ok, v}
  defp valid({:error, s}), do: {:error, invalid(s)}

  # ---------- Running ----------

  @doc """
  `POST queries/:name/run {fresh?}`: `{run: {name, version, connection,
  columns, rows, truncated, ms, at_ms}}`, or `{run: {name, version,
  error, at_ms}}` for a query that failed (a 200: the failure is the
  query's). A deleted query, or one whose connection is gone, answers 409;
  a full node 429 `queries_busy`; a connection the guard refuses 409
  `queries_off`.
  """
  @spec run_json(Scope.t(), who(), term(), term()) :: answer()
  def run_json(scope, who, name, body) do
    fresh? = is_map(body) and body["fresh"] == true

    with :ok <- may_run(who, fresh?),
         {:ok, q} <- find(scope, name, nil),
         :ok <- if(q.deleted, do: {:error, {:conflict, "deleted", "That query is deleted."}}, else: :ok),
         %{deleted: false} = c <- Connections.by_id(scope, q.connection_id) || {:error, Rules.not_found()},
         {:ok, password} <- secret(scope, c.id) do
      target = %{host: c.host, port: c.port, database: c.database, url: c.url, password: password}

      tag = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
      run_key = {scope.workspace_id, c.id, c.version, q.base_id, q.version}
      job = fn -> Runner.run(target, {c.id, c.version}, q.sql, tag) end

      case Runs.run(run_key, job, fresh?, scope.workspace_id <> ":" <> key(who)) do
        {:ok, result, at} ->
          {:ok, ok(note(who) ++ [{"run", result_json(q, result, at)}])}

        {:error, sentence, at} ->
          {:ok,
           ok(
             note(who) ++
               [
                 {"run",
                  object([
                    {"name", q.name},
                    {"version", q.version},
                    {"connection", q.connection},
                    {"error", sentence},
                    {"at_ms", at}
                  ])}
               ]
           )}

        :busy ->
          {:error, {:limited, "queries_busy", "Other queries are running. Try again in a moment.", 2}}

        :limited ->
          {:error,
           {:limited, "queries_limited", "You have run a lot of queries this minute. Try again in a minute.", 60}}

        {:off, sentence} ->
          {:error, {:conflict, "queries_off", off_sentence(who, sentence)}}
      end
    else
      %{deleted: true} ->
        {:error, {:conflict, "connection_gone", "That query's connection was deleted: choose another."}}

      other ->
        other
    end
  end

  # A connection's password for a dial, or the sentence an owner acts on.
  defp secret(scope, id) do
    case Connections.password(scope, id) do
      {:ok, password} -> {:ok, password}
      {:error, :gone} -> {:error, Rules.not_found()}
      {:error, why} -> key_refusal(why)
    end
  end

  defp key_refusal(why), do: {:error, {:conflict, "connections_key", Connections.key_sentence(why)}}

  defp may_run(who, fresh?) do
    # Runs and running time are counted where a run really runs
    # (`Aveline.Queries.Runs`); here only the presses of Run again.
    buckets = if fresh?, do: [{"query_fresh:" <> key(who) <> ":minute", Queries.fresh_per_minute(), 60}], else: []

    case Limiter.allow(buckets) do
      :ok -> :ok
      _refused -> {:error, {:limited, "queries_limited", "Too many runs for now. Try again in a minute.", 60}}
    end
  end

  defp result_json(q, result, at) do
    object([
      {"name", q.name},
      {"version", q.version},
      {"connection", q.connection},
      {"columns", result.columns},
      {"rows", result.rows},
      {"truncated", result.truncated},
      {"ms", result.ms},
      {"at_ms", at}
    ])
  end

  # ---------- JSON ----------

  defp by_json(by),
    do:
      object([
        {"kind", by.kind},
        {"id", by.id},
        {"name", by.name},
        {"role_at_write", by[:role]},
        {"agent_key_id", by[:agent_key_id]},
        {"for", by[:for] && object([{"id", by.for.id}, {"name", by.for.name}])}
      ])

  defp query_json(q) do
    object([
      {"name", q.name},
      {"description", q.description},
      {"sql", q.sql},
      {"connection", q.connection},
      {"connection_gone", q.connection_gone},
      {"version", q.version},
      {"latest", q.latest},
      {"deleted", q.deleted},
      {"why", q.why},
      {"by", by_json(q.by)},
      {"at_ms", q.at_ms}
    ])
  end

  defp item_json(q) do
    object([
      {"name", q.name},
      {"description", q.description},
      {"connection", q.connection},
      {"version", q.version},
      {"deleted", q.deleted},
      {"docs", q.docs},
      {"by", by_json(q.by)},
      {"at_ms", q.at_ms}
    ])
  end
end
