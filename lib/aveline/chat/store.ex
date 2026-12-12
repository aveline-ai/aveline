defmodule Aveline.Chat.Store do
  @moduledoc """
  The chat's rows (lifted from the Workshop's `Workshop.Store`; docs/api.md):
  threads, messages, images, read marks, pins, reactions, aside tags, the
  agent's status line, presence, releases, the budgets' usage and the
  broadcasts. IO only: who may see what, what a message may hold and what
  goes on the wire are `Aveline.Chat.Rules`, `Aveline.Cards.Rules`,
  `Aveline.Chat.Wire` and the doors'.

  **Tenancy.** Every function takes the workspace (`Aveline.Chat.Scope`)
  first, and every statement on a scoped table carries `workspace_id`:
  `query!/3` binds the scope's id as the statement's last parameter and
  writes it wherever the SQL says `$W`. A child row names its parent by
  the composite key `(workspace_id, id)` (the migration), so a statement
  that forgot its scope still could not join across workspaces.

  Roles are read from `memberships` (the role in this workspace), names
  from `users.username`. Every read is SQL with `::text` on the uuids, so
  ids leave as strings. Message bodies are never logged.
  """

  alias Aveline.Chat.{Json, Rules, Scope}
  alias Aveline.Repo

  @type scope :: Scope.t()

  # The scope's id is the statement's last parameter, written where the
  # SQL says `$W`.
  defp query!(%Scope{workspace_id: workspace_id}, sql, params) do
    n = length(params) + 1
    Repo.query!(String.replace(sql, "$W", "$#{n}::text::uuid"), params ++ [workspace_id])
  end

  defp query(%Scope{workspace_id: workspace_id}, sql, params) do
    n = length(params) + 1
    Repo.query(String.replace(sql, "$W", "$#{n}::text::uuid"), params ++ [workspace_id])
  end

  # ---------- Names and roles (`users`, `memberships`) ----------

  @doc "Every person holding a role in the workspace, `[{id, username}]` (whom a message may tag)."
  @spec role_holders(scope()) :: [{String.t(), String.t()}]
  def role_holders(scope) do
    query!(
      scope,
      "SELECT u.id::text, u.username FROM memberships ms JOIN users u ON u.id = ms.user_id " <>
        "WHERE ms.workspace_id = $W ORDER BY lower(u.username)",
      []
    ).rows
    |> Enum.map(fn [id, name] -> {id, name} end)
  end

  @doc "The members of the workspace with their roles, `[{id, username, role}]`, by name."
  @spec members(scope()) :: [{String.t(), String.t(), String.t()}]
  def members(scope) do
    query!(
      scope,
      "SELECT u.id::text, u.username, ms.role FROM memberships ms JOIN users u ON u.id = ms.user_id " <>
        "WHERE ms.workspace_id = $W ORDER BY lower(u.username)",
      []
    ).rows
    |> Enum.map(fn [id, name, role] -> {id, name, role} end)
  end

  @doc "The account's role in the workspace now (\"owner\", \"member\"), or nil."
  @spec role(scope(), String.t()) :: String.t() | nil
  def role(scope, user_id) when is_binary(user_id) do
    case Ecto.UUID.cast(user_id) do
      {:ok, uuid} ->
        case query!(
               scope,
               "SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $1::text::uuid",
               [uuid]
             ).rows do
          [[role]] -> role
          _ -> nil
        end

      :error ->
        nil
    end
  end

  @doc "An account's username (a global row: `users` is not a workspace's), or nil."
  @spec name(String.t() | nil) :: String.t() | nil
  def name(user_id) when is_binary(user_id) do
    case Ecto.UUID.cast(user_id) do
      {:ok, uuid} -> Map.get(names([uuid]), uuid)
      :error -> nil
    end
  end

  def name(_), do: nil

  defp names([]), do: %{}

  defp names(ids) do
    Repo.query!("SELECT id::text, username FROM users WHERE id = ANY($1::text[]::uuid[])", [Enum.uniq(ids)]).rows
    |> Map.new(fn [id, name] -> {id, name} end)
  end

  # ---------- Threads ----------

  # Whether agent `a` is active: not revoked, and (a builder) the person
  # it works for holds a role in its workspace now.
  @active_agent "a.revoked_at IS NULL AND (a.kind = 'deployer' OR EXISTS " <>
                  "(SELECT 1 FROM memberships ms WHERE ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id))"

  # What builder `a` is called: "<its person's username now>'s agent".
  @agent_name "(coalesce((SELECT u.username FROM users u WHERE u.id = a.user_id), 'Someone') || '''s agent')"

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

  defp name_or_someone(named, id) do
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

  # ---------- Messages ----------

  @message_cols """
  m.id, m.thread_id, m.author_kind, m.user_id::text, m.author_role,
  m.kind, m.body, m.replies, m.approval_title, m.approval_ref, m.approval_state,
  (extract(epoch from m.answered_at) * 1000)::bigint, m.answer_of,
  (extract(epoch from m.inserted_at) * 1000)::bigint, m.answered_by::text, m.answered_role,
  (extract(epoch from m.spent_at) * 1000)::bigint,
  (extract(epoch from m.withdrawn_at) * 1000)::bigint,
  (SELECT r.version FROM releases r
    WHERE r.workspace_id = m.workspace_id AND m.approval_state = 'approved' AND m.approval_ref LIKE 'deploy-%'
      AND r.sha = substr(m.approval_ref, 8)
    ORDER BY r.number LIMIT 1),
  m.aside, m.agent_id,
  (SELECT a.kind FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id),
  (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id),
  (SELECT a.minted_by::text FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id),
  m.handover_ref
  """

  @doc """
  A thread's messages before `before` (0: the newest), at most `limit`,
  oldest first. With `agent: true`, only what the agent may read: never an
  aside.
  """
  @spec messages(scope(), integer(), integer(), pos_integer(), keyword()) :: [map()]
  def messages(scope, thread_id, before, limit, opts \\ []) do
    hide =
      if(opts[:agent], do: " AND NOT m.aside", else: "") <>
        if opts[:no_answers], do: " AND m.kind <> 'answer'", else: ""

    rows =
      if before > 0 do
        query!(
          scope,
          "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1 " <>
            "AND m.id < $2#{hide} ORDER BY m.id DESC LIMIT $3",
          [thread_id, before, limit]
        ).rows
      else
        query!(
          scope,
          "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1#{hide} " <>
            "ORDER BY m.id DESC LIMIT $2",
          [thread_id, limit]
        ).rows
      end

    hydrate(scope, Enum.reverse(rows))
  end

  @doc "A message of the workspace, or nil."
  @spec message(scope(), integer()) :: map() | nil
  def message(scope, id) when is_integer(id) do
    case query!(scope, "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id = $1", [id]).rows do
      [row] -> scope |> hydrate([row]) |> hd()
      _ -> nil
    end
  end

  # Whose inbox person's message `m` is for: the builder it was routed to
  # when it was written, while that builder is still active, else the
  # deployer (null).
  @heard_by "(CASE WHEN m.routed THEN " <>
              "(SELECT a.id FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.routed_agent_id " <>
              "AND #{@active_agent}) " <>
              "ELSE (SELECT a.id FROM threads t JOIN agents a ON a.workspace_id = t.workspace_id AND a.id = t.agent_id " <>
              "WHERE t.workspace_id = m.workspace_id AND t.id = m.thread_id AND #{@active_agent}) END)"

  @doc """
  An agent's inbox in the workspace: the lines after the cursor that are
  its, oldest first, never an aside. `nil` is the deployer: people's texts
  that were for it when they were written, every owner's answer to a card,
  every builder's handover and every move of a thread to it. A builder's
  id: people's texts that were for it, and every move of a thread to it.
  """
  @spec inbox(scope(), integer(), pos_integer(), integer() | nil) :: [map()]
  def inbox(scope, cursor, limit, agent_id \\ nil)

  def inbox(scope, cursor, limit, nil) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id > $1 AND (" <>
          "(m.author_kind = 'user' AND NOT m.aside AND m.kind = 'text' AND #{@heard_by} IS NULL) " <>
          "OR (m.author_kind = 'user' AND NOT m.aside AND m.kind = 'answer') " <>
          "OR m.kind = 'handover' OR (m.kind = 'move' AND m.move_agent_id IS NULL)" <>
          ") ORDER BY m.id LIMIT $2",
        [cursor, limit]
      ).rows

    hydrate(scope, rows)
  end

  def inbox(scope, cursor, limit, agent_id) when is_integer(agent_id) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id > $1 AND (" <>
          "(m.author_kind = 'user' AND NOT m.aside AND m.kind = 'text' AND #{@heard_by} = $3) " <>
          "OR (m.kind = 'move' AND m.move_agent_id = $3 AND EXISTS " <>
          "(SELECT 1 FROM agents a WHERE a.workspace_id = $W AND a.id = $3 AND #{@active_agent}))" <>
          ") ORDER BY m.id LIMIT $2",
        [cursor, limit, agent_id]
      ).rows

    hydrate(scope, rows)
  end

  @doc "The approved card whose ref is `deploy-<sha>` (a ref is one card's), read as `message/2` reads it."
  @spec deploy_cards(scope(), String.t()) :: [map()]
  def deploy_cards(scope, sha) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.kind = 'approval' " <>
          "AND m.approval_state = 'approved' AND m.approval_ref = $1",
        ["deploy-" <> sha]
      ).rows

    hydrate(scope, rows)
  end

  @doc "The newest message id the agent may read in the workspace (0 for none): never an aside's."
  @spec latest_id(scope()) :: non_neg_integer()
  def latest_id(scope) do
    [[id]] = query!(scope, "SELECT coalesce(max(id), 0) FROM messages WHERE workspace_id = $W AND NOT aside", []).rows
    id
  end

  # Rows to maps, each with its images (no bytes), its names and, for an
  # answer, the card it answers.
  defp hydrate(_scope, []), do: []

  defp hydrate(scope, rows) do
    raw = Enum.map(rows, &message_raw/1)
    ids = Enum.map(raw, & &1.id)
    base = Scope.api_base(scope) <> "/files/"

    images =
      query!(
        scope,
        "SELECT message_id, id, content_type, size, width, height FROM files " <>
          "WHERE workspace_id = $W AND message_id = ANY($1) ORDER BY id",
        [ids]
      ).rows
      |> Enum.group_by(&hd/1, fn [_, id, type, size, w, h] ->
        %{id: id, content_type: type, size: size, width: w, height: h, url: base <> Integer.to_string(id)}
      end)

    cards =
      case raw |> Enum.map(& &1.answer_of_id) |> Enum.reject(&is_nil/1) do
        [] ->
          []

        card_ids ->
          query!(scope, "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id = ANY($1)", [
            card_ids
          ]).rows
          |> Enum.map(&message_raw/1)
      end

    named = names(Enum.flat_map(raw ++ cards, &people/1))

    cards =
      Map.new(cards, fn c ->
        {c.id, c |> named(named) |> Map.merge(%{images: [], tags: [], reactions: []})}
      end)

    tags = tags_of(scope, ids)
    reactions = reactions_of(scope, ids)
    referenced = Map.new(raw, fn m -> {m.id, refs_in(m)} end)
    titles = referenced |> Map.values() |> List.flatten() |> Enum.uniq() |> then(&thread_titles(scope, &1))
    forms = Aveline.Chat.Forms.Store.of_messages(scope, ids)
    grids = Aveline.Chat.Grids.Store.of_messages(scope, ids)
    asked = Map.new(forms, &{&1.message_id, &1})
    answered = for f <- forms, f.answer_message_id, into: %{}, do: {f.answer_message_id, f}
    linked = Map.new(raw, fn m -> {m.id, links_in(m)} end)

    linked_titles =
      linked |> Map.values() |> List.flatten() |> Enum.uniq() |> then(&Aveline.Docs.Links.resolve(scope, &1))

    Enum.map(raw, fn m ->
      m
      |> named(named)
      |> Map.put(:images, Map.get(images, m.id, []))
      |> Map.put(:answer_of, m.answer_of_id && Map.get(cards, m.answer_of_id))
      |> Map.put(:tags, Map.get(tags, m.id, []))
      |> Map.put(:reactions, Map.get(reactions, m.id, []))
      |> Map.put(:refs, refs_of(Map.fetch!(referenced, m.id), titles))
      |> Map.put(:links, Aveline.Docs.Links.of(Map.fetch!(linked, m.id), linked_titles))
      |> Map.put(:form, Map.get(asked, m.id))
      |> Map.put(:grid, Map.get(grids, m.id))
      |> Map.put(:answers_form, Map.get(answered, m.id))
    end)
  end

  # The docs and views a text references (`Aveline.Chat.Rules.links/1`).
  defp links_in(%{kind: "text", body: body}) when is_binary(body), do: Rules.links(body)
  defp links_in(_), do: []

  defp refs_in(%{kind: "text", body: body}) when is_binary(body), do: Rules.refs(body)
  defp refs_in(_), do: []

  defp refs_of(ids, titles) do
    for id <- ids, title = Map.get(titles, id), title != nil, do: %{id: id, title: title}
  end

  # Whom each message tags, with their names as they are now.
  defp tags_of(scope, ids) do
    query!(
      scope,
      "SELECT g.message_id, g.user_id::text, u.username, g.written FROM aside_tags g " <>
        "JOIN users u ON u.id = g.user_id WHERE g.workspace_id = $W AND g.message_id = ANY($1) " <>
        "ORDER BY g.message_id, u.username",
      [ids]
    ).rows
    |> Enum.group_by(&hd/1, fn [_, id, name, written] -> %{user_id: id, name: name, written: written} end)
  end

  # Each message's reactions, oldest first: `%{reaction, user_id, name}`.
  defp reactions_of(scope, ids) do
    query!(
      scope,
      "SELECT r.message_id, r.reaction, r.user_id::text, u.username FROM reactions r " <>
        "JOIN users u ON u.id = r.user_id WHERE r.workspace_id = $W AND r.message_id = ANY($1) " <>
        "ORDER BY r.message_id, r.inserted_at, u.username",
      [ids]
    ).rows
    |> Enum.group_by(&hd/1, fn [_, reaction, id, name] -> %{reaction: reaction, user_id: id, name: name} end)
  end

  defp people(m), do: Enum.reject([m.user_id, m.answered_by_id, m.minted_by_id], &is_nil/1)

  defp named(m, named) do
    author =
      if m.author_kind == "user",
        do: %{user_id: m.user_id, name: name_or_someone(named, m.user_id), role: m.author_role},
        else: :agent

    card = m.card && Map.put(m.card, :answered_by_name, m.answered_by_id && Map.get(named, m.answered_by_id))

    writer =
      m.writer && Map.put(m.writer, :minted_by_name, m.minted_by_id && Map.get(named, m.minted_by_id))

    m
    |> Map.put(:author, author)
    |> Map.put(:card, card)
    |> Map.put(:writer, writer)
    |> Map.drop([:author_kind, :user_id, :author_role, :answered_by_id, :minted_by_id])
  end

  defp message_raw([
         id,
         thread_id,
         author_kind,
         user_id,
         author_role,
         kind,
         body,
         replies,
         card_title,
         card_ref,
         card_state,
         answered_ms,
         answer_of,
         inserted_ms,
         answered_by_id,
         answered_role,
         spent_ms,
         withdrawn_ms,
         live_in,
         aside,
         agent_id,
         agent_kind,
         agent_name,
         minted_by_id,
         handover_ref
       ]) do
    %{
      id: id,
      thread_id: thread_id,
      author_kind: author_kind,
      user_id: user_id,
      author_role: author_role,
      answered_by_id: answered_by_id,
      minted_by_id: minted_by_id,
      kind: kind,
      body: body,
      replies: replies || [],
      card:
        card_state &&
          %{
            title: card_title,
            ref: card_ref,
            state: card_state,
            answered_ms: answered_ms,
            answered_by_id: answered_by_id,
            answered_role: answered_role,
            spent_ms: spent_ms,
            withdrawn_ms: withdrawn_ms,
            live_in: live_in
          },
      answer_of_id: answer_of,
      inserted_ms: inserted_ms,
      aside: aside == true,
      # A builder, as the Workshop's wire names one (`null`: the deployer).
      agent: agent_kind == "builder" && %{id: agent_id, name: agent_name},
      # Whichever agent wrote it, for traceability.
      writer: agent_id && %{id: agent_id, kind: agent_kind, name: agent_name, minted_by_id: minted_by_id},
      handover_ref: handover_ref
    }
    |> then(fn m -> if m.agent == false, do: %{m | agent: nil}, else: m end)
  end

  @doc """
  Write a message and its images in one transaction and move the thread's
  `last_message_at`; answers the message as read back. `draft` is a map:
  thread_id, user_id (nil: an agent), kind, body, replies, card (`{title,
  ref}` or nil), answer_of, uploads (`%{content_type, width, height,
  bytes}`), and optionally tags, `agent_id` (the agent that writes it:
  every agent's line names its agent), `builder_id` (when that agent is a
  builder), `handover_ref` and `move_agent_id`.
  """
  @spec post(scope(), map()) :: map()
  def post(scope, draft) do
    {:ok, {id, file_ids}} =
      Repo.transaction(fn ->
        {title, ref, state} =
          case draft.card do
            {title, ref} -> {title, ref, "pending"}
            nil -> {nil, nil, nil}
          end

        tags = Map.get(draft, :tags, [])

        [[id]] =
          query!(
            scope,
            # A person's message is for the thread's owner as it is now; the
            # writer's role is the role they hold in this workspace now.
            "INSERT INTO messages (workspace_id, thread_id, author_kind, user_id, author_role, kind, body, replies, " <>
              "approval_title, approval_ref, approval_state, answer_of, aside, agent_id, handover_ref, " <>
              "routed, routed_agent_id, move_agent_id, inserted_at) " <>
              "VALUES ($W, $1, $2, $3::text::uuid, " <>
              "(SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $3::text::uuid), " <>
              "$4, $5, $6, $7, $8, $9, $10, $11, $12, $13, " <>
              "$3::text IS NOT NULL, CASE WHEN $3::text IS NOT NULL THEN " <>
              "(SELECT a.id FROM threads t JOIN agents a ON a.workspace_id = t.workspace_id AND a.id = t.agent_id " <>
              "WHERE t.workspace_id = $W AND t.id = $1 AND #{@active_agent}) END, $14, " <>
              "(now() AT TIME ZONE 'UTC')) RETURNING id",
            [
              draft.thread_id,
              if(draft.user_id, do: "user", else: "agent"),
              draft.user_id,
              draft.kind,
              draft.body,
              draft.replies,
              title,
              ref,
              state,
              draft.answer_of,
              tags != [],
              Map.get(draft, :agent_id),
              Map.get(draft, :handover_ref),
              Map.get(draft, :move_agent_id)
            ]
          ).rows

        for {user_id, written} <- tags do
          query!(
            scope,
            "INSERT INTO aside_tags (workspace_id, message_id, user_id, written) VALUES ($W, $1, $2::text::uuid, $3) " <>
              "ON CONFLICT DO NOTHING",
            [id, user_id, written]
          )
        end

        # Each file's id, in the order the uploads were sent (a grid's
        # cells name them by that position).
        file_ids =
          for upload <- draft.uploads do
            [[file_id]] =
              query!(
                scope,
                "INSERT INTO files (workspace_id, message_id, content_type, size, width, height, bytes, inserted_at) " <>
                  "VALUES ($W, $1, $2, $3, $4, $5, $6, (now() AT TIME ZONE 'UTC')) RETURNING id",
                [id, upload.content_type, byte_size(upload.bytes), upload.width, upload.height, upload.bytes]
              ).rows

            file_id
          end

        query!(
          scope,
          "UPDATE threads SET last_message_at = (now() AT TIME ZONE 'UTC') " <>
            "WHERE workspace_id = $W AND id = $1",
          [draft.thread_id]
        )

        # The docs its words mention, for each doc's "Mentioned in".
        if draft.kind == "text" and is_binary(draft.body),
          do: Aveline.Docs.Links.mentioned_in_message(scope, id, draft.thread_id, draft.body)

        {id, file_ids}
      end)

    scope |> message(id) |> Map.put(:sent_file_ids, file_ids)
  end

  # The advisory locks a post takes: the account's in this workspace, and
  # the workspace's store when it carries images.
  defp account_lock(scope, user_id), do: :erlang.phash2({:aveline_chat, scope.workspace_id, user_id})
  defp store_lock(scope), do: :erlang.phash2({:aveline_chat_store, scope.workspace_id})

  @doc """
  `post/2` under the budget, atomically: in one transaction, holding a
  lock for the account (and one for the workspace's store when it carries
  images), read its usage, ask `check` (`fn usage -> :ok | {:error,
  sentence}`) and only then write. `{:ok, message}`, `{:error, sentence}`,
  or `{:error, :gone}` (a builder no longer holds the thread).
  """
  @spec post_budgeted(scope(), map(), (map() -> :ok | {:error, String.t()})) ::
          {:ok, map()} | {:error, String.t() | :gone}
  def post_budgeted(scope, draft, check) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [account_lock(scope, draft.user_id)])
      if draft.uploads != [], do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [store_lock(scope)])
      held_by_builder!(scope, draft)

      case check.(usage(scope, draft.user_id)) do
        :ok -> post(scope, draft)
        {:error, sentence} -> Repo.rollback(sentence)
      end
    end)
  end

  # A builder's message lands only while that builder is active and owns
  # the thread: checked in the write's own transaction, holding the rows.
  defp held_by_builder!(scope, draft) do
    case Map.get(draft, :builder_id) do
      nil ->
        :ok

      builder_id ->
        held =
          query!(
            scope,
            "SELECT 1 FROM threads t JOIN agents a ON a.workspace_id = t.workspace_id AND a.id = t.agent_id " <>
              "JOIN memberships ms ON ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id " <>
              "WHERE t.workspace_id = $W AND t.id = $1 AND a.id = $2 AND a.revoked_at IS NULL FOR SHARE",
            [draft.thread_id, builder_id]
          ).num_rows == 1

        if not held, do: Repo.rollback(:gone)
        :ok
    end
  end

  @doc """
  Answer a pending card, once: the update only matches while the state is
  `pending`, so a second answer (a double tap, another owner's tap, a race
  with a withdrawal) writes nothing. It also writes only while the
  answerer holds the owner role in this workspace at that moment (a role
  taken between the door's check and the write lands nothing). True when
  this call wrote it. The answerer's role is stored as it is now.
  """
  @spec answer(scope(), integer(), String.t(), String.t()) :: boolean()
  def answer(scope, id, state, user_id) when state in ["approved", "declined"] do
    query!(
      scope,
      "UPDATE messages SET approval_state = $2, answered_by = $3::text::uuid, " <>
        "answered_role = (SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $3::text::uuid), " <>
        "answered_at = (clock_timestamp() AT TIME ZONE 'UTC') " <>
        "WHERE workspace_id = $W AND id = $1 AND kind = 'approval' AND approval_state = 'pending' " <>
        "AND EXISTS (SELECT 1 FROM memberships WHERE workspace_id = $W AND user_id = $3::text::uuid AND role = 'owner')",
      [id, state, user_id]
    ).num_rows == 1
  end

  @doc """
  Spend an approved card, once: the update only matches while `spent_at`
  is null, so of two spends at once exactly one writes. True when this
  call wrote it.
  """
  @spec spend(scope(), integer()) :: boolean()
  def spend(scope, id) do
    query!(
      scope,
      "UPDATE messages SET spent_at = (clock_timestamp() AT TIME ZONE 'UTC') " <>
        "WHERE workspace_id = $W AND id = $1 AND kind = 'approval' AND approval_state = 'approved' " <>
        "AND answered_role = 'owner' AND spent_at IS NULL",
      [id]
    ).num_rows == 1
  end

  @doc """
  Withdraw a pending card, once: the update only matches while the state
  is `pending`, so of a withdrawal and an answer at once only one writes.
  True when this call wrote it.
  """
  @spec withdraw(scope(), integer()) :: boolean()
  def withdraw(scope, id) when is_integer(id) do
    query!(
      scope,
      "UPDATE messages SET approval_state = 'withdrawn', withdrawn_at = (clock_timestamp() AT TIME ZONE 'UTC') " <>
        "WHERE workspace_id = $W AND id = $1 AND kind = 'approval' AND approval_state = 'pending'",
      [id]
    ).num_rows == 1
  end

  @doc "Move the reader's mark in a thread forward to a message id (never back)."
  @spec mark_read(scope(), String.t(), integer(), integer()) :: :ok
  def mark_read(scope, user_id, thread_id, message_id), do: mark_read(scope, user_id, thread_id, message_id, nil)

  @doc """
  The reader's mark: the message id only moves forward, and so does the
  moment they saw the reactions on their texts (`seen_ms`, epoch ms,
  exclusive; nil: now).
  """
  @spec mark_read(scope(), String.t(), integer(), integer(), integer() | nil) :: :ok
  def mark_read(scope, user_id, thread_id, message_id, seen_ms) do
    query!(
      scope,
      "INSERT INTO reads (workspace_id, user_id, thread_id, last_read_message_id, reactions_seen_at) " <>
        "VALUES ($W, $1::text::uuid, $2, $3, coalesce(to_timestamp($4::double precision / 1000) AT TIME ZONE 'UTC', " <>
        "(clock_timestamp() AT TIME ZONE 'UTC'))) " <>
        "ON CONFLICT (workspace_id, user_id, thread_id) DO UPDATE SET last_read_message_id = " <>
        "GREATEST(reads.last_read_message_id, EXCLUDED.last_read_message_id), " <>
        "reactions_seen_at = GREATEST(reads.reactions_seen_at, EXCLUDED.reactions_seen_at)",
      [user_id, thread_id, message_id, seen_ms]
    )

    :ok
  end

  @doc """
  An image a message of the workspace holds, with its bytes. With `agent:
  true`, never one an aside holds.
  """
  @spec image(scope(), integer(), keyword()) :: map() | nil
  def image(scope, id, opts \\ []) when is_integer(id) do
    hide =
      if opts[:agent],
        do:
          " AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.workspace_id = f.workspace_id AND m.id = f.message_id AND m.aside)",
        else: ""

    case query!(
           scope,
           "SELECT f.id, f.content_type, f.size, f.width, f.height, f.bytes, " <>
             "(SELECT m.thread_id FROM messages m WHERE m.workspace_id = f.workspace_id AND m.id = f.message_id) " <>
             "FROM files f WHERE f.workspace_id = $W AND f.id = $1" <> hide,
           [id]
         ).rows do
      [[id, type, size, w, h, bytes, thread_id]] ->
        %{id: id, content_type: type, size: size, width: w, height: h, bytes: bytes, thread_id: thread_id}

      _ ->
        nil
    end
  end

  @doc """
  One person's reaction on a message, on or off: taken back when it is
  there, else left. `:added` or `:removed`.
  """
  @spec toggle_reaction(scope(), integer(), String.t(), String.t()) :: :added | :removed
  def toggle_reaction(scope, message_id, user_id, reaction) do
    case query!(
           scope,
           "WITH gone AS (DELETE FROM reactions WHERE workspace_id = $W AND message_id = $1 " <>
             "AND user_id = $2::text::uuid AND reaction = $3 RETURNING 1) " <>
             "INSERT INTO reactions (workspace_id, message_id, user_id, reaction, inserted_at) " <>
             "SELECT $W, $1, $2::text::uuid, $3, (clock_timestamp() AT TIME ZONE 'UTC') " <>
             "WHERE NOT EXISTS (SELECT 1 FROM gone) ON CONFLICT DO NOTHING RETURNING 1",
           [message_id, user_id, reaction]
         ).num_rows do
      1 -> :added
      _ -> :removed
    end
  end

  @doc "Whether a card of this workspace has carried `ref` (in any state: a ref is retired for good)."
  @spec card_ref_taken?(scope(), String.t()) :: boolean()
  def card_ref_taken?(scope, ref) do
    query!(scope, "SELECT 1 FROM messages WHERE workspace_id = $W AND approval_ref = $1", [ref]).num_rows > 0
  end

  @doc """
  An account's messages and image bytes in this workspace in the last day,
  and every image the workspace stores (`nil`: no account, only the
  store). Counted in Postgres, so every machine sees the same budget.
  """
  @spec usage(scope(), String.t() | nil) :: %{day_messages: integer(), day_bytes: integer(), total_bytes: integer()}
  def usage(scope, user_id) do
    [[total]] = query!(scope, "SELECT coalesce(sum(size), 0)::bigint FROM files WHERE workspace_id = $W", []).rows

    {messages, bytes} =
      if user_id in [nil, ""] do
        {0, 0}
      else
        [[m, b]] =
          query!(
            scope,
            "SELECT count(DISTINCT m.id), coalesce(sum(f.size), 0)::bigint FROM messages m " <>
              "LEFT JOIN files f ON f.workspace_id = m.workspace_id AND f.message_id = m.id " <>
              "WHERE m.workspace_id = $W AND m.user_id = $1::text::uuid " <>
              "AND m.inserted_at > (now() AT TIME ZONE 'UTC') - interval '1 day'",
            [user_id]
          ).rows

        {m, b}
      end

    %{day_messages: messages, day_bytes: bytes, total_bytes: total}
  end

  # ---------- Presence ----------

  @doc "An agent's loop checked in now (`Aveline.Chat.Presence` throttles the calls)."
  @spec put_seen(scope(), String.t()) :: :ok
  def put_seen(scope, key) when is_binary(key) do
    query!(
      scope,
      "INSERT INTO presence (workspace_id, key, seen_at) VALUES ($W, $1, (now() AT TIME ZONE 'UTC')) " <>
        "ON CONFLICT (workspace_id, key) DO UPDATE SET seen_at = EXCLUDED.seen_at",
      [key]
    )

    :ok
  end

  @doc "When an agent last checked in, in epoch ms, or nil."
  @spec seen_ms(scope(), String.t()) :: integer() | nil
  def seen_ms(scope, key) when is_binary(key) do
    case query!(
           scope,
           "SELECT (extract(epoch from seen_at) * 1000)::bigint FROM presence WHERE workspace_id = $W AND key = $1",
           [key]
         ).rows do
      [[ms]] -> ms
      _ -> nil
    end
  end

  # ---------- Broadcasts ----------

  @doc "The socket topic of a workspace's lobby: `w:<workspace id>:lobby`."
  @spec lobby_topic(scope()) :: String.t()
  def lobby_topic(%Scope{workspace_id: id}), do: "w:" <> id <> ":lobby"

  @doc "The socket topic of a thread: `w:<workspace id>:t:<thread id>`."
  @spec thread_topic(scope(), integer()) :: String.t()
  def thread_topic(%Scope{workspace_id: id}, thread_id), do: "w:" <> id <> ":t:" <> Integer.to_string(thread_id)

  @doc "The PubSub topic that wakes this workspace's agents' waiting inbox reads."
  @spec inbox_topic(scope()) :: String.t()
  def inbox_topic(%Scope{workspace_id: id}), do: "inbox:" <> id

  @doc "The PubSub topic of one reader's own lobby channels in this workspace."
  @spec reader_topic(scope(), String.t()) :: String.t()
  def reader_topic(%Scope{workspace_id: id}, user_id), do: "reader:" <> id <> ":" <> user_id

  @doc """
  Say something across the cluster, inside this workspace only:
  `{:thread, id, event, payload}` on a thread's channel, `{:lobby,
  payload}` on every member's lobby, `:inbox` to wake its agents' waiting
  inbox reads, `{:reader, user_id, event, payload}` to one reader's own
  lobby channels. Payloads travel as plain maps.
  """
  @spec announce(scope(), term()) :: :ok
  def announce(scope, {:thread, thread_id, event, payload}) do
    Phoenix.Channel.Server.broadcast(Aveline.PubSub, thread_topic(scope, thread_id), event, Json.plain(payload))
    :ok
  end

  def announce(scope, {:lobby, payload}) do
    Phoenix.Channel.Server.broadcast(Aveline.PubSub, lobby_topic(scope), "activity", Json.plain(payload))
    :ok
  end

  def announce(scope, :inbox) do
    Phoenix.PubSub.broadcast(Aveline.PubSub, inbox_topic(scope), :aveline_inbox)
    :ok
  end

  def announce(scope, {:reader, user_id, event, payload}) do
    Phoenix.PubSub.broadcast(
      Aveline.PubSub,
      reader_topic(scope, user_id),
      {:aveline_reader, event, Json.plain(payload)}
    )

    :ok
  end

  @spec subscribe_inbox(scope()) :: :ok
  def subscribe_inbox(scope), do: Phoenix.PubSub.subscribe(Aveline.PubSub, inbox_topic(scope))

  @doc "Stop listening and drop any wake-up already heard."
  @spec unsubscribe_inbox(scope()) :: :ok
  def unsubscribe_inbox(scope) do
    Phoenix.PubSub.unsubscribe(Aveline.PubSub, inbox_topic(scope))
    drain()
  end

  @doc "Wait for a wake-up, up to `ms`; any queued ones are drained."
  @spec await_inbox(non_neg_integer()) :: :ok
  def await_inbox(ms) do
    receive do
      :aveline_inbox -> drain()
    after
      ms -> :ok
    end
  end

  defp drain do
    receive do
      :aveline_inbox -> drain()
    after
      0 -> :ok
    end
  end

  # ---------- The bell ----------

  # A thread's news for one reader in this workspace: the agent's newest
  # text or card; the newest aside by someone else that tags the reader (a
  # note); and the newest reaction by someone else on a text the reader
  # wrote. The entry is the newest of the three by its moment.
  @mine_reacted "FROM reactions y JOIN messages n ON n.workspace_id = y.workspace_id AND n.id = y.message_id " <>
                  "WHERE y.workspace_id = t.workspace_id AND n.thread_id = t.id AND n.user_id = u.id " <>
                  "AND n.kind = 'text' AND y.user_id <> u.id"

  @bell_news """
  FROM threads t
  JOIN memberships mb ON mb.workspace_id = t.workspace_id AND mb.user_id = $1::text::uuid
  JOIN users u ON u.id = mb.user_id
  LEFT JOIN reads r ON r.workspace_id = t.workspace_id AND r.user_id = u.id AND r.thread_id = t.id
  LEFT JOIN LATERAL (
    SELECT m.id, m.kind, m.inserted_at, m.approval_state, m.body, m.approval_title FROM messages m
     WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND m.author_kind = 'agent'
       AND m.kind IN ('text', 'approval')
     ORDER BY m.id DESC LIMIT 1
  ) agent ON true
  LEFT JOIN LATERAL (
    SELECT m.id, m.inserted_at, m.user_id, m.body FROM messages m
      JOIN aside_tags g ON g.workspace_id = m.workspace_id AND g.message_id = m.id AND g.user_id = u.id
     WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND m.aside AND m.user_id IS DISTINCT FROM u.id
     ORDER BY m.id DESC LIMIT 1
  ) note ON true
  LEFT JOIN LATERAL (
    SELECT y.inserted_at, y.user_id, y.reaction, n.body #{@mine_reacted}
     ORDER BY y.inserted_at DESC LIMIT 1
  ) rx ON true
  LEFT JOIN LATERAL (
    SELECT count(DISTINCT y.user_id) AS people, count(DISTINCT y.message_id) AS messages
      #{@mine_reacted} AND y.inserted_at >= coalesce(r.reactions_seen_at, '-infinity'::timestamp)
  ) fresh ON true
  CROSS JOIN LATERAL (
    SELECT (note.id IS NOT NULL AND (agent.id IS NULL OR note.id > agent.id)) AS is_note,
           GREATEST(agent.id, note.id) AS id
  ) newest
  CROSS JOIN LATERAL (
    SELECT rx.inserted_at IS NOT NULL
           AND rx.inserted_at >= coalesce(CASE WHEN newest.is_note THEN note.inserted_at ELSE agent.inserted_at END,
                                          '-infinity'::timestamp) AS is_rx,
           ((newest.id > coalesce(r.last_read_message_id, 0)) IS TRUE OR fresh.people > 0) AS unread
  ) what
  WHERE t.workspace_id = $W
    AND (newest.id IS NOT NULL OR rx.inserted_at IS NOT NULL)
    AND (t.archived_at IS NULL
         OR (mb.role = 'owner' AND agent.approval_state = 'pending')
         OR note.id > coalesce(r.last_read_message_id, 0)
         OR fresh.people > 0)
  """

  @bell_at "(extract(epoch from CASE WHEN what.is_rx THEN rx.inserted_at WHEN newest.is_note THEN note.inserted_at ELSE agent.inserted_at END) * 1000)::bigint"

  @bell_cols "t.id, t.title, #{@bell_at}, " <>
               "NOT what.is_rx AND NOT newest.is_note AND agent.kind = 'approval' AND agent.approval_state IS NOT DISTINCT FROM 'pending', " <>
               "what.unread, " <>
               "CASE WHEN newest.is_note AND NOT what.is_rx THEN coalesce((SELECT w.username FROM users w WHERE w.id = note.user_id), 'Someone') END, " <>
               "CASE WHEN what.is_rx THEN coalesce((SELECT w.username FROM users w WHERE w.id = rx.user_id), 'Someone') END, " <>
               "rx.reaction, fresh.people, fresh.messages, " <>
               "CASE WHEN what.is_rx THEN left(rx.body, 600) WHEN newest.is_note THEN left(note.body, 600) " <>
               "WHEN agent.kind = 'approval' THEN agent.approval_title ELSE left(agent.body, 600) END"

  @doc """
  The bell's entries for a member of this workspace, newest first, older
  than `before_ms` (0: now), at most `limit`. Nothing for an account that
  holds no role here.
  """
  @spec bell_notes(scope(), String.t(), non_neg_integer(), pos_integer()) :: [map()]
  def bell_notes(scope, user_id, before_ms, limit) do
    query!(
      scope,
      "SELECT #{@bell_cols} " <>
        @bell_news <>
        " AND ($2::bigint = 0 OR #{@bell_at} < $2::bigint) ORDER BY #{@bell_at} DESC, t.id DESC LIMIT $3",
      [user_id, before_ms, limit]
    ).rows
    |> Enum.map(&bell_row/1)
  end

  defp bell_row([id, title, ms, approval, unread, note_by, reacted_by, reaction, people, msgs, words]) do
    %{
      thread_id: id,
      title: title,
      latest_ms: ms,
      approval: approval == true,
      unread: unread,
      note_by: note_by,
      reacted_by: reacted_by,
      reaction: reacted_by && reaction,
      reactors: max(people || 0, 1),
      reacted_messages: max(msgs || 0, 1),
      words: words || ""
    }
  end

  @doc "How many threads of this workspace have news for the member (0 for no role)."
  @spec bell_unread(scope(), String.t()) :: non_neg_integer()
  def bell_unread(scope, user_id) do
    [[n]] = query!(scope, "SELECT count(*) " <> @bell_news <> " AND what.unread", [user_id]).rows
    n
  end

  @doc """
  Mark a thread read up to its newest message at or before `at_ms`, and
  its reactions on the reader's texts seen up to the same moment.
  """
  @spec bell_mark(scope(), String.t(), integer(), integer()) :: :ok
  def bell_mark(scope, user_id, thread_id, at_ms) do
    case query!(
           scope,
           "SELECT max(id) FROM messages WHERE workspace_id = $W AND thread_id = $1 " <>
             "AND inserted_at < (to_timestamp(($2::bigint + 1)::double precision / 1000) AT TIME ZONE 'UTC')",
           [thread_id, at_ms]
         ).rows do
      [[id]] when is_integer(id) -> mark_read(scope, user_id, thread_id, id, at_ms + 1)
      _ -> :ok
    end
  end

  # ---------- Releases ----------

  @release_cols """
  r.id, r.version, r.number, r.sha, r.body, r.thread_ids,
  (extract(epoch from r.shipped_at) * 1000)::bigint,
  (extract(epoch from r.inserted_at) * 1000)::bigint,
  r.agent_id,
  (SELECT a.kind FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.agent_id),
  (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.agent_id),
  (SELECT a.minted_by::text FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.agent_id)
  """

  @doc """
  The workspace's releases, newest first (by number), each numbered below
  `before` (nil: the newest), at most `limit`. Each carries the threads it
  names as `%{id, title}` (titles as they are now; a thread gone is left
  out) and who recorded it.
  """
  @spec releases(scope(), integer() | nil, pos_integer()) :: [map()]
  def releases(scope, before, limit) do
    {where, params} =
      case before do
        nil -> {"", [limit]}
        n -> {" AND r.number < $2", [limit, n]}
      end

    rows =
      query!(
        scope,
        "SELECT #{@release_cols} FROM releases r WHERE r.workspace_id = $W#{where} ORDER BY r.number DESC LIMIT $1",
        params
      ).rows

    ids = rows |> Enum.flat_map(fn [_, _, _, _, _, ids | _] -> ids end) |> Enum.uniq()
    titles = thread_titles(scope, ids)
    named = rows |> Enum.map(&List.last/1) |> Enum.reject(&is_nil/1) |> names()

    linked =
      rows
      |> Enum.flat_map(fn [_, _, _, _, body | _] -> Rules.links(body) end)
      |> Enum.uniq()
      |> then(&Aveline.Docs.Links.resolve(scope, &1))

    Enum.map(rows, &release_map(&1, titles, named, linked))
  end

  defp thread_titles(_scope, []), do: %{}

  defp thread_titles(scope, ids) do
    query!(scope, "SELECT id, title FROM threads WHERE workspace_id = $W AND id = ANY($1)", [ids]).rows
    |> Map.new(fn [id, title] -> {id, title} end)
  end

  defp release_map(
         [id, version, number, sha, body, thread_ids, shipped_ms, inserted_ms, agent_id, kind, name, minted_by],
         titles,
         named,
         linked
       ) do
    %{
      links: Aveline.Docs.Links.of(Rules.links(body), linked),
      id: id,
      version: version,
      number: number,
      sha: sha,
      body: body,
      threads: for(t <- thread_ids, Map.has_key?(titles, t), do: %{id: t, title: Map.fetch!(titles, t)}),
      shipped_ms: shipped_ms,
      inserted_ms: inserted_ms,
      recorded_by: %{
        id: agent_id,
        kind: kind,
        name: name,
        minted_by_id: minted_by,
        minted_by_name: minted_by && Map.get(named, minted_by)
      }
    }
  end

  @doc """
  Write a release, or replace the one with its version (its words, commit,
  threads, time and the agent that wrote it; `inserted_at` is kept).
  Answers it as read back.
  """
  @spec put_release(scope(), map()) :: map()
  def put_release(scope, %{version: version} = draft) do
    [[id]] =
      query!(
        scope,
        "INSERT INTO releases " <>
          "(workspace_id, version, number, sha, body, thread_ids, agent_id, shipped_at, inserted_at, updated_at) " <>
          "VALUES ($W, $1, $2, $3, $4, $5, $7, (to_timestamp($6::bigint::double precision / 1000) AT TIME ZONE 'UTC'), " <>
          "(now() AT TIME ZONE 'UTC'), (now() AT TIME ZONE 'UTC')) " <>
          "ON CONFLICT (workspace_id, version) DO UPDATE SET sha = EXCLUDED.sha, body = EXCLUDED.body, " <>
          "thread_ids = EXCLUDED.thread_ids, shipped_at = EXCLUDED.shipped_at, agent_id = EXCLUDED.agent_id, " <>
          "updated_at = EXCLUDED.updated_at RETURNING id",
        [version, draft.number, draft.sha, draft.body, draft.thread_ids, draft.shipped_ms, draft.agent_id]
      ).rows

    rows = query!(scope, "SELECT #{@release_cols} FROM releases r WHERE r.workspace_id = $W AND r.id = $1", [id]).rows
    [row] = rows
    [_, _, _, _, _, ids | _] = row
    named = rows |> Enum.map(&List.last/1) |> Enum.reject(&is_nil/1) |> names()
    Aveline.Docs.Links.mentioned_in_release(scope, id, draft.body)
    linked = Aveline.Docs.Links.resolve(scope, Rules.links(draft.body))
    release_map(row, thread_titles(scope, ids), named, linked)
  end

  # ---------- Forms and grids (their own modules use these) ----------

  @doc false
  @spec run!(scope(), String.t(), list()) :: Postgrex.Result.t()
  def run!(scope, sql, params), do: query!(scope, sql, params)

  @doc false
  @spec run(scope(), String.t(), list()) :: {:ok, Postgrex.Result.t()} | {:error, term()}
  def run(scope, sql, params), do: query(scope, sql, params)
end
