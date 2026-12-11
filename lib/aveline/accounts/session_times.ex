defmodule Aveline.Accounts.SessionTimes do
  @moduledoc "A session's row as the rules read it: when it ends, whether it was revoked, when it was last used."
  @enforce_keys [:id, :expires_at, :revoked_at, :last_seen_at]
  defstruct [:id, :expires_at, :revoked_at, :last_seen_at]

  @type t :: %__MODULE__{
          id: Ecto.UUID.t(),
          expires_at: DateTime.t(),
          revoked_at: DateTime.t() | nil,
          last_seen_at: DateTime.t()
        }
end
