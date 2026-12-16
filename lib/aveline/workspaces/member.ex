defmodule Aveline.Workspaces.Member do
  @moduledoc """
  One person with a role in a workspace, as the Team page lists them
  (`Aveline.Workspaces.Members.list/1`): their photo's version or nil, their role (a closed set,
  `Aveline.Workspaces.MemberRules.role/0`), when they joined and who
  invited them.
  """

  @enforce_keys [:id, :name, :photo, :role, :joined_at, :invited_by]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          name: String.t() | nil,
          photo: pos_integer() | nil,
          role: Aveline.Workspaces.MemberRules.role(),
          joined_at: DateTime.t(),
          invited_by: %{id: Ecto.UUID.t(), name: String.t() | nil} | nil
        }
end
