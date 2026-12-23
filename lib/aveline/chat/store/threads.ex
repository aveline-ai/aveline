defmodule Aveline.Chat.Store.Threads do
  @moduledoc """
  A workspace's threads: the list (a reader's view of it), one thread, making, naming, pinning, archiving and the agent's status line. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3, names: 1]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  @active_agent Aveline.Chat.Store.active_agent_sql()
  @agent_name Aveline.Chat.Store.agent_name_sql()

  # ---------- Threads ----------

  @doc "How a builder is called, from its person's username now: `\"<username>'s agent\"`."
  @spec builder_name(String.t()) :: String.t()
  def builder_name(username) when is_binary(username), do: username <> "'s agent"

  # Builder $n still active and still owning thread `t` (a write's guard,
  # in the write's own statement).
  defp owns_sql(n),
    do:
      "EXISTS (SELECT 1 FROM agents a WHERE a.workspace_id = t.workspace_id AND a.id = $#{n} " <>
        "AND a.id = t.agent_id AND a.kind = 'builder' AND #{@active_agent})"

  # The builder a thread belongs to now (null: the deployer's).
  defp owner_cols do
    """
    (SELECT a.id FROM agents a WHERE a.workspace_id = t.workspace_id AND a.id = t.agent_id AND #{@active_agent}),
    (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = t.workspace_id AND a.id = t.agent_id AND #{@active_agent})
    """
  end

  # The owner's last check-in, and the thread's starter's active builder
  # (whom a move to "mine" names) and its last check-in.
  defp starter_cols do
    """
    (SELECT (extract(epoch from p.seen_at) * 1000)::bigint FROM presence p
      WHERE p.workspace_id = t.workspace_id AND p.key = 'builder:' || t.agent_id::text),
    (SELECT a.id FROM agents a WHERE a.workspace_id = t.workspace_id AND a.kind = 'builder'
      AND a.user_id = t.created_by AND #{@active_agent}),
    (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = t.workspace_id AND a.kind = 'builder'
      AND a.user_id = t.created_by AND #{@active_agent}),
    (SELECT (extract(epoch from p.seen_at) * 1000)::bigint FROM agents a
       JOIN presence p ON p.workspace_id = a.workspace_id AND p.key = 'builder:' || a.id::text
      WHERE a.workspace_id = t.workspace_id AND a.kind = 'builder' AND a.user_id = t.created_by AND #{@active_agent})
    """
  end

  # The builder that set the thread's status line (null: the deployer).
  defp status_agent_cols do
    """
    t.status_agent_id,
    (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = t.workspace_id AND a.id = t.status_agent_id)
    """
  end

  defp thread_cols(:people) do
    """
    t.id, t.title, t.archived_at IS NOT NULL,
    (extract(epoch from t.last_message_at) * 1000)::bigint,
    coalesce((SELECT max(m.id) FROM messages m WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id), 0),
    t.status_state, t.status_text,
    (extract(epoch from t.status_at) * 1000)::bigint,
    (extract(epoch from t.inserted_at) * 1000)::bigint,
    t.created_by::text,
    #{owner_cols()},
    #{status_agent_cols()},
    #{starter_cols()}
    """
  end

  defp thread_cols(:agent) do
    """
    t.id, t.title, t.archived_at IS NOT NULL,
    (extract(epoch from #{activity(:agent)}) * 1000)::bigint,
    coalesce(seen.id, 0),
    t.status_state, t.status_text,
    (extract(epoch from t.status_at) * 1000)::bigint,
    (extract(epoch from t.inserted_at) * 1000)::bigint,
    t.created_by::text,
    #{owner_cols()},
    #{status_agent_cols()},
    #{starter_cols()}
    """
  end

  # The messages the agent may read in a thread: every one but an aside. A
  # thread whose messages are all asides is not there for it (one with no
  # message at all, a moment before its first lands, is).
  @agent_seen """
  JOIN LATERAL (
    SELECT max(m.id) AS id, max(m.inserted_at) AS at FROM messages m
     WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND NOT m.aside
  ) seen ON (seen.id IS NOT NULL
             OR NOT EXISTS (SELECT 1 FROM messages a WHERE a.workspace_id = t.workspace_id AND a.thread_id = t.id))
  """

  @doc false
  # For the threads' search (`Aveline.Chat.Store.ThreadSearch`): the join
  # that leaves the agent only the threads it may read.
  @spec agent_seen_sql() :: String.t()
  def agent_seen_sql, do: @agent_seen

  defp view(nil), do: :agent
  defp view(_reader), do: :people

  defp activity(:people), do: "t.last_message_at"
  defp activity(:agent), do: "coalesce(seen.at, t.last_message_at)"

  # What a list row carries besides the thread: the reader's unread count
  # (texts and cards by others after the reader's mark; 0 for the agent),
  # whether a card in it waits for an owner, its place in the order (its
  # activity in microseconds: the page's cursor) and its newest message as
  # a preview (for the agent never an aside).
  defp listed_cols(view) do
    unread =
      case view do
        :people ->
          """
          (SELECT count(*) FROM messages m
            WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND m.kind IN ('text', 'approval')
              AND m.user_id IS DISTINCT FROM $1::text::uuid
              AND m.id > coalesce((SELECT r.last_read_message_id FROM reads r
                                    WHERE r.workspace_id = t.workspace_id AND r.user_id = $1::text::uuid
                                      AND r.thread_id = t.id), 0))
          """

        :agent ->
          "0"
      end

    """
    #{thread_cols(view)}, #{unread},
    EXISTS (SELECT 1 FROM messages p WHERE p.workspace_id = t.workspace_id AND p.thread_id = t.id
            AND p.approval_state = 'pending'),
    (extract(epoch from #{activity(view)}) * 1000000)::bigint,
    last.author_kind, last.user_id, last.text, last.images, last.card_state, last.agent_name,
    #{pinned_col(view)},
    #{facts_cols(view)}
    """
  end

  # A row's facts, for people's list only (the agent's is NULLs): how many
  # texts and cards the thread holds, how many releases name it, and the
  # people who have written a text in it, in the order they first did.
  defp facts_cols(:people) do
    """
    (SELECT count(*) FROM messages c WHERE c.workspace_id = t.workspace_id AND c.thread_id = t.id
       AND c.kind IN ('text', 'approval')),
    (SELECT count(*) FROM releases r WHERE r.workspace_id = t.workspace_id AND t.id = ANY(r.thread_ids)),
    (SELECT array_agg(w.user_id ORDER BY w.first)
       FROM (SELECT c.user_id::text AS user_id, min(c.id) AS first FROM messages c
              WHERE c.workspace_id = t.workspace_id AND c.thread_id = t.id AND c.author_kind = 'user'
                AND c.kind = 'text'
              GROUP BY c.user_id) w)
    """
  end

  defp facts_cols(:agent), do: "NULL::bigint, NULL::bigint, NULL::text[]"

  # Whether the reader pinned the thread for themselves (people's list
  # only; the agent has no pins and sees nobody's).
  @pinned "EXISTS (SELECT 1 FROM pins pn WHERE pn.workspace_id = t.workspace_id " <>
            "AND pn.user_id = $1::text::uuid AND pn.thread_id = t.id)"

  defp pinned_col(:people), do: @pinned
  defp pinned_col(:agent), do: "NULL::boolean"

  defp pin_key(:people), do: "(CASE WHEN #{@pinned} THEN 1 ELSE 0 END)"

  # `no_cards`: a builder's list, whose previews never show a card's state
  # nor an owner's answer.
  defp listed_from(view, opts) do
    kinds =
      if opts[:no_cards], do: "('text', 'approval')", else: "('text', 'approval', 'answer')"

    """
    FROM threads t
    #{if view == :agent, do: @agent_seen, else: ""}
    LEFT JOIN LATERAL (
      SELECT m.author_kind, m.user_id::text AS user_id,
             (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id
                AND a.kind = 'builder') AS agent_name,
             CASE WHEN m.kind = 'approval' THEN coalesce(m.approval_title, '') ELSE left(m.body, 200) END AS text,
             (SELECT count(*) FROM files f WHERE f.workspace_id = m.workspace_id AND f.message_id = m.id) AS images,
             CASE WHEN m.kind = 'approval' THEN m.approval_state
                  WHEN m.kind = 'answer' THEN (SELECT c.approval_state FROM messages c
                                                WHERE c.workspace_id = m.workspace_id AND c.id = m.answer_of)
             END AS card_state
        FROM messages m
       WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND m.kind IN #{kinds}
             #{if view == :agent, do: "AND NOT m.aside", else: ""}
       ORDER BY m.id DESC LIMIT 1
    ) last ON true
    """
  end

  @doc """
  A page of the threads not archived (with `archived: true`, the archived
  ones only; with `archived: :all`, both together), newest activity first,
  older than the cursor, at most `limit`. Each is `%{thread, unread,
  pending, order_us, preview, facts, pinned}`. For a reader, the threads
  they pinned come first; nil is the agent: 0 unread, and only what it
  may read (no thread whose only messages are asides).
  """
  @spec threads(scope(), String.t() | nil, tuple() | nil, pos_integer(), keyword()) :: [map()]
  def threads(scope, reader, before, limit, opts \\ []) do
    view = view(reader)

    which =
      case opts[:archived] do
        :all -> "WHERE t.workspace_id = $W"
        true -> "WHERE t.workspace_id = $W AND t.archived_at IS NOT NULL"
        _ -> "WHERE t.workspace_id = $W AND t.archived_at IS NULL"
      end

    params = if reader, do: [reader], else: []
    n = length(params)

    before =
      case {view, before} do
        {:people, {us, id}} -> {0, us, id}
        {:agent, {_p, us, id}} -> {us, id}
        _ -> before
      end

    {keyset, params} =
      case before do
        {us, id} ->
          {" AND (#{activity(view)}, t.id) < " <>
             "((to_timestamp($#{n + 1}::double precision / 1000000) AT TIME ZONE 'UTC'), $#{n + 2})",
           params ++ [us, id]}

        {p, us, id} ->
          {" AND (#{pin_key(view)}, #{activity(view)}, t.id) < " <>
             "($#{n + 1}::int, (to_timestamp($#{n + 2}::double precision / 1000000) AT TIME ZONE 'UTC'), $#{n + 3})",
           params ++ [p, us, id]}

        nil ->
          {"", params}
      end

    order =
      case view do
        :people -> "#{pin_key(view)} DESC, #{activity(view)} DESC, t.id DESC"
        :agent -> "#{activity(view)} DESC, t.id DESC"
      end

    query!(
      scope,
      "SELECT #{listed_cols(view)} #{listed_from(view, opts)} #{which}" <>
        keyset <> " ORDER BY #{order} LIMIT $#{length(params) + 1}",
      params ++ [limit]
    ).rows
    |> listed_maps()
  end

  @doc """
  These threads as a list shows them (`threads/5`'s rows), in no order:
  for a reader, or (nil) the agent, which is given only those it may read.
  """
  @spec listed(scope(), String.t() | nil, [integer()], keyword()) :: [map()]
  def listed(_scope, _reader, [], _opts), do: []

  def listed(scope, reader, ids, opts) do
    view = view(reader)
    params = if reader, do: [reader], else: []

    query!(
      scope,
      "SELECT #{listed_cols(view)} #{listed_from(view, opts)} " <>
        "WHERE t.workspace_id = $W AND t.id = ANY($#{length(params) + 1})",
      params ++ [ids]
    ).rows
    |> listed_maps()
  end

  @doc """
  Every thread with a card waiting for an owner, archived or not, newest
  activity first (at most 50): every owner's list pins them.
  """
  @spec pending_threads(scope(), String.t() | nil) :: [map()]
  def pending_threads(scope, reader) do
    view = view(reader)
    params = if reader, do: [reader], else: []

    query!(
      scope,
      "SELECT #{listed_cols(view)} #{listed_from(view, [])} WHERE t.workspace_id = $W AND t.id IN " <>
        "(SELECT p.thread_id FROM messages p WHERE p.workspace_id = $W AND p.approval_state = 'pending') " <>
        "ORDER BY #{activity(view)} DESC, t.id DESC LIMIT 50",
      params
    ).rows
    |> listed_maps()
  end

  defp listed_maps(rows) do
    split = Enum.map(rows, &Enum.split(&1, 18))

    named =
      names(
        Enum.uniq(
          for({_, [_, _, _, "user", user_id | _]} <- split, user_id != nil, do: user_id) ++
            Enum.flat_map(split, fn {_, row} -> List.last(row) || [] end)
        )
      )

    Enum.map(split, fn {cols,
                        [
                          count,
                          pending,
                          order_us,
                          author_kind,
                          user_id,
                          text,
                          images,
                          card,
                          agent_name,
                          pinned,
                          messages,
                          releases,
                          people
                        ]} ->
      preview =
        if author_kind do
          %{
            agent: author_kind == "agent",
            user_id: user_id,
            name:
              if(author_kind == "agent",
                do: agent_name || agent_label(),
                else: name_or_someone(named, user_id)
              ),
            text: text || "",
            images: images,
            card_state: card
          }
        end

      facts =
        if messages do
          %{
            messages: messages,
            releases: releases,
            participants: Enum.map(people || [], &%{user_id: &1, name: name_or_someone(named, &1)})
          }
        end

      %{
        thread: thread_map(cols),
        unread: count,
        pending: pending,
        order_us: order_us,
        preview: preview,
        facts: facts,
        pinned: pinned
      }
    end)
  end

  @doc false
  @spec name_or_someone(%{String.t() => String.t()}, String.t() | nil) :: String.t()
  def name_or_someone(named, id) do
    case Map.get(named, id) do
      name when is_binary(name) -> name
      _ -> "Someone"
    end
  end

  @doc "A thread of the workspace, as people read it, or nil."
  @spec thread(scope(), integer()) :: map() | nil
  def thread(scope, id) when is_integer(id) do
    case query!(scope, "SELECT #{thread_cols(:people)} FROM threads t WHERE t.workspace_id = $W AND t.id = $1", [id]).rows do
      [row] -> thread_map(row)
      _ -> nil
    end
  end

  @doc """
  A thread as the agent reads it: nil while it holds nothing but asides;
  its last message (id and time) the newest the agent may read.
  """
  @spec agent_thread(scope(), integer()) :: map() | nil
  def agent_thread(scope, id) when is_integer(id) do
    case query!(
           scope,
           "SELECT #{thread_cols(:agent)} FROM threads t #{@agent_seen} WHERE t.workspace_id = $W AND t.id = $1",
           [id]
         ).rows do
      [row] -> thread_map(row)
      _ -> nil
    end
  end

  defp thread_map([
         id,
         title,
         archived,
         last_ms,
         last_id,
         state,
         text,
         status_ms,
         inserted_ms,
         by,
         agent_id,
         agent_name,
         status_agent_id,
         status_agent_name,
         agent_seen_ms,
         starter_agent_id,
         starter_agent_name,
         starter_seen_ms
       ]) do
    status =
      if state,
        do: %{
          state: state,
          text: text || "",
          at_ms: status_ms || 0,
          agent: status_agent_id && %{id: status_agent_id, name: status_agent_name}
        }

    %{
      id: id,
      title: title,
      archived: archived,
      last_message_ms: last_ms,
      last_message_id: last_id,
      status: status,
      inserted_ms: inserted_ms,
      created_by: by,
      agent: agent_id && %{id: agent_id, name: agent_name, seen_ms: agent_seen_ms},
      starter_agent: starter_agent_id && %{id: starter_agent_id, name: starter_agent_name, seen_ms: starter_seen_ms}
    }
  end

  @doc "How an agent's words are signed when no builder wrote them: the deployer."
  @spec agent_label() :: String.t()
  def agent_label, do: Aveline.Chat.Wire.agent_label()

  @doc """
  Make a thread: its title, who made it (nil: an agent), whether a person
  named it, and the builder that owns it (nil: the deployer). An owning
  builder must still be active as the row is written (else nil).
  """
  @spec create_thread(scope(), String.t(), String.t() | nil, boolean(), integer() | nil) :: map() | nil
  def create_thread(scope, title, created_by, named? \\ false, agent_id \\ nil) do
    case query!(
           scope,
           "INSERT INTO threads (workspace_id, title, created_by, named, agent_id, last_message_at, inserted_at) " <>
             "SELECT $W, $1, $2::text::uuid, $3, $4, (now() AT TIME ZONE 'UTC'), (now() AT TIME ZONE 'UTC') " <>
             "WHERE $4::bigint IS NULL OR EXISTS " <>
             "(SELECT 1 FROM agents a WHERE a.workspace_id = $W AND a.id = $4 AND a.kind = 'builder' " <>
             "AND #{@active_agent}) RETURNING id",
           [title, created_by, named?, agent_id]
         ).rows do
      [[id]] -> thread(scope, id)
      _ -> nil
    end
  end

  @doc "A person's rename: the title, and the thread is named by a person from now on."
  @spec rename_thread(scope(), integer(), String.t()) :: :ok | :fixed
  def rename_thread(scope, id, title) do
    case query!(scope, "UPDATE threads SET title = $2, named = true WHERE workspace_id = $W AND id = $1", [id, title]) do
      %{num_rows: 1} -> :ok
      _ -> :fixed
    end
  end

  @doc """
  The agent's rename: only while no person has named the thread, and for
  a builder (`agent_id`) only while it is active and owns the thread, in
  the same statement. `:ok`, `:named`, or `:gone`.
  """
  @spec agent_rename_thread(scope(), integer(), String.t(), integer() | nil) :: :ok | :named | :gone
  def agent_rename_thread(scope, id, title, agent_id \\ nil) do
    case query!(
           scope,
           "UPDATE threads t SET title = $2 WHERE t.workspace_id = $W AND t.id = $1 AND NOT t.named " <>
             "AND ($3::bigint IS NULL OR #{owns_sql(3)})",
           [id, title, agent_id]
         ) do
      %{num_rows: 1} -> :ok
      _ -> if agent_id && not owns?(scope, id, agent_id), do: :gone, else: :named
    end
  end

  @doc "Whether builder `agent_id` is active and owns thread `id`, now."
  @spec owns?(scope(), integer(), integer()) :: boolean()
  def owns?(scope, id, agent_id) do
    query!(scope, "SELECT 1 FROM threads t WHERE t.workspace_id = $W AND t.id = $1 AND #{owns_sql(2)}", [id, agent_id]).num_rows ==
      1
  end

  @doc "A person's pin on a thread, on (`true`) or off; idempotent."
  @spec set_pin(scope(), String.t(), integer(), boolean()) :: :ok
  def set_pin(scope, user_id, thread_id, true) do
    query!(
      scope,
      "INSERT INTO pins (workspace_id, user_id, thread_id, pinned_at) " <>
        "VALUES ($W, $1::text::uuid, $2, (now() AT TIME ZONE 'UTC')) ON CONFLICT DO NOTHING",
      [user_id, thread_id]
    )

    :ok
  end

  def set_pin(scope, user_id, thread_id, false) do
    query!(scope, "DELETE FROM pins WHERE workspace_id = $W AND user_id = $1::text::uuid AND thread_id = $2", [
      user_id,
      thread_id
    ])

    :ok
  end

  @doc "Whether the person pinned the thread."
  @spec pinned?(scope(), String.t(), integer()) :: boolean()
  def pinned?(scope, user_id, thread_id) do
    query!(
      scope,
      "SELECT 1 FROM pins WHERE workspace_id = $W AND user_id = $1::text::uuid AND thread_id = $2",
      [user_id, thread_id]
    ).num_rows > 0
  end

  @spec archive_thread(scope(), integer()) :: :ok
  def archive_thread(scope, id) do
    query!(
      scope,
      "UPDATE threads SET archived_at = coalesce(archived_at, (now() AT TIME ZONE 'UTC')) " <>
        "WHERE workspace_id = $W AND id = $1",
      [id]
    )

    :ok
  end

  @spec unarchive_thread(scope(), integer()) :: :ok
  def unarchive_thread(scope, id) do
    query!(scope, "UPDATE threads SET archived_at = NULL WHERE workspace_id = $W AND id = $1", [id])
    :ok
  end

  @doc """
  Replace the thread's status (nil clears it), saying which builder set it
  (`agent_id`; nil: the deployer). A builder's write lands only while it is
  active and owns the thread, in the same statement: `:ok`, or `:gone`.
  """
  @spec set_status(scope(), integer(), map() | nil, integer() | nil) :: :ok | :gone
  def set_status(scope, id, status, agent_id \\ nil)

  def set_status(scope, id, nil, agent_id) do
    guarded(
      scope,
      "UPDATE threads t SET status_state = NULL, status_text = NULL, status_at = NULL, " <>
        "status_agent_id = NULL WHERE t.workspace_id = $W AND t.id = $1 AND ($2::bigint IS NULL OR #{owns_sql(2)})",
      [id, agent_id]
    )
  end

  def set_status(scope, id, %{state: state, text: text, at_ms: at_ms}, agent_id) do
    guarded(
      scope,
      "UPDATE threads t SET status_state = $2, status_text = $3, " <>
        "status_at = (to_timestamp($4::double precision / 1000) AT TIME ZONE 'UTC'), " <>
        "status_agent_id = $5 WHERE t.workspace_id = $W AND t.id = $1 AND ($5::bigint IS NULL OR #{owns_sql(5)})",
      [id, state, text, at_ms, agent_id]
    )
  end

  defp guarded(scope, sql, params) do
    case query!(scope, sql, params) do
      %{num_rows: 1} -> :ok
      _ -> :gone
    end
  end
end
