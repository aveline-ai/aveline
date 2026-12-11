defmodule Aveline.Workspaces.Place do
  @moduledoc """
  A workspace as a reader holds it: what it is called, where it lives,
  and the reader's role there. What `/papi/me`, the shell's `me` and the
  workspace door hand around; never an Ecto struct.
  """
  @enforce_keys [:id, :slug, :name, :role]
  defstruct [:id, :slug, :name, :role]

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          slug: String.t(),
          name: String.t(),
          role: Aveline.Workspaces.Rules.role()
        }
end
