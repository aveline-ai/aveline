defmodule AvelineWeb.ClientSource do
  @moduledoc """
  The visitor's network address as a limiter key, for the sign-in mail's
  per-source bucket (docs/identity.md, "Rate limits"). Read only from a
  header the operator's proxy sets and the visitor cannot (`CLIENT_IP_HEADER`,
  none by default; `fly-client-ip` on Fly); without one the key is nil and
  the bucket is left out, rather than trusting a header anyone can send or
  counting every visitor behind the proxy as one.
  The key is an HMAC under a secret made at boot, so no raw address is
  stored or logged.
  """
  import Plug.Conn, only: [get_req_header: 2]

  @secret {__MODULE__, :secret}

  @spec boot!() :: :ok
  def boot!, do: :persistent_term.put(@secret, :crypto.strong_rand_bytes(32))

  @spec key(Plug.Conn.t()) :: String.t() | nil
  def key(conn) do
    with header when is_binary(header) <- Application.get_env(:aveline, :client_ip_header),
         [ip] <- get_req_header(conn, header),
         {:ok, address} <- :inet.parse_address(String.to_charlist(ip)) do
      :crypto.mac(:hmac, :sha256, :persistent_term.get(@secret), address |> :inet.ntoa() |> to_string())
      |> Base.url_encode64(padding: false)
    else
      _ -> nil
    end
  end
end
