defmodule AvelineWeb.Plugs.Reader do
  @moduledoc """
  Who is reading, once per request: the session cookie's token, looked up
  in `sessions` (a live row names its account; anything else is nobody).
  Assigns `:reader`, an `Aveline.Accounts.Reader` or nil. Writes nothing.
  """
  @behaviour Plug
  import Plug.Conn

  alias Aveline.Accounts.Sessions
  alias Aveline.SignIn.Secrets

  @session_key "token"

  @doc "Where the session cookie keeps the session's token."
  @spec session_key() :: String.t()
  def session_key, do: @session_key

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    reader =
      case get_session(conn, @session_key) do
        token when is_binary(token) -> Sessions.reader(Secrets.hash(token), DateTime.utc_now())
        _ -> nil
      end

    assign(conn, :reader, reader)
  end
end
