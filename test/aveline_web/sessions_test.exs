defmodule AvelineWeb.SessionsTest do
  @moduledoc """
  Sessions (docs/identity.md, "Sessions"): the cookie holds a random
  token, the `sessions` row is the truth. Sign-out revokes the row; a
  revoked or expired session's cookie is nobody; a sign-in starts from a
  cleared session, so a cookie planted before it is worth nothing after.
  """
  use AvelineWeb.ConnCase, async: false

  alias Aveline.Accounts.Session
  alias Aveline.Repo

  setup do
    Aveline.Limiter.reset()
    :ok
  end

  defp cookie(conn), do: Plug.Conn.fetch_cookies(conn).req_cookies[session_cookie()]

  defp user(conn), do: conn |> get("/papi/me") |> json_response(200) |> Map.get("user")

  test "sign-out ends the session: its row is revoked and the old cookie is nobody" do
    browser = signed_in(build_conn(), "her@example.com")
    stolen = cookie(browser)
    assert user(browser)["email"] == "her@example.com"

    out = post(browser, "/papi/auth/logout")
    assert %{"ok" => true, "csrf" => _} = json_response(out, 200)
    assert user(carry_on(out)) == nil
    assert %Session{revoked_at: %DateTime{}} = Repo.one(Session)

    # The cookie as it was before signing out (a copy someone kept) opens nothing.
    replayed = build_conn() |> put_req_cookie(session_cookie(), stolen) |> get("/papi/me")
    assert json_response(replayed, 200)["user"] == nil
  end

  test "a revoked session's cookie is nobody, on every door" do
    browser = signed_in(build_conn(), "her@example.com")
    Repo.update_all(Session, set: [revoked_at: DateTime.utc_now()])

    assert user(browser) == nil
    html = browser |> get("/") |> html_response(200)
    assert meta(html, "me") =~ ~s("signed_in":false)
  end

  test "an expired session is nobody" do
    browser = signed_in(build_conn(), "her@example.com")
    Repo.update_all(Session, set: [expires_at: DateTime.add(DateTime.utc_now(), -1, :second)])
    assert user(browser) == nil
  end

  test "signing out on one browser leaves the account's other browsers signed in" do
    laptop = signed_in(build_conn(), "her@example.com")
    phone = signed_in(build_conn(), "her@example.com")
    post(laptop, "/papi/auth/logout")

    assert user(phone)["email"] == "her@example.com"
  end

  test "a sign-in clears what the session held before it" do
    %{conn: asked, token: token} = build_conn() |> with_csrf() |> start_sign_in("her@example.com")
    browser = carry_on(asked)
    before = cookie(browser)
    answer = post(browser, "/papi/auth/link", %{"token" => token})
    after_cookie = answer.resp_cookies[session_cookie()].value

    assert after_cookie != before
    # The cookie from before the sign-in reads as nobody.
    assert build_conn() |> put_req_cookie(session_cookie(), before) |> user() == nil
  end

  test "logging out having never logged in is fine", %{conn: conn} do
    assert %{"ok" => true} = conn |> with_csrf() |> post("/papi/auth/logout") |> json_response(200)
  end

  test "the session cookie is encrypted, host-only, Lax and HttpOnly" do
    browser = signed_in(build_conn(), "her@example.com")
    out = get(browser, "/papi/me")
    _ = out
    options = AvelineWeb.Endpoint.session_options()
    assert options[:key] == session_cookie()
    assert options[:same_site] == "Lax"
    assert options[:http_only]
    assert options[:encryption_salt]
    refute options[:domain]
    # secure everywhere but dev (the test build is like prod here)
    assert options[:secure]
    # The token is not readable in the cookie: it is encrypted.
    token = Repo.one(Session).token_hash
    refute cookie(browser) =~ Base.url_encode64(token, padding: false)
  end
end
