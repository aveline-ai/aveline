defmodule Aveline.Workspaces.Invite do
  @moduledoc "An invite link as the store reads it: never its token (only the hash is kept)."
  @enforce_keys [:id, :created_by, :created_at, :expires_at, :revoked_at]
  defstruct [:id, :created_by, :created_at, :expires_at, :revoked_at]

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          created_by: Ecto.UUID.t() | nil,
          created_at: DateTime.t(),
          expires_at: DateTime.t(),
          revoked_at: DateTime.t() | nil
        }
end
