defmodule Aveline.Workspaces.Place do
  @moduledoc """
  A workspace as a reader holds it: what it is called, where it lives,
  and the reader's role there; its logo's version if it has one (the id
  the logo is served under: `Aveline.Workspaces.LogoDoors`), and whether
  it is the reader's default workspace (the one `/` opens for them). What
  `/papi/me`, the shell's `me` and the workspace door hand around; never
  an Ecto struct.
  """
  @enforce_keys [:id, :slug, :name, :role, :logo, :default?]
  defstruct [:id, :slug, :name, :role, :logo, :default?]

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          slug: String.t(),
          name: String.t(),
          role: Aveline.Workspaces.Rules.role(),
          logo: pos_integer() | nil,
          default?: boolean()
        }
end
