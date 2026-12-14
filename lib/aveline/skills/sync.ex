defmodule Aveline.Skills.Sync do
  @moduledoc """
  One sync as recorded: the commit it was run at, when it landed, how
  many skills it added, changed, removed and left unchanged, the agent
  key that sent it (`agent`: its row's id, its kind, who minted it), and
  the request it answered, if one was pending.
  """
  @enforce_keys [:id, :commit, :at, :added, :changed, :removed, :unchanged, :agent, :requested]
  defstruct [:id, :commit, :at, :added, :changed, :removed, :unchanged, :agent, :requested]

  @type agent :: %{
          id: pos_integer(),
          kind: String.t(),
          minted_by_id: Ecto.UUID.t() | nil,
          minted_by_name: String.t() | nil
        }

  @type t :: %__MODULE__{
          id: pos_integer(),
          commit: String.t(),
          at: DateTime.t(),
          added: non_neg_integer(),
          changed: non_neg_integer(),
          removed: non_neg_integer(),
          unchanged: non_neg_integer(),
          agent: agent(),
          requested: Aveline.Skills.Request.t() | nil
        }
end
