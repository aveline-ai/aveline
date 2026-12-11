defmodule Aveline.SignIn.SignedIn do
  @moduledoc """
  A sign-in that went through: the account, whether this sign-in made it
  (the page then says which username it was given), where the browser
  goes next, and the new session's token for the cookie (its hash is the
  `sessions` row).
  """
  @enforce_keys [:user, :new?, :next, :session_token]
  defstruct [:user, :new?, :next, :session_token]

  @type t :: %__MODULE__{
          user: Aveline.Accounts.User.t(),
          new?: boolean(),
          next: String.t(),
          session_token: String.t()
        }
end
