defmodule Aveline.Skills.Entry do
  @moduledoc """
  One skill as a sync names it (`Aveline.Skills.Rules.parse_sync/1`): its
  folder's name, SKILL.md's sha256, and either `:held` (the agent says
  the instance already holds exactly this) or `{:sent, body, files}`:
  SKILL.md's text, whose sha256 that is, and the other files' manifest,
  sorted by path.
  """
  @enforce_keys [:name, :sha256, :content]
  defstruct [:name, :sha256, :content]

  @type file :: %{path: String.t(), size: non_neg_integer()}
  @type t :: %__MODULE__{name: String.t(), sha256: String.t(), content: :held | {:sent, String.t(), [file()]}}
end
