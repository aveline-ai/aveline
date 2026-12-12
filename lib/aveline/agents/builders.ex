defmodule Aveline.Agents.Builders do
  @moduledoc """
  The store of builder agents and "My agent" (`agents` of kind builder,
  `agent_prefs`, `agent_requests`, `agent_events`, `agent_event_reads`),
  lifted from the Workshop's store. It decides nothing: who may is
  `Aveline.Agents.BuilderRules`, asked inside a transaction where the
  facts must not move (a reveal under the request's row lock). Every
  statement names its workspace, but the one that finds a person's own
  keys in every workspace ("Revoke my agent keys").

  A builder is **active** while it is not revoked and its person holds a
  role in its workspace; a key is shown once and kept as its sha256.
  """

  alias Aveline.Agents
  alias Aveline.Agents.{BuilderRules, Request}
  alias Aveline.Chat.Scope
  alias Aveline.Repo

  @active "a.revoked_at IS NULL AND EXISTS " <>
            "(SELECT 1 FROM memberships ms WHERE ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id)"
  @name "(coalesce((SELECT u.username FROM users u WHERE u.id = a.user_id), 'Someone') || '''s agent')"
  @seen "(SELECT (extract(epoch from p.seen_at) * 1000)::bigint FROM presence p " <>
          "WHERE p.workspace_id = a.workspace_id AND p.key = 'builder:' || a.id::text)"
  @threads "(SELECT count(*) FROM threads t WHERE t.workspace_id = a.workspace_id AND t.agent_id = a.id)"

  @doc "The person's active builder here: `%{id, name, seen_ms, threads}` or nil."
  @spec builder_of(Scope.t(), String.t()) :: map() | nil
  def builder_of(%Scope{} = scope, user_id) do
    case run!(
           scope,
           "SELECT a.id, #{@name}, #{@seen}, #{@threads} FROM agents a WHERE a.workspace_id = $W " <>
             "AND a.kind = 'builder' AND a.user_id = $1::text::uuid AND #{@active}",
           [user_id]
         ).rows do
      [[id, name, seen, threads]] -> %{id: id, name: name, seen_ms: seen, threads: threads}
      [] -> nil
    end
  end

  @doc "The person's builder not yet revoked (active or not), as `%{id, user_id}`, or nil."
  @spec unrevoked_of(Scope.t(), String.t()) :: map() | nil
  def unrevoked_of(%Scope{} = scope, user_id) do
    case run!(
           scope,
           "SELECT a.id, a.user_id::text FROM agents a WHERE a.workspace_id = $W AND a.kind = 'builder' " <>
             "AND a.user_id = $1::text::uuid AND a.revoked_at IS NULL",
           [user_id]
         ).rows do
      [[id, uid]] -> %{id: id, user_id: uid}
      [] -> nil
    end
  end

  @doc "An unrevoked builder by id, as `%{id, user_id}`, or nil."
  @spec unrevoked_by_id(Scope.t(), pos_integer()) :: map() | nil
  def unrevoked_by_id(%Scope{} = scope, id) do
    case run!(
           scope,
           "SELECT a.id, a.user_id::text FROM agents a WHERE a.workspace_id = $W AND a.kind = 'builder' " <>
             "AND a.id = $1 AND a.revoked_at IS NULL",
           [id]
         ).rows do
      [[id, uid]] -> %{id: id, user_id: uid}
      [] -> nil
    end
  end

  @doc "Every unrevoked builder here and its person, newest first: `%{id, name, user_id, active, seen_ms, threads}`."
  @spec unrevoked(Scope.t()) :: [map()]
  def unrevoked(%Scope{} = scope) do
    run!(
      scope,
      "SELECT a.id, #{@name}, a.user_id::text, #{@active}, #{@seen}, #{@threads} FROM agents a " <>
        "WHERE a.workspace_id = $W AND a.kind = 'builder' AND a.revoked_at IS NULL ORDER BY a.id DESC",
      []
    ).rows
    |> Enum.map(fn [id, name, uid, active, seen, threads] ->
      %{id: id, name: name, user_id: uid, active: active, seen_ms: seen, threads: threads}
    end)
  end

  @doc """
  Write a person's builder: the key's hash and last four. `{:ok, %{id,
  name}}`, or `{:error, :has_agent}` when they have one (the unique index
  decides a race). The key itself is the caller's to show once.
  """
  @spec insert(Scope.t(), String.t(), String.t(), String.t(), DateTime.t()) ::
          {:ok, %{id: pos_integer(), name: String.t()}} | {:error, :has_agent}
  def insert(%Scope{} = scope, user_id, minted_by, key, now) do
    case Aveline.Chat.Store.run(
           scope,
           "INSERT INTO agents (workspace_id, kind, user_id, minted_by, token_hash, suffix, inserted_at) " <>
             "VALUES ($W, 'builder', $1::text::uuid, $2::text::uuid, $3, $4, $5) RETURNING id",
           [user_id, minted_by, Agents.hash(key), Agents.Rules.suffix(key), now]
         ) do
      {:ok, %{rows: [[id]]}} ->
        [[name]] = run!(scope, "SELECT #{@name} FROM agents a WHERE a.workspace_id = $W AND a.id = $1", [id]).rows
        {:ok, %{id: id, name: name}}

      {:error, %Postgrex.Error{postgres: %{constraint: "agents_one_live_builder_a_person"}}} ->
        {:error, :has_agent}
    end
  end

  @doc "Revoke a builder here: true when this call wrote it."
  @spec revoke(Scope.t(), pos_integer(), DateTime.t()) :: boolean()
  def revoke(%Scope{} = scope, id, now) do
    run!(
      scope,
      "UPDATE agents SET revoked_at = $2 WHERE workspace_id = $W AND id = $1 AND kind = 'builder' AND revoked_at IS NULL",
      [id, now]
    ).num_rows == 1
  end

  @doc """
  "Revoke my agent keys": every builder of this person, in every
  workspace, revoked now. `[{workspace_id, agent_id}]` of those revoked.
  """
  @spec revoke_all_of(String.t(), DateTime.t()) :: [{String.t(), pos_integer()}]
  def revoke_all_of(user_id, now) do
    Repo.query!(
      "UPDATE agents SET revoked_at = $2 WHERE kind = 'builder' AND user_id = $1::text::uuid " <>
        "AND revoked_at IS NULL RETURNING workspace_id::text, id",
      [user_id, now]
    ).rows
    |> Enum.map(fn [ws, id] -> {ws, id} end)
  end

  # ---------- Routing ----------

  @doc "The person's choice for the threads they start here: auto (the default), mine or main."
  @spec route_pref(Scope.t(), String.t()) :: String.t()
  def route_pref(%Scope{} = scope, user_id) do
    case run!(scope, "SELECT route FROM agent_prefs WHERE workspace_id = $W AND user_id = $1::text::uuid", [user_id]).rows do
      [[route]] -> route
      [] -> "auto"
    end
  end

  @spec put_route_pref(Scope.t(), String.t(), String.t(), DateTime.t()) :: :ok
  def put_route_pref(%Scope{} = scope, user_id, route, now) do
    run!(
      scope,
      "INSERT INTO agent_prefs (workspace_id, user_id, route, updated_at) VALUES ($W, $1::text::uuid, $2, $3) " <>
        "ON CONFLICT (workspace_id, user_id) DO UPDATE SET route = EXCLUDED.route, updated_at = EXCLUDED.updated_at",
      [user_id, route, now]
    )

    :ok
  end

  @doc "Which agent owns a thread this person starts now (`BuilderRules.route/3`): a builder's id, or nil."
  @spec route_for(Scope.t(), String.t(), integer()) :: pos_integer() | nil
  def route_for(%Scope{} = scope, user_id, now_ms) do
    case builder_of(scope, user_id) do
      nil -> nil
      b -> BuilderRules.route(route_pref(scope, user_id), b.id, Aveline.Chat.Rules.online?(b.seen_ms, now_ms))
    end
  end

  # ---------- Requests ----------

  @request_cols "r.id, r.user_id::text, r.state, r.decided_by::text, " <>
                  "(extract(epoch from r.inserted_at) * 1000)::bigint, " <>
                  "(extract(epoch from r.decided_at) * 1000)::bigint"

  # An approval is good for a day; past it, it is as if never approved.
  @approval_live "r.decided_at > (now() AT TIME ZONE 'UTC') - interval '#{BuilderRules.approval_hours()} hours'"
  @open "(r.state = 'pending' OR (r.state = 'approved' AND #{@approval_live}))"

  defp request_map([id, uid, state, decided_by, at_ms, decided_ms]),
    do: %Request{
      id: id,
      user_id: uid,
      state: BuilderRules.request_state!(state),
      decided_by: decided_by,
      at_ms: at_ms,
      decided_ms: decided_ms
    }

  @doc "The person's open request (pending, or approved within the day), or nil."
  @spec open_request(Scope.t(), String.t()) :: Request.t() | nil
  def open_request(%Scope{} = scope, user_id) do
    case run!(
           scope,
           "SELECT #{@request_cols} FROM agent_requests r WHERE r.workspace_id = $W " <>
             "AND r.user_id = $1::text::uuid AND #{@open}",
           [user_id]
         ).rows do
      [row] -> request_map(row)
      [] -> nil
    end
  end

  @doc "A request here by id, or nil."
  @spec request(Scope.t(), pos_integer()) :: Request.t() | nil
  def request(%Scope{} = scope, id) do
    case run!(scope, "SELECT #{@request_cols} FROM agent_requests r WHERE r.workspace_id = $W AND r.id = $1", [id]).rows do
      [row] -> request_map(row)
      [] -> nil
    end
  end

  @doc "Every open request here, oldest first."
  @spec open_requests(Scope.t()) :: [Request.t()]
  def open_requests(%Scope{} = scope) do
    run!(
      scope,
      "SELECT #{@request_cols} FROM agent_requests r WHERE r.workspace_id = $W AND #{@open} ORDER BY r.id",
      []
    ).rows
    |> Enum.map(&request_map/1)
  end

  @doc "File a request: `{:ok, request}`, or `{:error, :request_open}` (the unique index)."
  @spec insert_request(Scope.t(), String.t(), DateTime.t()) :: {:ok, Request.t()} | {:error, :request_open}
  def insert_request(%Scope{} = scope, user_id, now) do
    # An approval past its day is void: the member may ask again.
    run!(
      scope,
      "UPDATE agent_requests r SET state = 'void' WHERE r.workspace_id = $W AND r.user_id = $1::text::uuid " <>
        "AND r.state = 'approved' AND NOT (#{@approval_live})",
      [user_id]
    )

    case Aveline.Chat.Store.run(
           scope,
           "INSERT INTO agent_requests (workspace_id, user_id, state, inserted_at) " <>
             "VALUES ($W, $1::text::uuid, 'pending', $2) RETURNING id",
           [user_id, now]
         ) do
      {:ok, %{rows: [[id]]}} -> {:ok, request(scope, id)}
      {:error, %Postgrex.Error{postgres: %{constraint: "agent_requests_one_open"}}} -> {:error, :request_open}
    end
  end

  @doc """
  Answer a pending request, once (`WHERE state = 'pending'`), and only
  while the answerer is an owner here at that moment. True when written.
  """
  @spec decide_request(Scope.t(), pos_integer(), String.t(), String.t(), DateTime.t()) :: boolean()
  def decide_request(%Scope{} = scope, id, state, owner_id, now) when state in ["approved", "declined"] do
    run!(
      scope,
      "UPDATE agent_requests SET state = $2, decided_by = $3::text::uuid, decided_at = $4 " <>
        "WHERE workspace_id = $W AND id = $1 AND state = 'pending' AND EXISTS (SELECT 1 FROM memberships ms " <>
        "WHERE ms.workspace_id = $W AND ms.user_id = $3::text::uuid AND ms.role = 'owner')",
      [id, state, owner_id, now]
    ).num_rows == 1
  end

  @doc """
  Reveal the person's approved request: in one transaction holding its
  row, read the facts (`BuilderRules.reveal/1`), and on `:mint` write the
  builder and its "added" event and mark the request revealed. An
  approver no longer an owner voids it. `{:ok, %{id, name, event_id}}` or
  `{:error, reason}`.
  """
  @spec reveal(Scope.t(), String.t(), String.t(), DateTime.t()) :: {:ok, map()} | {:error, BuilderRules.refusal()}
  def reveal(%Scope{} = scope, user_id, key, now) do
    Repo.transaction(fn ->
      facts =
        run!(
          scope,
          "SELECT r.id, (SELECT role FROM memberships WHERE workspace_id = $W AND user_id = r.decided_by), " <>
            "(SELECT role FROM memberships WHERE workspace_id = $W AND user_id = r.user_id) " <>
            "FROM agent_requests r WHERE r.workspace_id = $W AND r.user_id = $1::text::uuid " <>
            "AND r.state = 'approved' AND #{@approval_live} FOR UPDATE OF r",
          [user_id]
        ).rows

      {request_id, decision} =
        case facts do
          [[id, approver, member]] ->
            {id,
             BuilderRules.reveal(%{
               approved: true,
               approver_role: role(approver),
               member_role: role(member),
               has_agent: unrevoked_of(scope, user_id) != nil
             })}

          [] ->
            {nil, BuilderRules.reveal(%{approved: false, approver_role: nil, member_role: nil, has_agent: false})}
        end

      case decision do
        :mint ->
          case insert(scope, user_id, user_id, key, now) do
            {:ok, agent} ->
              run!(
                scope,
                "UPDATE agent_requests SET state = 'revealed', agent_id = $2 WHERE workspace_id = $W AND id = $1",
                [request_id, agent.id]
              )

              Map.put(agent, :event_id, add_event(scope, "added", user_id, user_id, agent.id, now))

            {:error, :has_agent} ->
              Repo.rollback(:has_agent)
          end

        {:error, :approver_gone} ->
          run!(scope, "UPDATE agent_requests SET state = 'void' WHERE workspace_id = $W AND id = $1", [request_id])
          :approver_gone

        {:error, reason} ->
          Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, :approver_gone} -> {:error, :approver_gone}
      other -> other
    end
  end

  defp role("owner"), do: :owner
  defp role("member"), do: :member
  defp role(nil), do: nil

  # ---------- Events (the owners' bells, and the history) ----------

  @doc "Record an agent event here: its id."
  @spec add_event(Scope.t(), String.t(), String.t() | nil, String.t() | nil, pos_integer() | nil, DateTime.t()) ::
          pos_integer()
  def add_event(%Scope{} = scope, kind, actor_id, subject_id, agent_id, now)
      when kind in ["added", "requested", "approved", "declined", "removed"] do
    [[id]] =
      run!(
        scope,
        "INSERT INTO agent_events (workspace_id, kind, actor_id, subject_id, agent_id, inserted_at) " <>
          "VALUES ($W, $1, $2::text::uuid, $3::text::uuid, $4, $5) RETURNING id",
        [kind, actor_id, subject_id, agent_id, now]
      ).rows

    id
  end

  @doc "How many events of these kinds this account caused here in the day before `now`."
  @spec events_today(Scope.t(), String.t(), [String.t()], DateTime.t()) :: non_neg_integer()
  def events_today(%Scope{} = scope, actor_id, kinds, now) do
    [[n]] =
      run!(
        scope,
        "SELECT count(*) FROM agent_events WHERE workspace_id = $W AND actor_id = $1::text::uuid " <>
          "AND kind = ANY($2) AND inserted_at > $3",
        [actor_id, kinds, DateTime.add(now, -86_400, :second)]
      ).rows

    n
  end

  # The events a reader's bell shows (`BuilderRules.sees_event?/3`, as SQL):
  # someone else's acts, every one for an owner, those about them for anyone.
  @event_for """
  FROM agent_events e
  JOIN memberships ms ON ms.workspace_id = e.workspace_id AND ms.user_id = $1::text::uuid
  LEFT JOIN agent_event_reads r ON r.workspace_id = e.workspace_id AND r.user_id = ms.user_id
  WHERE e.workspace_id = $W AND e.actor_id IS DISTINCT FROM ms.user_id
    AND (ms.role = 'owner' OR e.subject_id = ms.user_id)
  """

  @doc """
  The reader's agent events, newest first, older than `before_ms` (0:
  now), at most `limit`: `%{id, kind, actor, subject, latest_ms, unread}`.
  """
  @spec bell_notes(Scope.t(), String.t(), non_neg_integer(), pos_integer()) :: [map()]
  def bell_notes(%Scope{} = scope, user_id, before_ms, limit) do
    run!(
      scope,
      "SELECT e.id, e.kind, (SELECT w.username FROM users w WHERE w.id = e.actor_id), " <>
        "(SELECT w.username FROM users w WHERE w.id = e.subject_id), " <>
        "(extract(epoch from e.inserted_at) * 1000)::bigint, e.id > coalesce(r.last_event_id, 0) " <>
        @event_for <>
        " AND ($2::bigint = 0 OR (extract(epoch from e.inserted_at) * 1000)::bigint < $2::bigint) " <>
        "ORDER BY e.id DESC LIMIT $3",
      [user_id, before_ms, limit]
    ).rows
    |> Enum.map(fn [id, kind, actor, subject, ms, unread] ->
      %{id: id, kind: kind, actor: actor, subject: subject, latest_ms: ms, unread: unread}
    end)
  end

  @doc "How many agent events the reader has not read here."
  @spec bell_unread(Scope.t(), String.t()) :: non_neg_integer()
  def bell_unread(%Scope{} = scope, user_id) do
    [[n]] = run!(scope, "SELECT count(*) " <> @event_for <> " AND e.id > coalesce(r.last_event_id, 0)", [user_id]).rows
    n
  end

  @doc "The reader's mark moves forward to `event_id` (never back, never past what they may see)."
  @spec mark(Scope.t(), String.t(), pos_integer()) :: :ok
  def mark(%Scope{} = scope, user_id, event_id) do
    run!(
      scope,
      "INSERT INTO agent_event_reads (workspace_id, user_id, last_event_id) " <>
        "SELECT $W, ms.user_id, max(e.id) " <>
        @event_for <>
        " AND e.id <= $2 GROUP BY ms.user_id " <>
        "ON CONFLICT (workspace_id, user_id) DO UPDATE SET last_event_id = " <>
        "GREATEST(agent_event_reads.last_event_id, EXCLUDED.last_event_id)",
      [user_id, event_id]
    )

    :ok
  end

  # ---------- Moving a thread ----------

  @doc """
  Move a thread to `agent_id` (nil: the deployer) and write the move's
  line by `mover_id` in one transaction. A builder target must still be
  active as it is written (else `{:error, :gone}`). `{:ok, message}`.
  """
  @spec move_thread(Scope.t(), pos_integer(), pos_integer() | nil, String.t(), String.t()) ::
          {:ok, map()} | {:error, :gone}
  def move_thread(%Scope{} = scope, thread_id, agent_id, mover_id, body) do
    Repo.transaction(fn ->
      moved =
        run!(
          scope,
          "UPDATE threads SET agent_id = $2 WHERE workspace_id = $W AND id = $1 " <>
            "AND ($2::bigint IS NULL OR EXISTS (SELECT 1 FROM agents a WHERE a.workspace_id = $W " <>
            "AND a.id = $2 AND a.kind = 'builder' AND #{@active}))",
          [thread_id, agent_id]
        ).num_rows

      if moved != 1, do: Repo.rollback(:gone)

      Aveline.Chat.Store.Messages.post(scope, %{
        thread_id: thread_id,
        user_id: mover_id,
        kind: "move",
        body: body,
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: [],
        move_agent_id: agent_id
      })
    end)
  end

  defp run!(scope, sql, params), do: Aveline.Chat.Store.run!(scope, sql, params)
end
