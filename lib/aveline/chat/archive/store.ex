defmodule Aveline.Chat.Archive.Store do
  @moduledoc """
  The rows of the archive card and of a thread's record (the rules are
  `Aveline.Chat.Archive.Rules`). Every statement is scoped to the
  workspace. A card rides on a text message; a person's tap is a person's
  text message; neither is ever an approval, and nothing here writes a
  `messages.approval_state`.

  Every write that changes a card holds the thread's transaction lock
  (`lock/2`) and reads the card `FOR UPDATE`, so of a tap and an agent's
  update at the same moment one lands first and the other decides on what
  it left.
  """

  alias Aveline.Chat.Archive.Card.{Edit, Fill}
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Repo

  @now "(now() AT TIME ZONE 'UTC')"
  @live "('checking', 'ready', 'not_ready')"

  @type post :: (-> {:ok, map()} | {:error, term()})

  defp lock(scope, thread_id) do
    Repo.query!("SELECT pg_advisory_xact_lock($1)", [
      :erlang.phash2({:aveline_archive, scope.workspace_id, thread_id})
    ])
  end

  # ---------- Cards ----------

  @cols "c.id, c.thread_id, c.message_id, c.request_message_id, c.answer_message_id, c.state, " <>
          "c.asked_by::text, (SELECT u.username FROM users u WHERE u.id = c.asked_by), " <>
          "c.summary, c.questions, c.open_items, " <>
          "(extract(epoch from c.inserted_at) * 1000)::bigint, " <>
          "(extract(epoch from c.filled_at) * 1000)::bigint, " <>
          "c.answered_by::text, (SELECT u.username FROM users u WHERE u.id = c.answered_by), c.answered_role, " <>
          "(extract(epoch from c.closed_at) * 1000)::bigint, " <>
          "(SELECT t.archived_at IS NOT NULL FROM threads t WHERE t.workspace_id = c.workspace_id AND t.id = c.thread_id), " <>
          "ARRAY(SELECT r.version FROM releases r WHERE r.workspace_id = c.workspace_id " <>
          "AND c.thread_id = ANY(r.thread_ids) ORDER BY r.number)"

  defp row([
         id,
         thread_id,
         message_id,
         request_id,
         answer_id,
         state,
         asked_id,
         asked_name,
         summary,
         questions,
         open,
         asked_ms,
         filled_ms,
         answered_id,
         answered_name,
         answered_role,
         closed_ms,
         thread_archived,
         releases
       ]) do
    %{
      id: id,
      thread_id: thread_id,
      message_id: message_id,
      request_message_id: request_id,
      answer_message_id: answer_id,
      state: state,
      asked_by: asked_id && %{id: asked_id, name: asked_name},
      summary: summary,
      questions: decode(questions) || [],
      open: decode(open) || [],
      asked_ms: asked_ms,
      filled_ms: filled_ms,
      answered_by: answered_id && %{id: answered_id, name: answered_name, role: answered_role},
      closed_ms: closed_ms,
      thread_archived: thread_archived == true,
      releases: releases
    }
  end

  defp decode(v) when is_binary(v), do: Jason.decode!(v)
  defp decode(v), do: v

  @doc "A card of the workspace by id, or nil."
  @spec get(Scope.t(), integer()) :: map() | nil
  def get(scope, id) do
    Store.run!(scope, "SELECT #{@cols} FROM archive_cards c WHERE c.workspace_id = $W AND c.id = $1", [id]).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc "The thread's live card (checking, ready or not ready), or nil."
  @spec live(Scope.t(), integer()) :: map() | nil
  def live(scope, thread_id) do
    Store.run!(
      scope,
      "SELECT #{@cols} FROM archive_cards c WHERE c.workspace_id = $W AND c.thread_id = $1 AND c.state IN #{@live}",
      [thread_id]
    ).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc "The cards these messages carry, asked for or answered."
  @spec of_messages(Scope.t(), [integer()]) :: [map()]
  def of_messages(_scope, []), do: []

  def of_messages(scope, ids) do
    Store.run!(
      scope,
      "SELECT #{@cols} FROM archive_cards c WHERE c.workspace_id = $W " <>
        "AND (c.message_id = ANY($1) OR c.request_message_id = ANY($1) OR c.answer_message_id = ANY($1))",
      [ids]
    ).rows
    |> Enum.map(&row/1)
  end

  # The thread's live card, its row held.
  defp live_locked(scope, thread_id) do
    case Store.run!(
           scope,
           "SELECT c.id FROM archive_cards c WHERE c.workspace_id = $W AND c.thread_id = $1 " <>
             "AND c.state IN #{@live} FOR UPDATE",
           [thread_id]
         ).rows do
      [[id]] -> get(scope, id)
      [] -> nil
    end
  end

  # Whether the thread is archived, its row held (`FOR SHARE`). Asked only
  # after the transaction's own post, which holds the row already: a post
  # takes the account's lock and then the thread's row, so nothing here
  # may hold the row before a post asks for that lock.
  defp archived?(scope, thread_id) do
    Store.run!(
      scope,
      "SELECT t.archived_at IS NOT NULL FROM threads t WHERE t.workspace_id = $W AND t.id = $1 FOR SHARE",
      [thread_id]
    ).rows == [[true]]
  end

  defp open!(scope, thread_id), do: if(archived?(scope, thread_id), do: Repo.rollback(:archived), else: :ok)

  @doc """
  A person asks ("Archive?"): in one transaction, holding the thread's
  lock, their message posted (`post`) and a checking card made on it.
  `{:ok, card, message}`; `{:error, {:live, card}}` when the thread has a
  live card already (nothing is written); `{:error, :archived}` when the
  thread is archived.
  """
  @spec request(Scope.t(), integer(), String.t(), post()) :: {:ok, map(), map()} | {:error, term()}
  def request(scope, thread_id, user_id, post) do
    Repo.transaction(fn ->
      lock(scope, thread_id)

      case live_locked(scope, thread_id) do
        nil ->
          case post.() do
            {:ok, message} ->
              open!(scope, thread_id)

              [[id]] =
                Store.run!(
                  scope,
                  "INSERT INTO archive_cards (workspace_id, thread_id, message_id, request_message_id, state, " <>
                    "asked_by, inserted_at) VALUES ($W, $1, $2, $2, 'checking', $3::text::uuid, #{@now}) RETURNING id",
                  [thread_id, message.id, user_id]
                ).rows

              {get(scope, id), message}

            {:error, e} ->
              Repo.rollback(e)
          end

        card ->
          Repo.rollback({:live, card})
      end
    end)
    |> case do
      {:ok, {card, message}} -> {:ok, card, message}
      error -> error
    end
  end

  @doc """
  An agent answers the thread's live card, or offers one where there is
  none: in one transaction, holding the thread's lock, its message posted
  (`post`) and the card filled and moved onto it. `{:ok, card, message,
  was}`: `was` is the message the card stood on before (nil: a new card).
  `{:error, :archived}` on an archived thread.
  """
  @spec fill(Scope.t(), integer(), integer(), Fill.t(), post()) ::
          {:ok, map(), map(), integer() | nil} | {:error, term()}
  def fill(scope, thread_id, agent_id, %Fill{} = fill, post) do
    Repo.transaction(fn ->
      lock(scope, thread_id)
      live = live_locked(scope, thread_id)

      case post.() do
        {:ok, message} ->
          open!(scope, thread_id)
          params = [message.id, Atom.to_string(fill.state), fill.summary, fill.questions, fill.open, agent_id]

          id =
            case live do
              nil ->
                [[id]] =
                  Store.run!(
                    scope,
                    "INSERT INTO archive_cards (workspace_id, thread_id, message_id, state, summary, questions, " <>
                      "open_items, filled_agent_id, filled_at, inserted_at) " <>
                      "VALUES ($W, $7, $1, $2, $3, $4, $5, $6, #{@now}, #{@now}) RETURNING id",
                    params ++ [thread_id]
                  ).rows

                id

              %{id: id} ->
                Store.run!(
                  scope,
                  "UPDATE archive_cards SET message_id = $1, state = $2, summary = $3, questions = $4, " <>
                    "open_items = $5, filled_agent_id = $6, filled_at = #{@now} WHERE workspace_id = $W AND id = $7",
                  params ++ [id]
                )

                id
            end

          {get(scope, id), message, live && live.message_id}

        {:error, e} ->
          Repo.rollback(e)
      end
    end)
    |> case do
      {:ok, {card, message, was}} -> {:ok, card, message, was}
      error -> error
    end
  end

  @doc "The agent takes a live card back. `{:ok, card}`, or `{:error, :closed}`."
  @spec withdraw(Scope.t(), integer()) :: {:ok, map()} | {:error, :closed}
  def withdraw(scope, card_id) do
    case Store.run!(
           scope,
           "UPDATE archive_cards SET state = 'withdrawn', closed_at = #{@now} " <>
             "WHERE workspace_id = $W AND id = $1 AND state IN #{@live}",
           [card_id]
         ).num_rows do
      1 -> {:ok, get(scope, card_id)}
      _ -> {:error, :closed}
    end
  end

  @doc """
  The thread was archived with its bar's plain button: its live card, if
  any, closes as cancelled. It is nobody's tap on the card (`answered_by`
  stays empty), but the agent that wrote the card is told: `post` writes
  the archiver's message, which stands as the card's answer
  (`answer_message_id`), in one transaction with the close, holding the
  thread's lock. `{card, message}`, or nil when there was no live card
  (then nothing is posted). A post that cannot be written (the account's
  budget) does not stop the close: `{card, nil}`, and the agent hears
  nothing, as before.
  """
  @spec close_live(Scope.t(), integer(), (-> {:ok, map()} | {:error, term()})) :: {map(), map() | nil} | nil
  def close_live(scope, thread_id, post) do
    said =
      Repo.transaction(fn ->
        lock(scope, thread_id)

        case live_id(scope, thread_id) do
          nil ->
            nil

          id ->
            case post.() do
              {:ok, message} ->
                closed(scope, id, message.id)
                {get(scope, id), message}

              {:error, reason} ->
                Repo.rollback(reason)
            end
        end
      end)

    case said do
      {:ok, result} ->
        result

      {:error, _unsaid} ->
        # The post was refused (and its transaction with it): close all the same.
        Repo.transaction(fn ->
          lock(scope, thread_id)

          case live_id(scope, thread_id) do
            nil ->
              nil

            id ->
              closed(scope, id, nil)
              {get(scope, id), nil}
          end
        end)
        |> elem(1)
    end
  end

  defp live_id(scope, thread_id) do
    case Store.run!(
           scope,
           "SELECT c.id FROM archive_cards c WHERE c.workspace_id = $W AND c.thread_id = $1 " <>
             "AND c.state IN #{@live} FOR UPDATE",
           [thread_id]
         ).rows do
      [[id]] -> id
      [] -> nil
    end
  end

  defp closed(scope, card_id, message_id) do
    Store.run!(
      scope,
      "UPDATE archive_cards SET state = 'cancelled', closed_at = #{@now}, answer_message_id = $2 " <>
        "WHERE workspace_id = $W AND id = $1",
      [card_id, message_id]
    )
  end

  @doc """
  A person's tap: in one transaction, holding the thread's lock, the card
  read `FOR UPDATE` and handed to `decide` (`fn card -> {:ok, effect,
  words} | {:error, reason}`); then their message posted (`post`, given
  the words) and the effect written. An archive closes the card, archives
  the thread and keeps the record (`{:archive, :record}`: the card's
  summary and questions, as the agent wrote them; `{:archive, :bare}`:
  only who archived), all or nothing. `{:ok, card, message, effect}`.
  """
  @spec answer(
          Scope.t(),
          integer(),
          {String.t(), String.t()},
          (map() -> {:ok, term(), String.t()} | {:error, term()}),
          (String.t() -> {:ok, map()} | {:error, term()})
        ) :: {:ok, map(), map(), term()} | {:error, term()}
  def answer(scope, card_id, {user_id, role}, decide, post) do
    Repo.transaction(fn ->
      thread_id =
        case Store.run!(scope, "SELECT thread_id FROM archive_cards WHERE workspace_id = $W AND id = $1", [card_id]).rows do
          [[thread_id]] -> thread_id
          [] -> Repo.rollback(:not_found)
        end

      lock(scope, thread_id)
      Store.run!(scope, "SELECT 1 FROM archive_cards WHERE workspace_id = $W AND id = $1 FOR UPDATE", [card_id])
      card = get(scope, card_id) || Repo.rollback(:not_found)

      with {:ok, effect, words} <- decide.(card),
           {:ok, message} <- post.(words) do
        state =
          case effect do
            {:archive, _} -> "archived"
            {:close, to} -> Atom.to_string(to)
          end

        Store.run!(
          scope,
          "UPDATE archive_cards SET state = $2, answered_by = $3::text::uuid, answered_role = $4, " <>
            "answer_message_id = $5, closed_at = #{@now} WHERE workspace_id = $W AND id = $1",
          [card_id, state, user_id, role, message.id]
        )

        with {:archive, kind} <- effect, do: archive(scope, card, kind, user_id, role)
        {get(scope, card_id), message, effect}
      else
        {:error, e} -> Repo.rollback(e)
      end
    end)
    |> case do
      {:ok, {card, message, effect}} -> {:ok, card, message, effect}
      error -> error
    end
  end

  # The thread archived (as its bar's button archives it) and its record
  # kept, in the tap's transaction.
  defp archive(scope, card, kind, user_id, role) do
    Store.run!(
      scope,
      "UPDATE threads SET archived_at = coalesce(archived_at, #{@now}), status_state = NULL, status_text = NULL, " <>
        "status_at = NULL, status_agent_id = NULL WHERE workspace_id = $W AND id = $1",
      [card.thread_id]
    )

    case kind do
      :record ->
        Store.run!(
          scope,
          "INSERT INTO thread_records (workspace_id, thread_id, summary, questions, written_kind, written_agent, " <>
            "written_at, archived_by, archived_role, archived_at, updated_at) " <>
            "SELECT $W, c.thread_id, c.summary, coalesce(c.questions, '[]'::jsonb), 'agent', c.filled_agent_id, " <>
            "c.filled_at, $2::text::uuid, $3, #{@now}, #{@now} FROM archive_cards c " <>
            "WHERE c.workspace_id = $W AND c.id = $1 " <>
            "ON CONFLICT (workspace_id, thread_id) DO UPDATE SET summary = EXCLUDED.summary, " <>
            "questions = EXCLUDED.questions, written_kind = 'agent', written_user = NULL, written_role = NULL, " <>
            "written_agent = EXCLUDED.written_agent, written_at = EXCLUDED.written_at, " <>
            "archived_by = EXCLUDED.archived_by, archived_role = EXCLUDED.archived_role, " <>
            "archived_at = EXCLUDED.archived_at, updated_at = EXCLUDED.updated_at",
          [card.id, user_id, role]
        )

      :bare ->
        Store.run!(
          scope,
          "INSERT INTO thread_records (workspace_id, thread_id, archived_by, archived_role, archived_at, updated_at) " <>
            "VALUES ($W, $1, $2::text::uuid, $3, #{@now}, #{@now}) " <>
            "ON CONFLICT (workspace_id, thread_id) DO UPDATE SET archived_by = EXCLUDED.archived_by, " <>
            "archived_role = EXCLUDED.archived_role, archived_at = EXCLUDED.archived_at, " <>
            "updated_at = EXCLUDED.updated_at",
          [card.thread_id, user_id, role]
        )
    end
  end

  # ---------- Records ----------

  @record_cols "t.id, (extract(epoch from t.archived_at) * 1000)::bigint, r.summary, r.questions, r.written_kind, " <>
                 "(SELECT u.username FROM users u WHERE u.id = r.written_user), r.written_role, " <>
                 "(SELECT a.kind FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.written_agent), " <>
                 "(extract(epoch from r.written_at) * 1000)::bigint, " <>
                 "(SELECT u.username FROM users u WHERE u.id = r.archived_by), r.archived_role, " <>
                 "ARRAY(SELECT l.version FROM releases l WHERE l.workspace_id = t.workspace_id " <>
                 "AND t.id = ANY(l.thread_ids) ORDER BY l.number), " <>
                 "(SELECT count(*) FROM messages m WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id " <>
                 "AND m.kind IN ('text', 'approval') AND NOT m.aside)"

  @doc """
  The records of these threads, by thread id: for each thread that is
  archived or has a summary or questions kept, its summary, questions,
  who wrote them, who archived it and when, the releases recorded from
  it and how many messages it holds (asides not counted).
  """
  @spec records(Scope.t(), [integer()]) :: %{integer() => map()}
  def records(_scope, []), do: %{}

  def records(scope, thread_ids) do
    Store.run!(
      scope,
      "SELECT #{@record_cols} FROM threads t LEFT JOIN thread_records r " <>
        "ON r.workspace_id = t.workspace_id AND r.thread_id = t.id " <>
        "WHERE t.workspace_id = $W AND t.id = ANY($1) AND (t.archived_at IS NOT NULL OR r.thread_id IS NOT NULL)",
      [thread_ids]
    ).rows
    |> Map.new(fn [id | _] = row -> {id, record_row(row)} end)
  end

  @doc "One thread's record (`records/2`), or nil."
  @spec record(Scope.t(), integer()) :: map() | nil
  def record(scope, thread_id), do: Map.get(records(scope, [thread_id]), thread_id)

  defp record_row([
         id,
         archived_ms,
         summary,
         questions,
         written_kind,
         written_name,
         written_role,
         agent_kind,
         written_ms,
         archived_name,
         archived_role,
         releases,
         messages
       ]) do
    %{
      thread_id: id,
      archived_ms: archived_ms,
      summary: summary,
      questions: decode(questions) || [],
      written:
        written_kind &&
          %{kind: written_kind, name: written_name, role: written_role, agent_kind: agent_kind, at_ms: written_ms},
      archived_by: archived_ms && archived_name && %{name: archived_name, role: archived_role},
      releases: releases,
      messages: messages
    }
  end

  @doc """
  A person rewrites an archived thread's summary and questions.
  `:ok`, or `{:error, :not_archived}` (the thread's row is held while it
  is read, so an unarchive at the same moment lands before or after), or
  `{:error, :changed}`: the record was written since the one this edit
  was made from (`at`, the `written.at_ms` its page drew; nil: none), so
  of two people saving at once the second is told, not the first
  overwritten unseen. Edits of one thread run one at a time (its lock).
  """
  @spec edit(Scope.t(), integer(), Edit.t(), {String.t(), String.t()}) :: :ok | {:error, :not_archived | :changed}
  def edit(scope, thread_id, %Edit{summary: summary, questions: questions, at: at}, {user_id, role}) do
    Repo.transaction(fn ->
      lock(scope, thread_id)
      if not archived?(scope, thread_id), do: Repo.rollback(:not_archived)

      written =
        case Store.run!(
               scope,
               "SELECT (extract(epoch from r.written_at) * 1000)::bigint FROM thread_records r " <>
                 "WHERE r.workspace_id = $W AND r.thread_id = $1",
               [thread_id]
             ).rows do
          [[ms]] -> ms
          [] -> nil
        end

      if written != at, do: Repo.rollback(:changed)

      Store.run!(
        scope,
        # Every save has a later `written_at` than the one it replaces,
        # to the millisecond the wire says: it is what the next save
        # names (`at`), so two saves never share one.
        "INSERT INTO thread_records (workspace_id, thread_id, summary, questions, written_kind, written_user, " <>
          "written_role, written_at, updated_at) VALUES ($W, $1, $2, $3, 'user', $4::text::uuid, $5, " <>
          "(clock_timestamp() AT TIME ZONE 'UTC'), #{@now}) " <>
          "ON CONFLICT (workspace_id, thread_id) DO UPDATE SET summary = EXCLUDED.summary, " <>
          "questions = EXCLUDED.questions, written_kind = 'user', written_user = EXCLUDED.written_user, " <>
          "written_role = EXCLUDED.written_role, written_agent = NULL, " <>
          "written_at = GREATEST(EXCLUDED.written_at, " <>
          "date_trunc('milliseconds', thread_records.written_at) + interval '2 milliseconds'), " <>
          "updated_at = EXCLUDED.updated_at",
        [thread_id, summary, questions, user_id, role]
      )

      :ok
    end)
    |> case do
      {:ok, :ok} -> :ok
      error -> error
    end
  end

  @doc "The thread is open again: its record stays, but nobody archived it now."
  @spec unarchived(Scope.t(), integer()) :: :ok
  def unarchived(scope, thread_id) do
    Store.run!(
      scope,
      "UPDATE thread_records SET archived_by = NULL, archived_role = NULL, archived_at = NULL, updated_at = #{@now} " <>
        "WHERE workspace_id = $W AND thread_id = $1",
      [thread_id]
    )

    :ok
  end
end
