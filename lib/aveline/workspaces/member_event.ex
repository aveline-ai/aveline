defmodule Aveline.Workspaces.MemberEvent do
  @moduledoc """
  A membership change as owners read it (`membership_events`,
  `Aveline.Workspaces.Members.events/1`): what happened (a closed set,
  `Aveline.Workspaces.MemberRules.event_kind/0`), to whom, by whom (nil:
  the operator), the role before and after, and when.
  """

  @enforce_keys [:kind, :user, :actor, :from_role, :to_role, :at]
  defstruct @enforce_keys

  @type person :: %{id: Ecto.UUID.t() | nil, name: String.t() | nil}
  @type t :: %__MODULE__{
          kind: Aveline.Workspaces.MemberRules.event_kind(),
          user: person(),
          actor: person(),
          from_role: Aveline.Workspaces.MemberRules.role() | nil,
          to_role: Aveline.Workspaces.MemberRules.role() | nil,
          at: DateTime.t()
        }
end
