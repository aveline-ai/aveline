defmodule Aveline.Workspaces.NewWorkspace do
  @moduledoc "A workspace to be made, as parsed from a request: a clean name and a valid slug."
  @enforce_keys [:name, :slug]
  defstruct [:name, :slug]

  @type t :: %__MODULE__{name: String.t(), slug: String.t()}
end
