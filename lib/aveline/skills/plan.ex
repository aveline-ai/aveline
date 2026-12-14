defmodule Aveline.Skills.Plan do
  @moduledoc """
  What a sync does to a workspace's skills (`Aveline.Skills.Rules.plan/2`):
  the entries to add and to change (each carrying its text), and the
  names removed and left as they are.
  """
  @enforce_keys [:added, :changed, :removed, :unchanged]
  defstruct [:added, :changed, :removed, :unchanged]

  @type t :: %__MODULE__{
          added: [Aveline.Skills.Entry.t()],
          changed: [Aveline.Skills.Entry.t()],
          removed: [String.t()],
          unchanged: [String.t()]
        }
end
