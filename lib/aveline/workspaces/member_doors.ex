defmodule Aveline.Workspaces.MemberDoors do
  @moduledoc """
  The members doors (docs/api.md, "Members"), each `parse -> load ->
  decide -> write -> render`, deciding through
  `Aveline.Workspaces.MemberRules` (inside the store's transaction for a
  change) and answering in the chat's envelope (`Aveline.Chat.Json`):

      GET    /papi/workspaces/<slug>/members                 everyone, joined, invited by
      GET    /papi/workspaces/<slug>/members/events          owners: who changed whom, when
      POST   /papi/workspaces/<slug>/members/:user_id/role   owners: {role: owner|member}
      DELETE /papi/workspaces/<slug>/members/:user_id        owners: remove someone
      POST   /papi/workspaces/<slug>/leave                   anyone: leave
      GET    /papi/workspaces/<slug>/invites                 owners: the active link's facts
      POST   /papi/workspaces/<slug>/invites                 owners: a new link (shown once)
      DELETE /papi/workspaces/<slug>/invites                 owners: revoke the link

  and, outside any workspace, the link's own doors (`invite_info/3`,
  `accept_json/4`). A member at an owner's door, and an id that names
  nobody here, get the unknown answer (the door matrix's convention); the
  last-owner rule is a 409 that says so. Every change that moves a role
  tells that person's live channels at once (`Aveline.Workspaces.Live`).
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1, invalid: 1]

  alias Aveline.Chat.{Json, Member, Scope}
  alias Aveline.SignIn.Secrets
  alias Aveline.Workspaces.{Invite, Live, MemberRules, Members}

  @spec members_json(Scope.t(), Member.t()) :: Json.answer()
  def members_json(%Scope{} = scope, %Member{}) do
    {:ok, ok([{"members", Enum.map(Members.list(scope), &member_json/1)}])}
  end

  @spec events_json(Scope.t(), Member.t()) :: Json.answer()
  def events_json(%Scope{} = scope, %Member{user_id: actor}) do
    with :ok <- allowed(Members.may?(scope, actor, :read_events)) do
      {:ok, ok([{"events", Enum.map(Members.events(scope), &event_json/1)}])}
    end
  end

  @doc "`POST .../members/:user_id/role {role}`: promote or demote; never the last owner."
  @spec role_json(Scope.t(), Member.t(), term(), term(), DateTime.t()) :: Json.answer()
  def role_json(%Scope{} = scope, %Member{user_id: actor}, raw_user_id, body, now) do
    with {:ok, target} <- target(raw_user_id),
         {:ok, role} <- parsed_role(body),
         {:ok, changed} <- changed(Members.change(scope, actor, target, {:set_role, role}, now)) do
      tell(scope, target, changed)
      {:ok, ok([{"member", member_after(scope, target)}, {"changed", changed.effect != :unchanged}])}
    end
  end

  @doc "`DELETE .../members/:user_id`: an owner removes someone; never the last owner."
  @spec remove_json(Scope.t(), Member.t(), term(), DateTime.t()) :: Json.answer()
  def remove_json(%Scope{} = scope, %Member{user_id: actor}, raw_user_id, now) do
    with {:ok, target} <- target(raw_user_id),
         {:ok, changed} <- changed(Members.change(scope, actor, target, :remove, now)) do
      tell(scope, target, changed)
      {:ok, ok([{"removed", target}])}
    end
  end

  @doc "`POST .../leave`: anyone leaves; the last owner may not."
  @spec leave_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def leave_json(%Scope{} = scope, %Member{user_id: me}, now) do
    with {:ok, changed} <- changed(Members.change(scope, me, me, :leave, now)) do
      tell(scope, me, changed)
      {:ok, ok([{"left", true}])}
    end
  end

  @doc "`GET .../invites`: the active link's facts (never its token), or null."
  @spec invite_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def invite_json(%Scope{} = scope, %Member{user_id: actor}, now) do
    with :ok <- allowed(Members.may?(scope, actor, :invite)) do
      {:ok, ok([{"invite", invite_facts(Members.active_invite(scope, now))}])}
    end
  end

  @doc """
  `POST .../invites`: a new link (the old one stops). Its token is in this
  answer once and never again: the instance keeps only its hash.
  """
  @spec make_invite_json(Scope.t(), Member.t(), String.t(), DateTime.t()) :: Json.answer()
  def make_invite_json(%Scope{} = scope, %Member{user_id: actor}, base_url, now) do
    with :ok <- allowed(Members.may?(scope, actor, :invite)) do
      token = "inv_" <> Secrets.token()
      invite = Members.make_invite(scope, actor, Secrets.hash(token), now)
      link = base_url <> "/invite/" <> token
      {:ok, ok([{"invite", invite_facts(invite)}, {"link", link}, {"token", token}])}
    end
  end

  @doc "`DELETE .../invites`: the link stops. `revoked` says whether there was one."
  @spec revoke_invite_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def revoke_invite_json(%Scope{} = scope, %Member{user_id: actor}, now) do
    with :ok <- allowed(Members.may?(scope, actor, :invite)) do
      {:ok, ok([{"invite", nil}, {"revoked", Members.revoke_invite(scope, actor, now)}])}
    end
  end

  # ---------- The link's own doors ----------

  @typedoc "A link that names a valid invite: its workspace and invite."
  @type held :: {Scope.t(), String.t(), Invite.t()}

  @doc """
  The invite a link's token names, if it is valid at `now` (the invite
  door): `{:ok, held}`, or `:unknown` for anything else (a wrong token,
  revoked, expired), which the caller answers with the unknown answer.
  """
  @spec held(String.t(), DateTime.t()) :: {:ok, held()} | :unknown
  def held(token, now) when is_binary(token) do
    with {_scope, _name, invite} = held <- Members.by_token(Secrets.hash(token)),
         :valid <- MemberRules.invite_state(invite, now) do
      {:ok, held}
    else
      _ -> :unknown
    end
  end

  def held(_token, _now), do: :unknown

  @doc """
  The invite a finished sign-in carried on (its id, from the session:
  `/invite/continue`), if it is valid at `now`; else `:unknown`.
  """
  @spec held_by_id(term(), DateTime.t()) :: {:ok, held()} | :unknown
  def held_by_id(invite_id, now) when is_binary(invite_id) do
    with {_scope, _name, invite} = held <- Members.by_id(invite_id),
         :valid <- MemberRules.invite_state(invite, now) do
      {:ok, held}
    else
      _ -> :unknown
    end
  end

  def held_by_id(_invite_id, _now), do: :unknown

  @doc """
  What a valid link shows: the workspace's name, and the holder's role
  there if they have one (nothing else: not its slug, not its people).
  """
  @spec invite_info(held(), String.t() | nil) :: map()
  def invite_info({scope, name, _invite}, reader_id) do
    role = reader_id && Aveline.Chat.Store.role(scope, reader_id)
    %{workspace: %{name: name}, role: role}
  end

  @doc """
  `POST /papi/invites/<token>/accept`: a signed-in person joins as a
  member (someone already in keeps their role). `{workspace: {id, slug,
  name, role}}`; the unknown answer if the link stopped meanwhile.
  """
  @spec accept_json(held(), String.t(), DateTime.t()) :: Json.answer()
  def accept_json({scope, name, invite}, user_id, now) do
    case Members.join(scope, invite.id, user_id, now) do
      {:ok, _joined_or_in} ->
        role = Aveline.Chat.Store.role(scope, user_id)

        {:ok,
         ok([
           {"workspace", object([{"id", scope.workspace_id}, {"slug", scope.slug}, {"name", name}, {"role", role}])}
         ])}

      {:error, :unknown} ->
        {:error, Aveline.Chat.Rules.not_found()}
    end
  end

  # ---------- Plumbing ----------

  defp target(raw) when is_binary(raw) do
    case Ecto.UUID.cast(raw) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, Aveline.Chat.Rules.not_found()}
    end
  end

  defp target(_raw), do: {:error, Aveline.Chat.Rules.not_found()}

  defp parsed_role(%{"role" => raw}) do
    case MemberRules.parse_role(raw) do
      {:ok, role} -> {:ok, role}
      {:error, :bad_role} -> {:error, invalid("A role is owner or member.")}
    end
  end

  defp parsed_role(_body), do: {:error, invalid("A role is owner or member.")}

  defp changed({:ok, changed}), do: {:ok, changed}
  defp changed({:error, reason}), do: {:error, refusal(reason)}

  defp allowed(:ok), do: :ok
  defp allowed({:error, reason}), do: {:error, refusal(reason)}

  @spec refusal(MemberRules.refusal() | :not_a_member) :: Json.error()
  defp refusal(:owners_only), do: Aveline.Chat.Rules.not_found()
  defp refusal(:no_such_member), do: Aveline.Chat.Rules.not_found()
  defp refusal(:not_a_member), do: Aveline.Chat.Rules.not_found()

  defp refusal(:last_owner),
    do: {:conflict, "last_owner", "A workspace keeps at least one owner: make someone else an owner first."}

  defp tell(_scope, _target, %{effect: :unchanged}), do: :ok

  defp tell(scope, target, _changed) do
    _told = Live.tell_role_changed(scope.workspace_id, target)
    :ok
  end

  defp member_after(scope, target) do
    case Enum.find(Members.list(scope), &(&1.id == target)) do
      nil -> nil
      member -> member_json(member)
    end
  end

  defp member_json(m) do
    object([
      {"id", m.id},
      {"name", m.name},
      {"role", m.role},
      {"joined_at_ms", ms(m.joined_at)},
      {"invited_by", m.invited_by && object([{"id", m.invited_by.id}, {"name", m.invited_by.name}])}
    ])
  end

  defp event_json(e) do
    object([
      {"kind", e.kind},
      {"user", object([{"id", e.user.id}, {"name", e.user.name}])},
      {"by", object([{"id", e.actor.id}, {"name", e.actor.name}])},
      {"from_role", e.from_role},
      {"to_role", e.to_role},
      {"at_ms", ms(e.at)}
    ])
  end

  defp invite_facts(nil), do: nil

  defp invite_facts(%Invite{} = i) do
    object([
      {"id", i.id},
      {"created_by", i.created_by && object([{"id", i.created_by}, {"name", Aveline.Chat.Store.name(i.created_by)}])},
      {"created_at_ms", ms(i.created_at)},
      {"expires_at_ms", ms(i.expires_at)}
    ])
  end

  defp ms(nil), do: nil
  defp ms(%DateTime{} = at), do: DateTime.to_unix(at, :millisecond)
end
