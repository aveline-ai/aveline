defmodule Aveline.Workspaces.LogoChange do
  @moduledoc """
  A change of a workspace's logo as its log records it
  (`workspace_logos`): set or removed, the file it set (nil once that
  file is gone, or for a removal), who did it (nil: their account is
  gone), their role at that moment, and when.
  """

  @enforce_keys [:kind, :file_id, :actor, :role, :at]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          kind: :set | :removed,
          file_id: pos_integer() | nil,
          actor: %{id: Ecto.UUID.t(), name: String.t() | nil} | nil,
          role: :owner,
          at: DateTime.t()
        }
end
