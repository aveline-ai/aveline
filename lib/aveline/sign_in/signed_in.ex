defmodule Aveline.SignIn.SignedIn do
  @moduledoc """
  A sign-in that went through: the account, whether this sign-in made it
  (the page then says which username it was given), where the browser
  goes next, and the new session's token for the cookie (its hash is the
  `sessions` row), and the invite it carries on to the join page (its id:
  the session keeps it; never the invite's token), or nil.
  """
  @enforce_keys [:user, :new?, :next, :session_token]
  defstruct [:user, :new?, :next, :session_token, invite_id: nil]

  @type t :: %__MODULE__{
          user: Aveline.Accounts.User.t(),
          new?: boolean(),
          next: String.t(),
          session_token: String.t(),
          invite_id: Ecto.UUID.t() | nil
        }
end
