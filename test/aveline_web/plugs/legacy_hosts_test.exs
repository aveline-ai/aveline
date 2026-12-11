defmodule AvelineWeb.Plugs.LegacyHostsTest do
  @moduledoc """
  The instance's address comes from the endpoint's runtime `url`
  (PHX_HOST in prod); LEGACY_HOSTS forwards pages from old host names,
  serves API calls in place and never sets a cookie there; the session
  cookie is host-only and the old `Domain=.aveline.ai` one is expired.

  async: false because LEGACY_HOSTS is application env.
  """
  use AvelineWeb.ConnCase, async: false

  import Aveline.Fixtures
  import ExUnit.CaptureLog

  require Logger

  @legacy "app.aveline.ai"

  setup do
    previous = Application.get_env(:aveline, :legacy_hosts)
    on_exit(fn -> Application.put_env(:aveline, :legacy_hosts, previous) end)
    Application.put_env(:aveline, :legacy_hosts, [@legacy])
    :ok
  end

  # The plug's own line (Phoenix's request log line is not the plug's).
  defp legacy_line(log), do: log |> String.split("\n") |> Enum.find("", &(&1 =~ "legacy_host host="))

  defp on_host(conn, host), do: %{conn | host: host}

  defp set_cookies(conn), do: Plug.Conn.get_resp_header(conn, "set-cookie")

  defp session_cookie_value(conn) do
    "_aveline_key=" <> rest = Enum.find(set_cookies(conn), &String.starts_with?(&1, "_aveline_key=SFM"))
    rest |> String.split(";") |> hd()
  end

  # ===== pages =====

  test "a page GET on a legacy host is a 301 to the same path and query on the app's address", %{conn: conn} do
    resp = conn |> on_host(@legacy) |> get("/w/team/docs?tag=status%3Atodo&q=a+b")
    assert resp.status == 301
    assert get_resp_header(resp, "location") == [Aveline.Config.base_url() <> "/w/team/docs?tag=status%3Atodo&q=a+b"]
    assert set_cookies(resp) == []

    resp = build_conn() |> on_host("APP.aveline.ai") |> get("/login")
    assert get_resp_header(resp, "location") == [Aveline.Config.base_url() <> "/login"]
  end

  test "a token login link on a legacy host is forwarded, not consumed there", %{conn: conn} do
    resp = conn |> on_host(@legacy) |> get("/login/avl_whatever")
    assert resp.status == 301
    assert get_resp_header(resp, "location") == [Aveline.Config.base_url() <> "/login/avl_whatever"]
  end

  test "a POST page on a legacy host is served, not redirected, and sets no cookie", %{conn: conn} do
    # The HTML login form posts to /login. It is answered in place (302
    # to "/"), but the session cookie is stripped, so the login does not
    # stick: the follow-up GET / is forwarded to the app's address, where
    # the person signs in again.
    user = user_fixture()
    {_t, plaintext} = token_fixture(user)

    resp = conn |> on_host(@legacy) |> post("/login", %{"token" => plaintext})
    assert resp.status == 302
    assert redirected_to(resp) == "/"
    assert set_cookies(resp) == []
  end

  # Phoenix.ConnTest skips CSRF checks, and no test here uses
  # init_test_session, so Plug.Session really writes (or would write) its
  # cookie: "no set-cookie" is a real assertion.

  # ===== API =====

  test "API GET and POST with a Bearer token are served on a legacy host, with no cookie", %{conn: conn} do
    user = user_fixture()
    {_t, plaintext} = token_fixture(user)

    resp =
      conn |> on_host(@legacy) |> put_req_header("authorization", "Bearer " <> plaintext) |> get("/api/me")

    assert json_response(resp, 200)["user"]["username"] == user.username
    assert set_cookies(resp) == []

    resp =
      build_conn()
      |> on_host(@legacy)
      |> put_req_header("authorization", "Bearer " <> plaintext)
      |> post("/api/keys", %{"name" => "from an old cli config"})

    assert String.starts_with?(json_response(resp, 200)["key"], "avl_")
    assert set_cookies(resp) == []
  end

  test "/papi on a legacy host is served, and its session login sets no cookie there", %{conn: conn} do
    user = user_fixture()
    {_t, plaintext} = token_fixture(user)

    assert conn |> on_host(@legacy) |> get("/papi/templates") |> json_response(200)

    resp = build_conn() |> on_host(@legacy) |> post("/papi/session", %{"token" => plaintext})
    assert json_response(resp, 200)["user"]["username"] == user.username
    assert set_cookies(resp) == []
  end

  test "any GET carrying an Authorization header is served, not redirected", %{conn: conn} do
    resp = conn |> on_host(@legacy) |> put_req_header("authorization", "Bearer avl_x") |> get("/login")
    assert resp.status == 200
  end

  # ===== the setting empty, and the app's own address =====

  test "with LEGACY_HOSTS empty, nothing changes", %{conn: conn} do
    Application.put_env(:aveline, :legacy_hosts, [])
    resp = conn |> on_host(@legacy) |> get("/login")
    assert resp.status == 200
    assert html_response(resp, 200) =~ "spa-bootstrap"
  end

  test "the app's own host is never forwarded", %{conn: conn} do
    host = URI.parse(Aveline.Config.base_url()).host
    assert conn |> on_host(host) |> get("/login") |> html_response(200) =~ "spa-bootstrap"
  end

  test "LEGACY_HOSTS parsing" do
    assert Aveline.Config.parse_hosts(nil) == []
    assert Aveline.Config.parse_hosts("") == []
    assert Aveline.Config.parse_hosts(" App.Aveline.ai, ,old.example.com ") == ["app.aveline.ai", "old.example.com"]
  end

  # ===== websocket origin and CORS =====

  test "check_origin accepts only the app's own address, never a legacy host" do
    origins = Aveline.Config.check_origins("charlie.aveline.ai", nil)
    assert origins == ["https://charlie.aveline.ai"]

    check = fn origin, handler ->
      build_conn()
      |> put_req_header("origin", origin)
      |> Phoenix.Socket.Transport.check_origin(handler, AvelineWeb.Endpoint, check_origin: origins)
    end

    refute check.("https://charlie.aveline.ai", :legacy_hosts_test_own).halted

    capture_log(fn ->
      assert check.("https://app.aveline.ai", :legacy_hosts_test_legacy).halted
      assert check.("https://bob.aveline.ai", :legacy_hosts_test_sibling).halted
    end)

    # CHECK_ORIGIN still overrides it for an http self-host.
    assert Aveline.Config.check_origins("localhost", "http://localhost:7151") == ["http://localhost:7151"]
  end

  test "CORS allows only the app's own origin", %{conn: conn} do
    own = conn |> put_req_header("origin", Aveline.Config.base_url()) |> get("/api/heartbeat")
    assert get_resp_header(own, "access-control-allow-origin") == [Aveline.Config.base_url()]

    other = build_conn() |> put_req_header("origin", "https://app.aveline.ai") |> get("/api/heartbeat")
    assert get_resp_header(other, "access-control-allow-origin") == []
  end

  # ===== the session cookie =====

  describe "session cookie" do
    test "is host-only: no domain attribute", %{conn: conn} do
      user = user_fixture()
      {_t, plaintext} = token_fixture(user)
      resp = conn |> post("/papi/session", %{"token" => plaintext})
      [session] = resp |> set_cookies() |> Enum.filter(&String.starts_with?(&1, "_aveline_key=" <> "SFM"))
      refute session =~ ~r/domain=/i
    end

    test "a session read from the old cookie is carried onto the host-only cookie: still signed in", %{conn: conn} do
      user = user_fixture()
      {_t, plaintext} = token_fixture(user)
      old = conn |> post("/login", %{"token" => plaintext}) |> session_cookie_value()

      # The browser sends only the old (domain) cookie, as right after the switch.
      resp = build_conn() |> put_req_header("cookie", "_aveline_key=" <> old) |> get("/papi/me")
      assert json_response(resp, 200)["user"]["username"] == user.username
      assert Enum.any?(set_cookies(resp), &(&1 =~ "domain=.aveline.ai" and &1 =~ "max-age=0"))
      carried = session_cookie_value(resp)
      refute Enum.find(set_cookies(resp), &String.starts_with?(&1, "_aveline_key=SFM")) =~ ~r/domain=/i

      # Next request: only the host-only cookie is left, and it is signed in.
      resp = build_conn() |> put_req_header("cookie", "_aveline_key=" <> carried) |> get("/papi/me")
      assert json_response(resp, 200)["user"]["username"] == user.username
    end

    test "a logout while the old cookie lingers really signs out", %{conn: conn} do
      user = user_fixture()
      {_t, plaintext} = token_fixture(user)
      old = conn |> post("/login", %{"token" => plaintext}) |> session_cookie_value()

      resp = build_conn() |> put_req_header("cookie", "_aveline_key=" <> old) |> get("/logout")
      cookies = set_cookies(resp)
      assert Enum.any?(cookies, &(&1 =~ "domain=.aveline.ai" and &1 =~ "max-age=0"))
      # the host-only cookie is dropped (max-age=0), not rewritten with the old session
      assert Enum.any?(
               cookies,
               &(String.starts_with?(&1, "_aveline_key=;") and &1 =~ "max-age=0" and not (&1 =~ "domain="))
             )

      refute Enum.any?(cookies, &String.starts_with?(&1, "_aveline_key=SFM"))
    end

    test "an old cookie from another instance's secret carries nothing over", %{conn: conn} do
      resp = conn |> put_req_header("cookie", "_aveline_key=SFMyNTY.forged.signature") |> get("/papi/me")
      assert json_response(resp, 401)
      assert Enum.any?(set_cookies(resp), &(&1 =~ "domain=.aveline.ai" and &1 =~ "max-age=0"))
    end

    test "a request carrying a session cookie also expires the old .aveline.ai one", %{conn: conn} do
      resp = conn |> put_req_header("cookie", "_aveline_key=whatever") |> get("/login")
      expiry = resp |> set_cookies() |> Enum.filter(&(&1 =~ "domain=.aveline.ai"))
      assert [header] = expiry
      assert header =~ ~r/^_aveline_key=;/
      assert header =~ "max-age=0"
    end

    test "a login while the old cookie lingers sets the host-only cookie and expires the old one", %{conn: conn} do
      user = user_fixture()
      {_t, plaintext} = token_fixture(user)

      resp =
        conn
        |> put_req_header("cookie", "_aveline_key=old-domain-cookie")
        |> post("/login", %{"token" => plaintext})

      cookies = set_cookies(resp)
      assert Enum.any?(cookies, &(&1 =~ "domain=.aveline.ai" and &1 =~ "max-age=0"))
      assert Enum.any?(cookies, &(String.starts_with?(&1, "_aveline_key=SFM") and not (&1 =~ ~r/domain=/i)))
    end

    test "a request with no session cookie gets no expiry", %{conn: conn} do
      resp = get(conn, "/login")
      refute Enum.any?(set_cookies(resp), &(&1 =~ "domain=.aveline.ai"))
    end

    test "why: with two cookies of one name, Plug keeps the first (the browser sends the older first)" do
      assert Plug.Conn.Cookies.decode("_aveline_key=old; _aveline_key=new")["_aveline_key"] == "old"
    end

    test "no cookie, expiry included, is set on a legacy host", %{conn: conn} do
      user = user_fixture()
      {_t, plaintext} = token_fixture(user)

      resp =
        conn
        |> on_host(@legacy)
        |> put_req_header("cookie", "_aveline_key=whatever")
        |> put_req_header("authorization", "Bearer " <> plaintext)
        |> get("/api/me")

      assert resp.status == 200
      assert set_cookies(resp) == []
    end
  end

  # ===== the hand-typed addresses =====

  test "the agent prompt and the guide always name this instance's address for aveline login" do
    login = "aveline login --api-url " <> Aveline.Config.base_url()
    assert AvelineWeb.Setup.login_command() == login
    assert AvelineWeb.Setup.prompt(%{slug: "team"}) =~ "`" <> login <> "`"
    guide = Aveline.Guide.blocks() |> Jason.encode!()
    assert guide =~ login
    refute guide =~ "app.aveline.ai"
  end

  # ===== the log line =====

  describe "log line" do
    setup do
      level = Logger.level()
      Logger.configure(level: :info)
      on_exit(fn -> Logger.configure(level: level) end)
      :ok
    end

    test "a forwarded page logs host, action, method, first path segment and client; never the query", %{conn: conn} do
      log =
        capture_log(fn ->
          conn
          |> on_host(@legacy)
          |> put_req_header("user-agent", "Mozilla/5.0 (Macintosh) Chrome/140")
          |> get("/w/secret-team/d/plan?token=avl_leak&q=x")
        end)

      assert log =~ "legacy_host host=app.aveline.ai action=forwarded method=GET path=/w client=Mozilla"
      line = legacy_line(log)
      refute line =~ "secret-team"
      refute log =~ "avl_leak"
      refute line =~ "plan"
    end

    test "a served API call logs action=served and the CLI's client token, never the key or body", %{conn: conn} do
      user = user_fixture()
      {_t, plaintext} = token_fixture(user)

      log =
        capture_log(fn ->
          conn
          |> on_host(@legacy)
          |> put_req_header("user-agent", "Go-http-client/1.1")
          |> put_req_header("authorization", "Bearer " <> plaintext)
          |> post("/api/keys", %{"name" => "body-secret"})
        end)

      assert log =~ "legacy_host host=app.aveline.ai action=served method=POST path=/api client=Go-http-client"
      refute log =~ plaintext
      refute log =~ "body-secret"
      refute legacy_line(log) =~ "/keys"
    end

    test "a request with no user agent says client=none; a hostile one cannot forge a line", %{conn: conn} do
      log = capture_log(fn -> conn |> on_host(@legacy) |> get("/api/heartbeat") end)
      assert log =~ "action=served method=GET path=/api client=none"

      log =
        capture_log(fn ->
          build_conn()
          |> on_host(@legacy)
          |> put_req_header("user-agent", "evil\nlegacy_host host=x action=forged")
          |> get("/api/heartbeat")
        end)

      # only the first token, newline dropped: still one line, one action
      assert String.ends_with?(legacy_line(log), "action=served method=GET path=/api client=evillegacy_host")
      refute log =~ "action=forged"
    end

    test "nothing is logged for the app's own host", %{conn: conn} do
      log = capture_log(fn -> conn |> get("/login") end)
      refute log =~ "legacy_host"
    end
  end

  test "the SPA bootstrap carries this instance's host", %{conn: conn} do
    html = conn |> get("/login") |> html_response(200)
    [_, json] = Regex.run(~r/<script id="spa-bootstrap" type="application\/json">([^<]+)<\/script>/, html)
    boot = Jason.decode!(json)
    assert boot["host"] == String.replace(Aveline.Config.base_url(), ~r{^https?://}, "")
    assert boot["url"] == Aveline.Config.base_url()
  end
end
