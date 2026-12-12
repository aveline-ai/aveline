defmodule Aveline.Workspaces.MemberRules do
  @moduledoc """
  Pure: data in, data out. Who may change who holds a role in a workspace
  (the v2 brief, decision 2; docs/api.md, "Members"), the one place it is
  decided:

    * **an owner** makes and revokes the invite link, removes anyone, and
      sets anyone's role (promote a member to owner, demote an owner to
      member); a member does none of it;
    * **anyone** may leave;
    * **never the last owner**: no removal, departure or demotion leaves a
      workspace with no owner. The store asks this inside one transaction
      holding the workspace's row lock, with the owners counted there, so
      two owners demoting each other at once cannot leave none;
    * **an invite link** is valid until revoked or 14 days old; it makes a
      member, never an owner; someone already in keeps their role.

  Every clause is exhaustive over the closed sets below (`roles/0`,
  `actions/0`): a missing case crashes in a test.
  """

  @type role :: :owner | :member
  @type action :: :invite | :remove | :leave | {:set_role, role()} | :read_events

  @type effect ::
          :invite
          | :read_events
          | :leave
          | :remove
          | :promote
          | :demote
          | :unchanged

  @type refusal :: :owners_only | :no_such_member | :last_owner

  @invite_ttl_s 14 * 86_400

  @doc "The roles a membership holds."
  @spec roles() :: [role()]
  def roles, do: [:owner, :member]

  @doc "Every action there is."
  @spec actions() :: [action()]
  def actions, do: [:invite, :remove, :leave, {:set_role, :owner}, {:set_role, :member}, :read_events]

  @doc "How long an invite link lives: 14 days."
  @spec invite_ttl_s() :: pos_integer()
  def invite_ttl_s, do: @invite_ttl_s

  @doc """
  What `actor` (their role, read in the transaction) may do to `target`
  (their role there, or nil for nobody; ignored for actions with no
  target), with `owners` the workspace's owners counted in the same
  transaction.
  """
  @spec decide(role(), action(), role() | nil, non_neg_integer()) :: {:ok, effect()} | {:error, refusal()}
  def decide(:owner, :leave, _target, owners), do: unless_last(owners, :leave)
  def decide(:member, :leave, _target, _owners), do: {:ok, :leave}
  def decide(:member, :invite, _target, _owners), do: {:error, :owners_only}
  def decide(:member, :remove, _target, _owners), do: {:error, :owners_only}
  def decide(:member, {:set_role, _role}, _target, _owners), do: {:error, :owners_only}
  def decide(:member, :read_events, _target, _owners), do: {:error, :owners_only}
  def decide(:owner, :invite, _target, _owners), do: {:ok, :invite}
  def decide(:owner, :read_events, _target, _owners), do: {:ok, :read_events}
  def decide(:owner, :remove, nil, _owners), do: {:error, :no_such_member}
  def decide(:owner, :remove, :member, _owners), do: {:ok, :remove}
  def decide(:owner, :remove, :owner, owners), do: unless_last(owners, :remove)
  def decide(:owner, {:set_role, _role}, nil, _owners), do: {:error, :no_such_member}
  def decide(:owner, {:set_role, :owner}, :owner, _owners), do: {:ok, :unchanged}
  def decide(:owner, {:set_role, :member}, :member, _owners), do: {:ok, :unchanged}
  def decide(:owner, {:set_role, :owner}, :member, _owners), do: {:ok, :promote}
  def decide(:owner, {:set_role, :member}, :owner, owners), do: unless_last(owners, :demote)

  # The target is an owner (or the actor, leaving as one): another owner
  # must remain.
  defp unless_last(owners, effect) when owners > 1, do: {:ok, effect}
  defp unless_last(_owners, _effect), do: {:error, :last_owner}

  @typedoc "What an operator's grant or revoke does (`operator_decide/3`)."
  @type operator_effect :: :add | :promote | :demote | :remove | :unchanged

  @doc """
  An operator (`Aveline.Release.grant/4`, `revoke/3`) sets a person's role
  (`to`: a role, or nil to take it away), the last-owner rule held: never
  a workspace with no owner. An operator is no member: no actor role.
  """
  @spec operator_decide(role() | nil, role() | nil, non_neg_integer()) ::
          {:ok, operator_effect()} | {:error, :last_owner | :no_such_member}
  def operator_decide(nil, nil, _owners), do: {:error, :no_such_member}
  def operator_decide(nil, to, _owners) when to in [:owner, :member], do: {:ok, :add}
  def operator_decide(same, same, _owners), do: {:ok, :unchanged}
  def operator_decide(:member, :owner, _owners), do: {:ok, :promote}
  def operator_decide(:owner, :member, owners), do: unless_last(owners, :demote)
  def operator_decide(:member, nil, _owners), do: {:ok, :remove}
  def operator_decide(:owner, nil, owners), do: unless_last(owners, :remove)

  @doc "What an effect writes: the role the target holds after it (nil: none)."
  @spec role_after(effect(), role() | nil) :: role() | nil
  def role_after(:leave, _before), do: nil
  def role_after(:remove, _before), do: nil
  def role_after(:promote, _before), do: :owner
  def role_after(:demote, _before), do: :member
  def role_after(:unchanged, before), do: before

  @doc "The event an effect records (`membership_events.kind`), if any."
  @spec event(effect()) :: String.t() | nil
  def event(:leave), do: "left"
  def event(:remove), do: "removed"
  def event(:promote), do: "promoted"
  def event(:demote), do: "demoted"
  def event(:unchanged), do: nil
  def event(:invite), do: nil
  def event(:read_events), do: nil

  @typedoc "What a membership event records (`membership_events.kind`)."
  @type event_kind :: :joined | :left | :removed | :promoted | :demoted

  @doc "Every event kind there is."
  @spec event_kinds() :: [event_kind()]
  def event_kinds, do: [:joined, :left, :removed, :promoted, :demoted]

  @doc "A stored event kind, read back: only the five the table allows."
  @spec event_kind!(String.t()) :: event_kind()
  def event_kind!("joined"), do: :joined
  def event_kind!("left"), do: :left
  def event_kind!("removed"), do: :removed
  def event_kind!("promoted"), do: :promoted
  def event_kind!("demoted"), do: :demoted

  @doc "A stored role, read back: only the two the table allows (nil for none)."
  @spec role!(String.t() | nil) :: role() | nil
  def role!(nil), do: nil
  def role!("owner"), do: :owner
  def role!("member"), do: :member

  defmodule RoleChange do
    @moduledoc "A `POST .../members/:user_id/role` request, parsed: whose role, and to what."
    @enforce_keys [:target, :role]
    defstruct @enforce_keys

    @type t :: %__MODULE__{target: Ecto.UUID.t(), role: Aveline.Workspaces.MemberRules.role()}
  end

  @doc """
  A member named in a path (`:user_id`): a UUID, or nobody here (the
  unknown answer's reason).
  """
  @spec parse_target(term()) :: {:ok, Ecto.UUID.t()} | {:error, :not_found}
  def parse_target(raw) when is_binary(raw) do
    case Ecto.UUID.cast(raw) do
      {:ok, id} -> {:ok, id}
      :error -> {:error, :not_found}
    end
  end

  def parse_target(_raw), do: {:error, :not_found}

  @doc "Parse a role change: the target first, then the role (`{role: owner|member}`)."
  @spec parse_role_change(term(), term()) :: {:ok, RoleChange.t()} | {:error, :not_found | {:invalid, :role}}
  def parse_role_change(raw_user_id, body) do
    with {:ok, target} <- parse_target(raw_user_id),
         {:ok, role} <- body_role(body) do
      {:ok, %RoleChange{target: target, role: role}}
    end
  end

  defp body_role(%{"role" => raw}) do
    case parse_role(raw) do
      {:ok, role} -> {:ok, role}
      {:error, :bad_role} -> {:error, {:invalid, :role}}
    end
  end

  defp body_role(_body), do: {:error, {:invalid, :role}}

  @doc "A role asked for in a request, parsed: only `owner` and `member`."
  @spec parse_role(term()) :: {:ok, role()} | {:error, :bad_role}
  def parse_role("owner"), do: {:ok, :owner}
  def parse_role("member"), do: {:ok, :member}
  def parse_role(_other), do: {:error, :bad_role}

  @doc "Whether an invite is still worth anything at `now`."
  @spec invite_state(%{revoked_at: DateTime.t() | nil, expires_at: DateTime.t()}, DateTime.t()) ::
          :valid | :revoked | :expired
  def invite_state(%{revoked_at: %DateTime{}}, _now), do: :revoked

  def invite_state(%{revoked_at: nil, expires_at: expires_at}, now),
    do: if(DateTime.compare(expires_at, now) == :gt, do: :valid, else: :expired)

  @doc """
  Joining by a link: a valid invite makes a stranger a member and leaves
  someone already in as they are; anything else is the unknown answer.
  """
  @spec decide_join(:valid | :revoked | :expired, role() | nil) :: {:ok, :join | :already_in} | {:error, :unknown}
  def decide_join(:valid, nil), do: {:ok, :join}
  def decide_join(:valid, role) when role in [:owner, :member], do: {:ok, :already_in}
  def decide_join(:revoked, _role), do: {:error, :unknown}
  def decide_join(:expired, _role), do: {:error, :unknown}
end
