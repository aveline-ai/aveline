defmodule Aveline.SignIn.Context do
  @moduledoc """
  Everything a sign-in door reads that is not in the request body, passed
  in rather than reached for: the time, the asking browser's key (from its
  session; nil when it has none), its source key (an HMAC of the trusted
  client-IP header, or nil), the instance's sign-up mode and mail budget,
  its public address and its mail settings. `AvelineWeb.Doors` builds it
  for a request; the operator's tasks build their own.
  """
  @enforce_keys [:now, :browser, :tag, :remembered, :remember_secret, :source, :signup_mode, :budget, :base_url, :mail]
  defstruct [:now, :browser, :tag, :remembered, :remember_secret, :source, :signup_mode, :budget, :base_url, :mail]

  @type t :: %__MODULE__{
          now: DateTime.t(),
          browser: String.t() | nil,
          tag: String.t() | nil,
          remembered: [String.t()],
          remember_secret: binary(),
          source: String.t() | nil,
          signup_mode: Aveline.SignIn.SignupMode.t(),
          budget: keyword(),
          base_url: String.t(),
          mail: %{from: String.t(), stream: String.t() | nil}
        }
end
