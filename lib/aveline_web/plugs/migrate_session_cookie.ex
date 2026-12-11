defmodule AvelineWeb.Plugs.MigrateSessionCookie do
  @moduledoc """
  Transition: move a session from the cookie older builds pinned to
  `Domain=.aveline.ai` onto the host-only cookie, without signing anyone
  out.

  The session cookie is now host-only. A browser keeps the old domain
  cookie as a separate cookie (same name, different domain), sends it to
  every *.aveline.ai host, and sends it first (older cookies come first).
  `Plug.Conn.Cookies` keeps the first value of a repeated name, so a
  lingering old cookie would win: a stale session, or a logout that does
  not stick.

  So whenever a request carries a session cookie, the response:

    * rewrites the session it read as the host-only cookie (unless the
      request itself already set what happens to the session: a login's
      renew or a logout's drop wins), so a person whose browser only
      had the old cookie stays signed in, here and only here;
    * expires the old domain cookie. The host-only cookie is untouched: a
      deletion only matches the same name, domain and path. On a host
      outside .aveline.ai the browser ignores the header.

  An old cookie signed with another instance's secret does not verify,
  so it carries nothing over; it is expired all the same. On a legacy
  host (`AvelineWeb.Plugs.LegacyHosts`) every set-cookie is stripped.

  Delete this plug and its line in the endpoint after 2028-01-01: the old
  cookies were written with a one-year max_age, the last of them before
  this shipped in December 2026. Until then it also refreshes the host-only
  cookie's max_age on each request that reads the session.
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
      expire_old:
        key <>
          "=; path=/; domain=" <>
          @old_domain <> "; expires=Thu, 01 Jan 1970 00:00:00 GMT; max-age=0" <> secure
    }
  end

  @impl true
  def call(conn, %{key: key, expire_old: expire_old}) do
    conn = fetch_cookies(conn)

    if Map.has_key?(conn.req_cookies, key) do
      conn
      # Plug.Session writes the session it read when this is :write; a
      # later configure_session (login renew, logout drop) overrides it.
      |> put_private(:plug_session_info, conn.private[:plug_session_info] || :write)
      |> register_before_send(&prepend_resp_headers(&1, [{"set-cookie", expire_old}]))
    else
      conn
    end
  end
end
