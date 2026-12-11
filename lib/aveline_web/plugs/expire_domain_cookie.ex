defmodule AvelineWeb.Plugs.ExpireDomainCookie do
  @moduledoc """
  Transition: expire the session cookie that older builds pinned to
  `Domain=.aveline.ai`.

  The session cookie is now host-only. A browser keeps the two as
  separate cookies (same name, different domain), so the old one would
  linger, be sent to every *.aveline.ai instance alongside the new one,
  and be sent first (older cookies come first). `Plug.Conn.Cookies`
  keeps the first value of a repeated name, so the old cookie would win:
  a stale session, a logout that does not stick, or (on an instance
  with another secret) a login loop. So whenever a request carries a
  session cookie, the response also expires the domain one. The
  host-only cookie is untouched: a deletion only matches a cookie with
  the same name, domain and path. On a host outside .aveline.ai the
  browser ignores the header.

  Delete this plug and its line in the endpoint after 2028-01-01: the old
  cookies were written with a one-year max_age, the last of them before
  this shipped in December 2026.
  """
  @behaviour Plug

  import Plug.Conn

  @old_domain ".aveline.ai"

  @impl true
  def init(session_opts) do
    key = Keyword.fetch!(session_opts, :key)
    secure = if Keyword.get(session_opts, :secure, false), do: "; secure", else: ""

    %{
      key: key,
      header:
        key <>
          "=; path=/; domain=" <>
          @old_domain <> "; expires=Thu, 01 Jan 1970 00:00:00 GMT; max-age=0" <> secure
    }
  end

  @impl true
  def call(conn, %{key: key, header: header}) do
    conn = fetch_cookies(conn)

    if Map.has_key?(conn.req_cookies, key) do
      register_before_send(conn, &prepend_resp_headers(&1, [{"set-cookie", header}]))
    else
      conn
    end
  end
end
