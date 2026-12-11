defmodule Aveline.Agents.Agent do
  @moduledoc """
  An agent the agent door let in: its row (`id`), its workspace, its kind
  (`"deployer"` or `"builder"`), the person a builder works for
  (`user_id`), who minted its key (`minted_by`, nil for an operator's),
  and the name it signs with ("Agent" for the deployer, "<username>'s
  agent" for a builder). Never its key.
  """
  @enforce_keys [:id, :workspace_id, :kind, :user_id, :minted_by, :name]
  defstruct [:id, :workspace_id, :kind, :user_id, :minted_by, :name]

  @type kind :: String.t()
  @type t :: %__MODULE__{
          id: pos_integer(),
          workspace_id: Ecto.UUID.t(),
          kind: kind(),
          user_id: Ecto.UUID.t() | nil,
          minted_by: Ecto.UUID.t() | nil,
          name: String.t()
        }
end
