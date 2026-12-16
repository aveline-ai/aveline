defmodule AvelineWeb.UserSocket do
  @moduledoc """
  The one socket (`/socket`, docs/api.md "Live"): a signed-in browser's,
  named by its session cookie (read from the connect info, never from
  the socket's params). It keeps only the session token's hash; every
  channel asks the `sessions` row again (`AvelineWeb.Plugs.Reader.reader_now/2`)
  at join, every minute and before every push, so a sign-out ends it.
  A sign-out also drops the account's sockets at once (`id/1`,
  `disconnect/1`): their pages reconnect if their own sessions still live.
  """
  use Phoenix.Socket

  alias AvelineWeb.Plugs.Reader

  channel "w:*", AvelineWeb.WorkspaceChannel
  channel "me", AvelineWeb.MeChannel

  @impl true
  def connect(_params, socket, connect_info) do
    session = connect_info[:session] || %{}

    hash =
      case session[Reader.session_key()] do
        token when is_binary(token) -> Aveline.SignIn.Secrets.hash(token)
        _ -> nil
      end

    case Reader.reader_now(hash, DateTime.utc_now()) do
      nil -> :error
      reader -> {:ok, socket |> assign(:session_hash, hash) |> assign(:user_id, reader.user_id)}
    end
  end

  @impl true
  def id(socket), do: socket_id(socket.assigns.user_id)

  @doc "The topic every socket of an account answers to."
  @spec socket_id(Ecto.UUID.t()) :: String.t()
  def socket_id(user_id), do: "user_socket:" <> user_id

  @doc "Drop every socket of the account (a sign-out)."
  @spec disconnect(Ecto.UUID.t()) :: :ok
  def disconnect(user_id), do: AvelineWeb.Endpoint.broadcast(socket_id(user_id), "disconnect", %{})

  @doc "Who the socket's browser is now: its account id while its session lives, else nil."
  @spec reader_now(Phoenix.Socket.t()) :: Ecto.UUID.t() | nil
  def reader_now(socket) do
    case Reader.reader_now(socket.assigns[:session_hash], DateTime.utc_now()) do
      %{user_id: id} -> if id == socket.assigns[:user_id], do: id
      nil -> nil
    end
  end
end
