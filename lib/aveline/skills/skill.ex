defmodule Aveline.Skills.Skill do
  @moduledoc """
  A skill as the instance holds it: the folder's name, SKILL.md's text
  (`body`) and its sha256, what its frontmatter says (`title` is the
  frontmatter's `name`), the other files' manifest sorted by path, and
  the sync that added or last changed it.
  """
  @enforce_keys [:name, :body, :sha256, :title, :description, :files, :sync]
  defstruct [:name, :body, :sha256, :title, :description, :files, :sync]

  @type t :: %__MODULE__{
          name: String.t(),
          body: String.t(),
          sha256: String.t(),
          title: String.t() | nil,
          description: String.t() | nil,
          files: [Aveline.Skills.Entry.file()],
          sync: Aveline.Skills.Sync.t()
        }
end
