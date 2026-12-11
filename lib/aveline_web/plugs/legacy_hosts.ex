defmodule AvelineWeb.Plugs.LegacyHosts do
  @moduledoc """
  Forwarding from the host names this instance used to live at (env
  `LEGACY_HOSTS`, `Aveline.Config.legacy_hosts/0`; empty by default, and
  then this plug does nothing).

  On a legacy host:

    * a browser page GET/HEAD (anything outside `/api`, `/papi` and the
      `/live` socket, without an `Authorization` header) gets a 301 to
      the same path and query on this instance's address;
    * everything else is served where it is: API calls, so an old CLI
      config keeps working (CLIs often do not follow redirects on POST
      and drop `Authorization` across hosts), and non-GET pages such as
      the `POST /login` form;
    * no cookie is ever set: every `set-cookie` is stripped from the
      response. It sits first in the endpoint, so its before_send
      callback runs after all the others (Plug.Session's included).

  Every request on a legacy host logs one info line, so the operator can
  see (`fly logs`, or a count of `legacy_host` lines) when the old
  address has gone quiet:

      legacy_host host=app.aveline.ai action=served method=POST path=/api client=Go-http-client

  Only the first path segment is logged, never the rest of the path, the
  query, a header value or the body; `client` is the first token of the
  user agent (e.g. `Mozilla`, `Go-http-client`, `curl`).
  """
  @behaviour Plug

  import Plug.Conn

  require Logger

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    host = String.downcase(conn.host)

    cond do
      host not in Aveline.Config.legacy_hosts() ->
        conn

      page_get?(conn) ->
        log(conn, host, "forwarded")
        forward(conn)

      true ->
        log(conn, host, "served")
        register_before_send(conn, &strip_cookies/1)
    end
  end

  defp log(conn, host, action) do
    path =
      case conn.path_info do
        [] -> "/"
        [first | _] -> "/" <> token(first)
      end

    client =
      case get_req_header(conn, "user-agent") do
        [ua | _] -> ua |> String.split(["/", " "], parts: 2) |> hd() |> token()
        [] -> "none"
      end

    Logger.info(
      "legacy_host host=#{token(host)} action=#{action} method=#{token(conn.method)} path=#{path} client=#{client}"
    )
  end

  # Log-safe: at most 40 characters from a small alphabet, so nothing a
  # client sends can forge or break a log line.
  defp token(value) do
    case value |> String.replace(~r/[^A-Za-z0-9._-]/, "") |> String.slice(0, 40) do
      "" -> "-"
      safe -> safe
    end
  end

  defp page_get?(conn) do
    conn.method in ["GET", "HEAD"] and
      not match?([prefix | _] when prefix in ["api", "papi", "live"], conn.path_info) and
      get_req_header(conn, "authorization") == []
  end

  defp forward(conn) do
    query = if conn.query_string == "", do: "", else: "?" <> conn.query_string

    conn
    |> put_resp_header("location", Aveline.Config.base_url() <> conn.request_path <> query)
    |> send_resp(301, "")
    |> halt()
  end

  defp strip_cookies(conn) do
    %{conn | resp_cookies: %{}} |> delete_resp_header("set-cookie")
  end
end
