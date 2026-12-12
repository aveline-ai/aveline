defmodule Aveline.Agents.Request do
  @moduledoc """
  A member's request for a builder agent as the doors and rules see it (a
  row of `agent_requests`, `Aveline.Agents.Builders`): whose, its state (a
  closed set, `Aveline.Agents.BuilderRules.request_state/0`), who decided
  it and when.
  """

  @enforce_keys [:id, :user_id, :state, :decided_by, :at_ms, :decided_ms]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: pos_integer(),
          user_id: Ecto.UUID.t(),
          state: Aveline.Agents.BuilderRules.request_state(),
          decided_by: Ecto.UUID.t() | nil,
          at_ms: integer(),
          decided_ms: integer() | nil
        }
end
