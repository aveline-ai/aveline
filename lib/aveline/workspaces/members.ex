defmodule Aveline.Workspaces.Members do
  @moduledoc """
  The store of who holds a role in a workspace, its invite link and its
  membership events (`memberships`, `invites`, `membership_events`). It
  decides nothing on its own: every change is decided by
  `Aveline.Workspaces.MemberRules`, called **inside** the change's
  transaction with the facts read there under the workspace row's lock
  (the actor's role now, the target's, the owners counted), so two owners
  at once cannot both pass the last-owner rule. Every SQL statement names
  its workspace; an invite is first found by its token alone (the token
  names its workspace).
  """

  alias Aveline.Chat.Scope
  alias Aveline.Repo
  alias Aveline.Workspaces.{Invite, MemberRules}

  @type role :: MemberRules.role()

  @typedoc "One member as the Team page lists them."
  @type member :: %{
          id: String.t(),
          name: String.t() | nil,
          role: String.t(),
          joined_at: DateTime.t(),
          invited_by: %{id: String.t(), name: String.t() | nil} | nil
        }

  @doc "Everyone with a role here, by name, with when they joined and who invited them."
  @spec list(Scope.t()) :: [member()]
  def list(%Scope{} = scope) do
    run!(
      scope,
      "SELECT u.id::text, u.username, ms.role, ms.inserted_at, ms.invited_by::text, iu.username " <>
        "FROM memberships ms JOIN users u ON u.id = ms.user_id LEFT JOIN users iu ON iu.id = ms.invited_by " <>
        "WHERE ms.workspace_id = $W ORDER BY lower(u.username)",
      []
    ).rows
    |> Enum.map(fn [id, name, role, joined, by, by_name] ->
      %{
        id: id,
        name: name,
        role: role,
        joined_at: utc(joined),
        invited_by: by && %{id: by, name: by_name}
      }
    end)
  end

  @typedoc "A membership change that landed: what it did, and the target's role before and after."
  @type changed :: %{effect: MemberRules.effect(), from: role() | nil, to: role() | nil}

  @doc """
  Change `target`'s membership as `actor` (`MemberRules.decide/4`), in one
  transaction under the workspace row's lock: read the actor's role and
  the target's and count the owners; decide; write the role (or delete
  the membership); revoke a departing person's builder keys; record the
  event. `{:error, :not_a_member}` when the actor holds no role any more.
  """
  @spec change(Scope.t(), String.t(), String.t(), MemberRules.action(), DateTime.t()) ::
          {:ok, changed()} | {:error, MemberRules.refusal() | :not_a_member}
  def change(%Scope{} = scope, actor_id, target_id, action, now) do
    Repo.transaction(fn ->
      lock(scope)

      with {:ok, actor_role} <- role_of(scope, actor_id),
           target_role = role_or_nil(scope, target_id),
           {:ok, effect} <- MemberRules.decide(actor_role, action, target_role, owners(scope)) do
        after_role = MemberRules.role_after(effect, target_role)
        :ok = write(scope, actor_id, target_id, effect, after_role, now)
        :ok = record(scope, target_id, actor_id, MemberRules.event(effect), target_role, after_role, now)
        %{effect: effect, from: target_role, to: after_role}
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
  end

  @doc """
  An operator sets `target`'s role here (`to`: a role, or nil to take it
  away), decided by `MemberRules.operator_decide/3` under the workspace
  row's lock; `write?` false decides and rolls back (a dry run). Each
  change is a membership event with no actor (the operator); a removal
  revokes the person's builders here. `{:ok, %{effect, from, to}}`.
  """
  @spec operator_set(Scope.t(), String.t(), role() | nil, boolean(), DateTime.t()) ::
          {:ok, %{effect: MemberRules.operator_effect(), from: role() | nil, to: role() | nil}}
          | {:error, :last_owner | :no_such_member}
  def operator_set(%Scope{} = scope, target_id, to, write?, now) do
    result =
      Repo.transaction(fn ->
        lock(scope)
        from = role_or_nil(scope, target_id)

        case MemberRules.operator_decide(from, to, owners(scope)) do
          {:ok, effect} ->
            if write?, do: operator_write(scope, target_id, effect, to, from, now)
            outcome = %{effect: effect, from: from, to: if(effect == :unchanged, do: from, else: to)}
            if write?, do: outcome, else: Repo.rollback({:dry, outcome})

          {:error, reason} ->
            Repo.rollback(reason)
        end
      end)

    case result do
      {:error, {:dry, outcome}} -> {:ok, outcome}
      other -> other
    end
  end

  defp operator_write(_scope, _target, :unchanged, _to, _from, _now), do: :ok

  defp operator_write(scope, target, :add, to, _from, now) do
    run!(
      scope,
      "INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) " <>
        "VALUES ($W, $1::text::uuid, $2, $3, $3)",
      [target, Atom.to_string(to), now]
    )

    record(scope, target, nil, "joined", nil, to, now)
  end

  defp operator_write(scope, target, :remove, nil, from, now) do
    :ok = write(scope, nil, target, :remove, nil, now)
    record(scope, target, nil, "removed", from, nil, now)
  end

  defp operator_write(scope, target, effect, to, from, now) when effect in [:promote, :demote] do
    :ok = write(scope, nil, target, effect, to, now)
    record(scope, target, nil, MemberRules.event(effect), from, to, now)
  end

  @doc "Whether the actor may do an action that touches nobody (make the invite, read the events)."
  @spec may?(Scope.t(), String.t(), :invite | :read_events) :: :ok | {:error, MemberRules.refusal() | :not_a_member}
  def may?(%Scope{} = scope, actor_id, action) do
    with {:ok, role} <- role_of(scope, actor_id),
         {:ok, _effect} <- MemberRules.decide(role, action, nil, owners(scope)) do
      :ok
    end
  end

  defp write(_scope, _actor, _target, :unchanged, _role, _now), do: :ok

  defp write(scope, actor, target, effect, nil, now) when effect in [:leave, :remove] do
    run!(scope, "DELETE FROM memberships WHERE workspace_id = $W AND user_id = $1::text::uuid", [target])

    # Their builder keys stop with their membership
    # (`Aveline.Agents.BuilderRules.after_role_change/1`), each an agent
    # event, so the history says who removed it.
    revoked =
      run!(
        scope,
        "UPDATE agents SET revoked_at = $2 WHERE workspace_id = $W AND kind = 'builder' " <>
          "AND user_id = $1::text::uuid AND revoked_at IS NULL RETURNING id",
        [target, now]
      ).rows

    for [agent_id] <- revoked, do: Aveline.Agents.Builders.add_event(scope, "removed", actor, target, agent_id, now)

    :ok
  end

  # A promotion or demotion keeps the person's builder: an owner's and a
  # member's have the same powers (`BuilderRules.after_role_change/1`).
  defp write(scope, _actor, target, effect, role, now) when effect in [:promote, :demote] do
    run!(
      scope,
      "UPDATE memberships SET role = $2, updated_at = $3 WHERE workspace_id = $W AND user_id = $1::text::uuid",
      [target, Atom.to_string(role), now]
    )

    :ok
  end

  defp record(_scope, _target, _actor, nil, _from, _to, _now), do: :ok

  defp record(scope, target, actor, kind, from, to, now) do
    run!(
      scope,
      "INSERT INTO membership_events (id, workspace_id, user_id, actor_id, kind, from_role, to_role, inserted_at) " <>
        "VALUES (gen_random_uuid(), $W, $1::text::uuid, $2::text::uuid, $3, $4, $5, $6)",
      [target, actor, kind, role_text(from), role_text(to), now]
    )

    :ok
  end

  defp role_text(nil), do: nil
  defp role_text(role), do: Atom.to_string(role)

  @typedoc "A membership event as owners read it."
  @type event :: %{
          kind: String.t(),
          user: %{id: String.t() | nil, name: String.t() | nil},
          actor: %{id: String.t() | nil, name: String.t() | nil},
          from_role: String.t() | nil,
          to_role: String.t() | nil,
          at: DateTime.t()
        }

  @doc "The workspace's membership events, newest first (at most 200)."
  @spec events(Scope.t()) :: [event()]
  def events(%Scope{} = scope) do
    run!(
      scope,
      "SELECT e.kind, e.user_id::text, u.username, e.actor_id::text, a.username, e.from_role, e.to_role, e.inserted_at " <>
        "FROM membership_events e LEFT JOIN users u ON u.id = e.user_id LEFT JOIN users a ON a.id = e.actor_id " <>
        "WHERE e.workspace_id = $W ORDER BY e.inserted_at DESC LIMIT 200",
      []
    ).rows
    |> Enum.map(fn [kind, uid, uname, aid, aname, from, to, at] ->
      %{
        kind: kind,
        user: %{id: uid, name: uname},
        actor: %{id: aid, name: aname},
        from_role: from,
        to_role: to,
        at: utc(at)
      }
    end)
  end

  # ---------- Invites ----------

  @doc "The workspace's active invite (not revoked, not expired at `now`), or nil."
  @spec active_invite(Scope.t(), DateTime.t()) :: Invite.t() | nil
  def active_invite(%Scope{} = scope, now) do
    case run!(scope, invite_select() <> "AND i.revoked_at IS NULL AND i.expires_at > $1", [now]).rows do
      [row] -> to_invite(row)
      [] -> nil
    end
  end

  @doc """
  A new invite link: any active one is revoked by the same actor, in the
  same transaction, and the new one written with only its token's hash.
  """
  @spec make_invite(Scope.t(), String.t(), binary(), DateTime.t()) :: Invite.t()
  def make_invite(%Scope{} = scope, actor_id, token_hash, now) do
    {:ok, invite} =
      Repo.transaction(fn ->
        lock(scope)
        revoke_active(scope, actor_id, now)

        run!(
          scope,
          "INSERT INTO invites (id, workspace_id, token_hash, created_by, expires_at, inserted_at) " <>
            "VALUES (gen_random_uuid(), $W, $1, $2::text::uuid, $3, $4)",
          [token_hash, actor_id, DateTime.add(now, MemberRules.invite_ttl_s(), :second), now]
        )

        active_invite(scope, now)
      end)

    invite
  end

  @doc "Revoke the active invite: true when there was one."
  @spec revoke_invite(Scope.t(), String.t(), DateTime.t()) :: boolean()
  def revoke_invite(%Scope{} = scope, actor_id, now), do: revoke_active(scope, actor_id, now) > 0

  defp revoke_active(scope, actor_id, now) do
    run!(
      scope,
      "UPDATE invites SET revoked_at = $2, revoked_by = $1::text::uuid WHERE workspace_id = $W AND revoked_at IS NULL",
      [actor_id, now]
    ).num_rows
  end

  @doc """
  The invite a token names, whatever its state, with the workspace it is
  for: found by its token's hash alone (the token names its workspace).
  """
  @spec by_token(binary()) :: {Scope.t(), String.t(), Invite.t()} | nil
  def by_token(token_hash) do
    case Repo.query!(
           "SELECT w.id::text, w.slug, w.name FROM invites i JOIN workspaces w ON w.id = i.workspace_id " <>
             "WHERE i.token_hash = $1 AND w.deleted_at IS NULL",
           [token_hash]
         ).rows do
      [[id, slug, name]] ->
        scope = Scope.of(id, slug)

        case run!(scope, invite_select() <> "AND i.token_hash = $1", [token_hash]).rows do
          [row] -> {scope, name, to_invite(row)}
          [] -> nil
        end

      [] ->
        nil
    end
  end

  @doc """
  The invite an id names, whatever its state, with its workspace: what a
  sign-in carried on to the join page (`/invite/continue`) reads.
  """
  @spec by_id(Ecto.UUID.t()) :: {Scope.t(), String.t(), Invite.t()} | nil
  def by_id(invite_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(invite_id),
         [[id, slug, name]] <-
           Repo.query!(
             "SELECT w.id::text, w.slug, w.name FROM invites i JOIN workspaces w ON w.id = i.workspace_id " <>
               "WHERE i.id = $1::text::uuid AND w.deleted_at IS NULL",
             [uuid]
           ).rows,
         scope = Scope.of(id, slug),
         [row] <- run!(scope, invite_select() <> "AND i.id = $1::text::uuid", [uuid]).rows do
      {scope, name, to_invite(row)}
    else
      _ -> nil
    end
  end

  @doc "Whether an invite (by id) is valid at `now`: a sign-in in SIGNUP=invite asks this at redemption."
  @spec valid_invite?(Ecto.UUID.t() | nil, DateTime.t()) :: boolean()
  def valid_invite?(nil, _now), do: false

  def valid_invite?(invite_id, now) do
    case Repo.query!(
           "SELECT i.revoked_at, i.expires_at FROM invites i JOIN workspaces w ON w.id = i.workspace_id " <>
             "WHERE i.id = $1::text::uuid AND w.deleted_at IS NULL",
           [invite_id]
         ).rows do
      [[revoked_at, expires_at]] ->
        MemberRules.invite_state(%{revoked_at: utc(revoked_at), expires_at: utc(expires_at)}, now) == :valid

      [] ->
        false
    end
  end

  @doc """
  Join by an invite, as a member, in one transaction under the workspace
  row's lock: the invite read again there (`MemberRules.decide_join/2`),
  the membership written with who made the invite, the event recorded.
  """
  @spec join(Scope.t(), Ecto.UUID.t(), String.t(), DateTime.t()) ::
          {:ok, :join | :already_in} | {:error, :unknown}
  def join(%Scope{} = scope, invite_id, user_id, now) do
    Repo.transaction(fn ->
      lock(scope)

      [invite] =
        run!(scope, invite_select() <> "AND i.id = $1::text::uuid", [invite_id]).rows
        |> Enum.map(&to_invite/1)

      case MemberRules.decide_join(MemberRules.invite_state(invite, now), role_or_nil(scope, user_id)) do
        {:ok, :join} ->
          run!(
            scope,
            "INSERT INTO memberships (workspace_id, user_id, role, invited_by, inserted_at, updated_at) " <>
              "VALUES ($W, $1::text::uuid, 'member', $2::text::uuid, $3, $3)",
            [user_id, invite.created_by, now]
          )

          :ok = record(scope, user_id, user_id, "joined", nil, :member, now)
          :join

        {:ok, :already_in} ->
          :already_in

        {:error, :unknown} ->
          Repo.rollback(:unknown)
      end
    end)
  end

  defp invite_select,
    do:
      "SELECT i.id::text, i.created_by::text, i.inserted_at, i.expires_at, i.revoked_at FROM invites i " <>
        "WHERE i.workspace_id = $W "

  defp to_invite([id, created_by, created_at, expires_at, revoked_at]),
    do: %Invite{
      id: id,
      created_by: created_by,
      created_at: utc(created_at),
      expires_at: utc(expires_at),
      revoked_at: utc(revoked_at)
    }

  defp utc(nil), do: nil
  defp utc(%DateTime{} = at), do: at
  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")

  # ---------- Plumbing ----------

  # The workspace's row, locked for the transaction: every membership
  # change in this workspace waits its turn.
  defp lock(scope), do: run!(scope, "SELECT id FROM workspaces WHERE id = $W FOR UPDATE", [])

  defp role_of(scope, user_id) do
    case role_or_nil(scope, user_id) do
      nil -> {:error, :not_a_member}
      role -> {:ok, role}
    end
  end

  defp role_or_nil(scope, user_id) do
    with {:ok, uuid} <- Ecto.UUID.cast(user_id),
         [[role]] <-
           run!(scope, "SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $1::text::uuid", [uuid]).rows,
         {:ok, role} <- MemberRules.parse_role(role) do
      role
    else
      _ -> nil
    end
  end

  defp owners(scope) do
    [[n]] = run!(scope, "SELECT count(*) FROM memberships WHERE workspace_id = $W AND role = 'owner'", []).rows
    n
  end

  defp run!(scope, sql, params), do: Aveline.Chat.Store.run!(scope, sql, params)
end
