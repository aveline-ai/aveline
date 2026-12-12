defmodule Aveline.SignIn.Pending do
  @moduledoc """
  A sign-in in flight as the rules see it: the address it is for, where
  the browser was when it asked, and whether it may make the account
  whatever SIGNUP says (the operator's `--create`), and the invite the
  asking browser held, if any (`SIGNUP=invite`). Read off a live
  `login_tokens` row by `Aveline.SignIn.LoginTokens`; never holds a secret.
  """
  @enforce_keys [:email, :next, :may_create, :invite_id]
  defstruct [:email, :next, :may_create, :invite_id, browser_hash: nil]

  @type t :: %__MODULE__{
          email: String.t(),
          next: String.t() | nil,
          may_create: boolean(),
          invite_id: Ecto.UUID.t() | nil,
          browser_hash: binary() | nil
        }
end
