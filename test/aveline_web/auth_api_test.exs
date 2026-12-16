defmodule AvelineWeb.AuthApiTest do
  @moduledoc """
  Signing in, through the routes (docs/identity.md): the envelope, the
  CSRF, the mail, the cookie, and every rule of ermwut's identity doc
  (its auth_api_test, translated): a GET never signs anyone in; tokens
  and codes sha256 at rest, single use, fifteen minutes, five tries; a
  code redeems only from the browser that asked; a start answers the same
  for every address; `next` is a local path; the shell never carries the
  email; rate limits.
  """
  # The limiter is one process for the node: not async.
  use AvelineWeb.ConnCase, async: false

  # A refused start logs its policy; keep the run's output clean.
  @moduletag :capture_log

  import Swoosh.TestAssertions

  alias Aveline.Accounts.User
  alias Aveline.{Limiter, Repo}
  alias Aveline.SignIn.LoginToken

  @dead "That sign-in link has expired. Ask for a new one."

  setup do
    Limiter.reset()
    :ok
  end

  defp with_budget(budget) do
    previous = Application.fetch_env!(:aveline, :sign_in_mail_budget)
    Application.put_env(:aveline, :sign_in_mail_budget, budget)
    on_exit(fn -> Application.put_env(:aveline, :sign_in_mail_budget, previous) end)
  end

  @roomy [
    browser: [limit: 10, window_s: 3_600],
    address: [limit: 30, window_s: 3_600],
    source: [limit: 20, window_s: 3_600],
    global: [limit: 200, window_s: 86_400]
  ]

  defp with_client_ip_header(header) do
    Application.put_env(:aveline, :client_ip_header, header)
    on_exit(fn -> Application.delete_env(:aveline, :client_ip_header) end)
  end

  defp count(schema), do: Repo.aggregate(schema, :count)

  describe "POST /papi/auth/start" do
    test "mails a link and a code, and keeps only their hashes", %{conn: conn} do
      %{token: token, code: code, mail: mail} =
        conn |> with_csrf() |> start_sign_in("Her@Example.com", %{"next" => "/w/somewhere"})

      assert mail.subject == "Sign in to Aveline"
      assert mail.to == [{"", "her@example.com"}]
      assert mail.html_body =~ "/login/#{token}"
      assert mail.text_body =~ "15 minutes"

      row = Repo.one(LoginToken)
      assert row.email == "her@example.com"
      assert row.next == "/w/somewhere"
      assert row.token_hash == :crypto.hash(:sha256, token)
      assert row.code_hash == :crypto.hash(:sha256, code)
      assert is_binary(row.browser_hash)
      assert DateTime.diff(row.expires_at, row.inserted_at) == 900
    end

    test "an address with an account answers exactly the same", %{conn: conn} do
      Repo.insert!(%User{email: "her@example.com", username: "her"})
      browser = with_csrf(conn)

      assert browser |> post("/papi/auth/start", %{"email" => "her@example.com"}) |> response(200) == ~s({"ok":true})
      assert browser |> post("/papi/auth/start", %{"email" => "new@example.com"}) |> response(200) == ~s({"ok":true})
    end

    test "a next that is not a local path is not kept", %{conn: conn} do
      conn |> with_csrf() |> start_sign_in("her@example.com", %{"next" => "//evil.example.com"})
      assert Repo.one(LoginToken).next == nil
    end

    test "something that is not an address is refused, and nothing is sent", %{conn: conn} do
      body = conn |> with_csrf() |> post("/papi/auth/start", %{"email" => "nobody"}) |> json_response(422)
      assert %{"ok" => false, "error" => %{"code" => "validation_failed"}} = body
      assert_no_email_sent()
      assert count(LoginToken) == 0
    end

    test "a browser that asks too often is answered the same and not mailed", %{conn: conn} do
      browser = with_csrf(conn)
      first = post(browser, "/papi/auth/start", %{"email" => "her0@example.com"})
      browser = carry_on(first)

      for n <- 1..10 do
        assert browser |> post("/papi/auth/start", %{"email" => "her#{n}@example.com"}) |> response(200) ==
                 ~s({"ok":true})
      end

      assert count(LoginToken) == 10
    end

    test "one address has its own ceiling, whichever browsers ask", %{conn: conn} do
      with_budget(Keyword.put(@roomy, :address, limit: 2, window_s: 3_600))

      for _ <- 1..3 do
        assert build_conn()
               |> with_csrf()
               |> post("/papi/auth/start", %{"email" => "victim@example.com"})
               |> response(200) ==
                 ~s({"ok":true})
      end

      _ = conn
      assert count(LoginToken) == 2
    end

    test "with a trusted header named, fresh cookies cannot outsend one source" do
      with_budget(Keyword.put(@roomy, :source, limit: 2, window_s: 3_600))
      with_client_ip_header("fly-client-ip")

      bodies =
        for n <- 1..3 do
          build_conn()
          |> with_csrf()
          |> put_req_header("fly-client-ip", "203.0.113.9")
          |> post("/papi/auth/start", %{"email" => "rotated#{n}@example.com"})
          |> response(200)
        end

      assert Enum.uniq(bodies) == [~s({"ok":true})]
      assert count(LoginToken) == 2
    end

    test "with no header named (the default), a visitor's own header is not believed" do
      with_budget(Keyword.put(@roomy, :source, limit: 1, window_s: 3_600))

      for n <- 1..2 do
        build_conn()
        |> with_csrf()
        |> put_req_header("fly-client-ip", "203.0.113.9")
        |> post("/papi/auth/start", %{"email" => "nohdr#{n}@example.com"})
        |> json_response(200)
      end

      assert count(LoginToken) == 2
    end

    test "everybody's ceiling caps the mail to strangers, not their rows" do
      with_budget(Keyword.put(@roomy, :global, limit: 2, window_s: 86_400))

      for n <- 1..3 do
        build_conn() |> with_csrf() |> post("/papi/auth/start", %{"email" => "g#{n}@example.com"}) |> json_response(200)
      end

      assert count(LoginToken) == 3
      assert_receive {:email, _}
      assert_receive {:email, _}
      refute_receive {:email, _}, 200
    end

    test "a write with no CSRF token is refused, as JSON the client reads", %{conn: conn} do
      refused = conn |> csrf_checked() |> post("/papi/auth/start", %{"email" => "her@example.com"})
      assert %{"ok" => false, "error" => %{"code" => "csrf"}} = json_response(refused, 403)
      assert_no_email_sent()
    end

    test "a stale page token is refused, and /papi/me hands over a good one", %{conn: conn} do
      page = with_csrf(conn)
      lost = delete_req_cookie(page, session_cookie())
      refused = post(lost, "/papi/auth/start", %{"email" => "her@example.com"})
      assert %{"error" => %{"code" => "csrf"}} = json_response(refused, 403)

      me = refused |> recycle() |> csrf_checked() |> get("/papi/me")
      assert %{"ok" => true, "csrf" => fresh} = json_response(me, 200)

      again = me |> recycle() |> csrf_checked() |> put_req_header("x-csrf-token", fresh)
      assert %{"ok" => true} = again |> post("/papi/auth/start", %{"email" => "her@example.com"}) |> json_response(200)
    end
  end

  describe "GET /login/:token" do
    test "reads the token, says who it is for, and spends nothing", %{conn: conn} do
      %{token: token} = conn |> with_csrf() |> start_sign_in("her@example.com")

      page = build_conn() |> get("/login/#{token}")
      html = html_response(page, 200)

      assert Jason.decode!(meta(html, "login")) == %{"email" => "her@example.com", "next" => "/", "state" => "confirm"}
      assert meta(html, "robots") == "noindex"
      assert get_resp_header(page, "cache-control") == ["private, no-store"]
      assert is_nil(Repo.one(LoginToken).consumed_at)
      assert count(User) == 0

      assert Jason.decode!(meta(html, "me")) == %{
               "signed_in" => false,
               "id" => nil,
               "username" => nil,
               "photo" => nil,
               "workspaces" => [],
               "signup" => "open"
             }
    end

    test "its request line is never logged: the path is the token" do
      refute AvelineWeb.Endpoint.log_level(%Plug.Conn{path_info: ["login", "a-token"]})
      assert AvelineWeb.Endpoint.log_level(%Plug.Conn{path_info: ["w", "x"]}) == :info
    end

    test "a token that means nothing reads as expired; a bare /login is the unknown page", %{conn: conn} do
      assert conn |> get("/login/not-a-token") |> html_response(200) |> meta("login") == ~s({"state":"expired"})
      refute build_conn() |> get("/login") |> html_response(404) |> meta("login")
    end

    test "no GET signs anyone in: not the link, not any page", %{conn: conn} do
      %{token: token} = conn |> with_csrf() |> start_sign_in("her@example.com")

      for path <- ["/login/#{token}", "/papi/auth/link?token=#{token}", "/papi/auth/code"] do
        build_conn() |> get(path)
      end

      assert count(User) == 0
      assert is_nil(Repo.one(LoginToken).consumed_at)
    end
  end

  describe "POST /papi/auth/link" do
    test "signs in the browser that posted, once, on a fresh session", %{conn: conn} do
      %{conn: asked, token: token} = conn |> with_csrf() |> start_sign_in("her@example.com", %{"next" => "/w/acme"})
      browser = carry_on(asked)
      answer = post(browser, "/papi/auth/link", %{"token" => token})

      assert %{
               "ok" => true,
               "next" => "/w/acme",
               "new" => true,
               "csrf" => csrf,
               "user" => %{"email" => "her@example.com", "username" => "user" <> _, "workspaces" => []}
             } = json_response(answer, 200)

      assert is_binary(csrf)
      assert answer.resp_cookies[session_cookie()].value
      assert count(Aveline.Accounts.Session) == 1

      # Spent: opening the mail twice signs in once.
      assert %{"error" => %{"message" => @dead}} =
               browser |> post("/papi/auth/link", %{"token" => token}) |> json_response(422)
    end

    test "a token belonging to nothing is refused with the one sentence", %{conn: conn} do
      body = conn |> with_csrf() |> post("/papi/auth/link", %{"token" => "made-up"}) |> json_response(422)
      assert body["error"]["message"] == @dead
      assert count(User) == 0
    end

    test "an expired token is the same sentence", %{conn: conn} do
      %{token: token} = conn |> with_csrf() |> start_sign_in("her@example.com")
      Repo.update_all(LoginToken, set: [expires_at: DateTime.add(DateTime.utc_now(), -1, :second)])

      assert %{"error" => %{"message" => @dead}} =
               build_conn() |> with_csrf() |> post("/papi/auth/link", %{"token" => token}) |> json_response(422)
    end

    test "a second sign-in to the same account is not new, and keeps its name" do
      first = signed_in(build_conn(), "her@example.com")
      name = first |> get("/papi/me") |> json_response(200) |> get_in(["user", "username"])

      %{conn: asked, token: again} = build_conn() |> with_csrf() |> start_sign_in("her@example.com")
      body = asked |> carry_on() |> post("/papi/auth/link", %{"token" => again}) |> json_response(200)

      assert body["new"] == false
      assert body["user"]["username"] == name
      assert count(User) == 1
    end
  end

  describe "POST /papi/auth/code" do
    test "the code signs in the browser that asked for it", %{conn: conn} do
      %{conn: asked, code: code} = conn |> with_csrf() |> start_sign_in("her@example.com")

      answer = asked |> carry_on() |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => code})
      assert %{"ok" => true, "new" => true} = json_response(answer, 200)
    end

    test "the same code from another browser is worth nothing", %{conn: conn} do
      %{code: code} = conn |> with_csrf() |> start_sign_in("her@example.com")

      body =
        build_conn()
        |> with_csrf()
        |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => code})
        |> json_response(422)

      assert body["error"]["message"] == @dead
      assert count(User) == 0
    end

    test "another browser that started its own sign-in still cannot use this one's code", %{conn: conn} do
      %{code: code} = conn |> with_csrf() |> start_sign_in("her@example.com")
      %{conn: other} = build_conn() |> with_csrf() |> start_sign_in("him@example.com")

      body =
        other
        |> carry_on()
        |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => code})
        |> json_response(422)

      assert body["error"]["message"] == @dead
    end

    test "five wrong tries and the token is dead", %{conn: conn} do
      %{conn: asked, code: code} = conn |> with_csrf() |> start_sign_in("her@example.com")
      laptop = carry_on(asked)
      wrong = if code == "000000", do: "111111", else: "000000"

      for _ <- 1..4 do
        assert %{"error" => %{"message" => message}} =
                 laptop
                 |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => wrong})
                 |> json_response(422)

        assert message =~ "not right"
      end

      assert %{"error" => %{"message" => @dead}} =
               laptop |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => wrong}) |> json_response(422)

      assert %{"ok" => false} =
               laptop |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => code}) |> json_response(422)

      assert count(User) == 0
      assert Repo.one(LoginToken).attempts == 5
    end

    test "a spent code is dead, and so is its link", %{conn: conn} do
      %{conn: asked, code: code, token: token} = conn |> with_csrf() |> start_sign_in("her@example.com")
      laptop = carry_on(asked)
      laptop |> post("/papi/auth/code", %{"email" => "her@example.com", "code" => code}) |> json_response(200)

      assert %{"error" => %{"message" => @dead}} =
               build_conn() |> with_csrf() |> post("/papi/auth/link", %{"token" => token}) |> json_response(422)
    end
  end

  describe "who this browser is" do
    test "/papi/me and the shell name the account; the shell never the email" do
      browser = signed_in(build_conn(), "her@example.com")

      me = get(browser, "/papi/me")
      assert get_resp_header(me, "cache-control") == ["no-store"]
      assert %{"user" => %{"email" => "her@example.com", "username" => name}} = json_response(me, 200)

      html = browser |> get("/") |> html_response(200)

      assert Jason.decode!(meta(html, "me")) == %{
               "signed_in" => true,
               "id" => Aveline.Accounts.Users.by_username(name).id,
               "username" => name,
               "photo" => nil,
               "workspaces" => [],
               "signup" => "open"
             }

      refute html =~ "her@example.com"
      assert get_resp_header(browser |> get("/"), "cache-control") == ["private, no-store"]
    end

    test "a stranger has no account", %{conn: conn} do
      assert %{"ok" => true, "user" => nil, "csrf" => _} = conn |> get("/papi/me") |> json_response(200)
    end

    test "a signed-in browser renames its account; a taken or refused name changes nothing" do
      Repo.insert!(%User{email: "him@example.com", username: "Kaveet"})
      browser = signed_in(build_conn(), "her@example.com")

      assert %{"user" => %{"username" => "Arie"}} =
               browser |> post("/papi/me/username", %{"username" => " Arie "}) |> json_response(200)

      assert %{"error" => %{"message" => "That name is taken."}} =
               browser |> post("/papi/me/username", %{"username" => "kaveet"}) |> json_response(422)

      assert %{"error" => %{"message" => "Usernames are 3 characters at least"}} =
               browser |> post("/papi/me/username", %{"username" => "ab"}) |> json_response(422)

      assert %{"error" => %{"message" => "That name is taken by the site itself"}} =
               browser |> post("/papi/me/username", %{"username" => "Aveline_Team"}) |> json_response(422)

      assert Repo.get_by!(User, email: "her@example.com").username == "Arie"
    end

    test "a stranger renames nothing", %{conn: conn} do
      assert %{"error" => %{"code" => "signed_out"}} =
               conn |> with_csrf() |> post("/papi/me/username", %{"username" => "Arie"}) |> json_response(401)
    end
  end
end
