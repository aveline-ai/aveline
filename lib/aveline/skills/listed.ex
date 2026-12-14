defmodule Aveline.Skills.Listed do
  @moduledoc """
  A skill as the list shows it: no text. `files` is how many other files
  its folder holds; `synced` the sync that added or last changed it.
  """
  @enforce_keys [:name, :description, :sha256, :bytes, :files, :synced]
  defstruct [:name, :description, :sha256, :bytes, :files, :synced]

  @type t :: %__MODULE__{
          name: String.t(),
          description: String.t() | nil,
          sha256: String.t(),
          bytes: non_neg_integer(),
          files: non_neg_integer(),
          synced: %{id: pos_integer(), commit: String.t(), at: DateTime.t()}
        }
end
