defmodule AvelineWeb.SourceKey do
  @moduledoc """
  The caller's network address as a limiter key, for the agent API's
  per-address budget (lifted from the Workshop's `Workshop.SourceKey`). An
  HMAC under a secret made fresh on each boot keeps the key opaque: a raw
  address is never stored or logged.

  The address is the one `CLIENT_IP_HEADER` (when set)
  names when the request carries exactly one valid such header, else the
  peer's (`conn.remote_ip`). Unlike `AvelineWeb.ClientSource` (the sign-in
  mail's, which leaves its bucket out without the header), every agent
  request is counted somewhere.
  """

  @secret_key {__MODULE__, :secret}

  @spec boot!() :: :ok
  def boot!, do: :persistent_term.put(@secret_key, :crypto.strong_rand_bytes(32))

  @doc "The opaque key for a request's caller."
  @spec of(Plug.Conn.t()) :: String.t()
  def of(%Plug.Conn{} = conn) do
    header = Application.get_env(:aveline, :client_ip_header)

    from_header =
      with name when is_binary(name) <- header,
           [ip] <- Plug.Conn.get_req_header(conn, name),
           {:ok, address} <- :inet.parse_address(String.to_charlist(ip)) do
        address
      else
        _ -> nil
      end

    source = (from_header || conn.remote_ip) |> :inet.ntoa() |> to_string()
    :crypto.mac(:hmac, :sha256, secret(), source) |> Base.url_encode64(padding: false)
  end

  defp secret do
    :persistent_term.get(@secret_key)
  rescue
    ArgumentError ->
      boot!()
      :persistent_term.get(@secret_key)
  end
end
