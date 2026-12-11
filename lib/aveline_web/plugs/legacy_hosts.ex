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
  """
  @behaviour Plug

  import Plug.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    cond do
      String.downcase(conn.host) not in Aveline.Config.legacy_hosts() -> conn
      page_get?(conn) -> forward(conn)
      true -> register_before_send(conn, &strip_cookies/1)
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
