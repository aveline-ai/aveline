defmodule Aveline.Accounts.Reader do
  @moduledoc """
  Who is reading: a signed-in account, as its live session names it
  (`AvelineWeb.Plugs.Reader` loads it once per request). Signed out is
  `nil`, never a struct with holes.
  """
  @enforce_keys [:user_id, :email, :username, :session_id]
  defstruct [:user_id, :email, :username, :session_id]

  @type t :: %__MODULE__{
          user_id: Ecto.UUID.t(),
          email: String.t(),
          username: String.t(),
          session_id: Ecto.UUID.t()
        }
end
