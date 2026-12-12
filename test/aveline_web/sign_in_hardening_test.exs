defmodule AvelineWeb.SignInHardeningTest do
  @moduledoc """
  The security review's findings on PR 1, each as the attack it was and
  the answer it gets now (docs/identity.md):

    * F1: no account-existence oracle through start-then-code, and no mail
      work inside the request;
    * F2: nobody can lock an instance's people out through everybody's
      bucket, and an exhausted address keeps its live code;
    * F4: guessing across many sign-ins gets ten wrong codes an hour;
    * F5: no client-IP header is believed unless one is named;
    * F6: the `__Host-` cookie, a fresh browser key at every start, the idle
      expiry, Log out everywhere;
    * F7: HTTPS only, with HSTS, where the instance is https.
  """
  use AvelineWeb.ConnCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Aveline.Accounts.{Session, User}
  alias Aveline.Repo
  alias Aveline.SignIn.LoginToken

  @moduletag :capture_log

  @roomy [
    browser: [limit: 10, window_s: 3_600],
    address: [limit: 30, window_s: 3_600],
    source: [limit: 20, window_s: 3_600],
    global: [limit: 200, window_s: 86_400]
  ]

  setup do
    Aveline.Limiter.reset()
    :ok
  end

  defp with_budget(changes) do
    previous = Application.fetch_env!(:aveline, :sign_in_mail_budget)
    Application.put_env(:aveline, :sign_in_mail_budget, Keyword.merge(@roomy, changes))
    on_exit(fn -> Application.put_env(:aveline, :sign_in_mail_budget, previous) end)
  end

  defp start(conn, email), do: conn |> post("/papi/auth/start", %{"email" => email})

  defp code(conn, email, code), do: post(conn, "/papi/auth/code", %{"email" => email, "code" => code})

  defp answer(conn), do: {conn.status, conn.resp_body}

  # A code that is not this row's (the row's own is never known for an
  # address that got no mail).
  defp wrong_code(email) do
    hashes = Repo.all(from(t in LoginToken, where: t.email == ^email, select: t.code_hash))
    Enum.find(["000000", "111111", "222222"], fn c -> :crypto.hash(:sha256, c) not in hashes end)
  end

  defp user(conn), do: conn |> get("/papi/me") |> json_response(200) |> Map.get("user")

  describe "F1: no oracle in start-then-code" do
    for mode <- [:open, :invite, :closed] do
      test "#{mode}: a wrong code after a start answers the same bytes for a known and an unknown address" do
        Repo.insert!(%User{email: "known@example.com", username: "known"})
        with_signup(unquote(mode))

        answers =
          for email <- ["known@example.com", "unknown@example.com"] do
            asked = build_conn() |> with_csrf() |> start(email)
            assert response(asked, 200) == ~s({"ok":true})
            asked |> carry_on() |> code(email, wrong_code(email)) |> answer()
          end

        assert [{422, body}, {422, body}] = answers
        assert body =~ "not right"
      end
    end

    test "the request does no mail work: the mail is delivered by another process" do
      previous = Application.get_env(:aveline, Aveline.Mailer)
      Application.put_env(:aveline, Aveline.Mailer, adapter: Aveline.RecordingMailer)
      on_exit(fn -> Application.put_env(:aveline, Aveline.Mailer, previous) end)

      build_conn() |> with_csrf() |> start("her@example.com") |> json_response(200)
      assert_receive {:mail_sent_from, pid}
      assert pid != self()
    end
  end

  describe "F2: everybody's bucket and an address's" do
    test "a stranger spending everybody's bucket does not stop an account's mail" do
      Repo.insert!(%User{email: "owner@example.com", username: "owner"})
      with_budget(global: [limit: 3, window_s: 86_400])

      for n <- 1..10, do: build_conn() |> with_csrf() |> start("junk#{n}@example.com") |> json_response(200)
      # the three the bucket allows, delivered off the requests
      for _ <- 1..3, do: assert_receive({:email, _})

      assert %{mail: mail} = build_conn() |> with_csrf() |> start_sign_in("owner@example.com")
      assert mail.to == [{"", "owner@example.com"}]
    end

    test "an address someone exhausts keeps the code it was already mailed" do
      Repo.insert!(%User{email: "owner@example.com", username: "owner"})
      with_budget(address: [limit: 2, window_s: 3_600])
      %{conn: asked, code: code} = build_conn() |> with_csrf() |> start_sign_in("owner@example.com")

      for _ <- 1..5 do
        assert build_conn() |> with_csrf() |> start("owner@example.com") |> response(200) == ~s({"ok":true})
      end

      assert %{"ok" => true} = asked |> carry_on() |> code("owner@example.com", code) |> json_response(200)
    end

    test "a refused start reads the same for a known and an unknown address, code included" do
      Repo.insert!(%User{email: "known@example.com", username: "known"})
      with_budget(address: [limit: 1, window_s: 3_600])

      answers =
        for email <- ["known@example.com", "unknown@example.com"] do
          build_conn() |> with_csrf() |> start(email) |> json_response(200)
          refused = build_conn() |> with_csrf() |> start(email)
          {answer(refused), refused |> carry_on() |> code(email, "123456") |> answer()}
        end

      assert [same, same] = answers
    end
  end

  describe "N2: an account's own browser is not locked out by a stranger" do
    test "a browser that signed in before still gets new mail when a stranger exhausts the address" do
      Repo.insert!(%User{email: "owner@example.com", username: "owner"})
      with_budget(address: [limit: 2, window_s: 3_600])
      owners = signed_in(build_conn(), "owner@example.com")
      out = owners |> post("/papi/auth/logout") |> carry_on()
      assert Plug.Conn.fetch_cookies(out).req_cookies[AvelineWeb.Doors.remembered_cookie()]
      flush_mail()

      # the sign-in spent one of the address's two; one more mail goes, then none
      for _ <- 1..5, do: build_conn() |> with_csrf() |> start("owner@example.com") |> json_response(200)
      assert_receive {:email, _}

      # a fresh browser is held back by the address's bucket...
      build_conn() |> with_csrf() |> start("owner@example.com") |> json_response(200)
      refute_receive {:email, _}, 200

      # ...the owner's own browser is not
      assert %{mail: mail} = start_sign_in(out, "owner@example.com")
      assert mail.to == [{"", "owner@example.com"}]
    end

    test "a tag made with another secret is not believed" do
      Repo.insert!(%User{email: "owner@example.com", username: "owner"})
      with_budget(address: [limit: 1, window_s: 3_600])
      user = Repo.get_by!(User, email: "owner@example.com")
      forged = Aveline.SignIn.Secrets.remember_tag(String.duplicate("x", 64), user.id)
      build_conn() |> with_csrf() |> start("owner@example.com") |> json_response(200)
      assert_receive {:email, _}

      build_conn()
      |> put_req_cookie(AvelineWeb.Doors.remembered_cookie(), forged)
      |> with_csrf()
      |> start("owner@example.com")
      |> json_response(200)

      refute_receive {:email, _}, 200
    end
  end

  describe "F4: wrong codes across sign-ins" do
    test "ten wrong codes in an hour kill every live code for the address; its link still works" do
      email = "owner@example.com"
      %{conn: owner, code: right, token: token} = build_conn() |> with_csrf() |> start_sign_in(email)

      attacker = fn tries ->
        asked = build_conn() |> with_csrf() |> start(email)
        browser = carry_on(asked)
        for _ <- 1..tries, do: code(browser, email, wrong_code(email))
      end

      attacker.(5)
      attacker.(5)
      flush_mail()

      assert %{"error" => %{"message" => "That sign-in link has expired. Ask for a new one."}} =
               owner |> carry_on() |> code(email, right) |> json_response(422)

      assert %{"ok" => true} =
               build_conn() |> with_csrf() |> post("/papi/auth/link", %{"token" => token}) |> json_response(200)
    end

    test "nine wrong codes leave the owner's code alive" do
      email = "owner@example.com"
      %{conn: owner, code: right} = build_conn() |> with_csrf() |> start_sign_in(email)
      asked = build_conn() |> with_csrf() |> start(email)
      browser = carry_on(asked)
      for _ <- 1..4, do: code(browser, email, wrong_code(email))
      asked2 = build_conn() |> with_csrf() |> start(email)
      browser2 = carry_on(asked2)
      for _ <- 1..5, do: code(browser2, email, wrong_code(email))

      assert %{"ok" => true} = owner |> carry_on() |> code(email, right) |> json_response(200)
    end
  end

  describe "F6: the cookie, the browser key, idle sessions, Log out everywhere" do
    test "the session cookie is __Host-avl_session: Secure, Path=/, no Domain" do
      assert session_cookie() == "__Host-avl_session"
      cookie = (build_conn() |> with_csrf() |> start("her@example.com")).resp_cookies[session_cookie()]
      assert cookie.secure
      assert cookie.path == "/"
      refute Map.get(cookie, :domain)
    end

    test "every start mints a fresh browser key: only the newest mail's code works here" do
      %{conn: first, code: old_code} = build_conn() |> with_csrf() |> start_sign_in("her@example.com")
      %{conn: second, code: new_code} = first |> carry_on() |> start_sign_in("her@example.com")
      browser = carry_on(second)

      assert %{"ok" => false} = browser |> code("her@example.com", old_code) |> json_response(422)
      assert %{"ok" => true} = browser |> code("her@example.com", new_code) |> json_response(200)
    end

    test "a session unused for 30 days is nobody" do
      browser = signed_in(build_conn(), "her@example.com")
      Repo.update_all(Session, set: [last_seen_at: DateTime.add(DateTime.utc_now(), -31 * 86_400, :second)])
      assert user(browser) == nil
    end

    test "a session's last use moves forward at most once an hour" do
      browser = signed_in(build_conn(), "her@example.com")
      recent = DateTime.add(DateTime.utc_now(), -600, :second)
      Repo.update_all(Session, set: [last_seen_at: recent])
      assert user(browser)
      assert Repo.one(Session).last_seen_at == recent

      old = DateTime.add(DateTime.utc_now(), -7_200, :second)
      Repo.update_all(Session, set: [last_seen_at: old])
      assert user(browser)
      assert DateTime.compare(Repo.one(Session).last_seen_at, old) == :gt
    end

    test "Log out everywhere ends every session of the account, and only its" do
      laptop = signed_in(build_conn(), "her@example.com")
      phone = signed_in(build_conn(), "her@example.com")
      other = signed_in(build_conn(), "him@example.com")

      out = post(laptop, "/papi/auth/logout-everywhere")
      assert %{"ok" => true, "csrf" => _} = json_response(out, 200)
      assert user(carry_on(out)) == nil
      assert user(phone) == nil
      assert user(other)["email"] == "him@example.com"
    end

    test "a stranger logs nobody out everywhere" do
      assert %{"error" => %{"code" => "signed_out"}} =
               build_conn() |> with_csrf() |> post("/papi/auth/logout-everywhere") |> json_response(401)
    end
  end

  describe "F7: HTTPS only where the instance is https" do
    setup do
      Application.put_env(:aveline, :force_ssl, rewrite_on: [:x_forwarded_proto], hsts: true, host: nil)
      on_exit(fn -> Application.delete_env(:aveline, :force_ssl) end)
    end

    test "plain http is sent to https" do
      conn = get(build_conn(), "/")
      assert conn.status == 301
      assert [location] = get_resp_header(conn, "location")
      assert String.starts_with?(location, "https://")
    end

    test "the health check is never redirected: 200 over plain http" do
      conn = get(build_conn(), "/api/heartbeat")
      assert conn.status == 200
      assert %{"ok" => true, "service" => "aveline"} = Jason.decode!(conn.resp_body)
    end

    test "behind the proxy, https is served with HSTS" do
      conn = build_conn() |> put_req_header("x-forwarded-proto", "https") |> get("/")
      assert conn.status == 200
      assert [hsts] = get_resp_header(conn, "strict-transport-security")
      assert hsts =~ "max-age="
    end
  end

  test "F7: with nothing configured (dev, test, compose over http) http is served" do
    assert build_conn() |> get("/") |> html_response(200)
  end

  defp flush_mail do
    receive do
      {:email, _} -> flush_mail()
    after
      0 -> :ok
    end
  end
end
