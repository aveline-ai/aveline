defmodule Aveline.Skills.Command do
  @moduledoc """
  A sync as parsed (`Aveline.Skills.Rules.parse_sync/1`): the commit the
  agent's checkout is at (a full sha) and every skill that checkout
  holds, each name once.
  """
  @enforce_keys [:commit, :entries]
  defstruct [:commit, :entries]

  @type t :: %__MODULE__{commit: String.t(), entries: [Aveline.Skills.Entry.t()]}
end
