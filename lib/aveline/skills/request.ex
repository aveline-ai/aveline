defmodule Aveline.Skills.Request do
  @moduledoc """
  A person's request that the deployer sync the skills: who asked
  (`user_id` and `name`; nil once the account is gone), their role in the
  workspace at that moment, and when. `id` is the pending request's place
  in the deployer's inbox (drawn from the messages' ids); nil on a sync's
  record of the request it answered.
  """
  @enforce_keys [:id, :user_id, :name, :role, :at]
  defstruct [:id, :user_id, :name, :role, :at]

  @type t :: %__MODULE__{
          id: pos_integer() | nil,
          user_id: Ecto.UUID.t() | nil,
          name: String.t() | nil,
          role: Aveline.Workspaces.Rules.role(),
          at: DateTime.t()
        }
end
