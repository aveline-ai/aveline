defmodule AvelineWeb.Api.SignupModeTest do
  @moduledoc """
  The instance's signup mode (env SIGNUP: open | invite | closed) at every
  door that creates an account, and at the doors that must not change:

    * `GET /papi/signup/preview-token`: refused only when closed
    * `POST /papi/signup` without an invite code: allowed only when open
    * `POST /papi/signup` with an invite code: refused when closed
    * `Aveline.Accounts.signup/1`, the one function that inserts a user
      from a request, refuses on its own too
    * signing in (`POST /papi/session`, `POST /login`) and accepting an
      invite as an existing account work in every mode
    * the SPA bootstrap carries the mode; the gate page drops its
      "New to Aveline?" line when closed

  async: false because the mode is application env.
  """
  use AvelineWeb.ConnCase, async: false

  import Aveline.Fixtures

  alias Aveline.Accounts
  alias Aveline.Workspaces

  @closed_message "Sign-up is closed on this instance. Aveline is self-hosted: https://github.com/aveline-ai/aveline"

  setup do
    previous = Application.get_env(:aveline, :signup)
    on_exit(fn -> Application.put_env(:aveline, :signup, previous) end)
    :ok
  end

  defp mode(m), do: Application.put_env(:aveline, :signup, m)

  defp papi_conn(conn, session \\ %{}) do
    csrf = Plug.CSRFProtection.get_csrf_token()
    state = Plug.CSRFProtection.dump_state()

    conn
    |> Plug.Test.init_test_session(Map.merge(%{"_csrf_token" => state}, session))
    |> put_req_header("x-csrf-token", csrf)
  end

  defp plain_signup(conn) do
    username = "plain-#{unique_int()}"

    resp =
      conn
      |> papi_conn()
      |> post("/papi/signup", %{
        "username" => username,
        "workspace_name" => "Plain #{unique_int()}",
        "template" => "blank",
        "token" => Aveline.Tokens.generate_plaintext(),
        "copied" => true
      })

    {resp, username}
  end

  defp invite_signup(conn, code) do
    username = "invited-#{unique_int()}"

    resp =
      conn
      |> papi_conn()
      |> post("/papi/signup", %{"username" => username, "invite_code" => code, "copied" => true})

    {resp, username}
  end

  defp live_invite do
    creator = user_fixture()
    ws = workspace_fixture(creator)
    {:ok, invite} = Workspaces.ensure_invite(ws.id, creator.id)
    {ws, invite}
  end

  defp assert_closed(resp) do
    body = json_response(resp, 403)
    assert body["ok"] == false
    assert body["error"]["code"] == "signup_closed"
    assert body["error"]["message"] == @closed_message
  end

  defp assert_sign_in_works(conn) do
    user = user_fixture()
    {_token, plaintext} = token_fixture(user)

    body = conn |> papi_conn() |> post("/papi/session", %{"token" => plaintext}) |> json_response(200)
    assert body["user"]["username"] == user.username

    form = conn |> Plug.Test.init_test_session(%{}) |> post("/login", %{"token" => plaintext})
    assert redirected_to(form) == "/"
    assert get_session(form, :user_id) == user.id
  end

  defp assert_existing_account_can_accept_invite(conn) do
    {ws, invite} = live_invite()
    joiner = user_fixture()

    body =
      conn
      |> papi_conn(%{"user_id" => joiner.id})
      |> post("/papi/invites/#{invite.code}/accept")
      |> json_response(200)

    assert body["workspace"]["slug"] == ws.slug
    assert Workspaces.member?(ws.id, joiner.id)
  end

  defp bootstrap(conn) do
    html = conn |> get("/login") |> html_response(200)
    [_, json] = Regex.run(~r/<script id="spa-bootstrap" type="application\/json">([^<]+)<\/script>/, html)
    Jason.decode!(json)
  end

  # ===== open (the default) =====

  describe "open" do
    setup do
      mode(:open)
      :ok
    end

    test "preview token, plain signup and invite signup all work", %{conn: conn} do
      body = conn |> papi_conn() |> get("/papi/signup/preview-token") |> json_response(200)
      assert String.starts_with?(body["token"], "avl_")

      {resp, username} = plain_signup(conn)
      assert json_response(resp, 200)["user"]["username"] == username

      {ws, invite} = live_invite()
      {resp, username} = invite_signup(conn, invite.code)
      assert json_response(resp, 200)["workspace"]["slug"] == ws.slug
      assert Workspaces.member?(ws.id, Accounts.get_user_by_username(username).id)
    end

    test "is the default when nothing sets it", %{conn: conn} do
      Application.delete_env(:aveline, :signup)
      assert Aveline.Config.signup_mode() == :open
      {resp, _} = plain_signup(conn)
      assert json_response(resp, 200)["ok"] == true
    end

    test "sign-in, invite accept and the bootstrap", %{conn: conn} do
      assert_sign_in_works(conn)
      assert_existing_account_can_accept_invite(conn)
      assert bootstrap(conn)["signup"] == "open"
    end
  end

  # ===== invite =====

  describe "invite" do
    setup do
      mode(:invite)
      :ok
    end

    test "refuses plain signup and creates nobody", %{conn: conn} do
      {resp, username} = plain_signup(conn)
      assert_closed(resp)
      assert Accounts.get_user_by_username(username) == nil
    end

    test "accepts a valid invite code", %{conn: conn} do
      {ws, invite} = live_invite()
      {resp, username} = invite_signup(conn, invite.code)
      body = json_response(resp, 200)
      assert body["workspace"]["slug"] == ws.slug
      assert Workspaces.member?(ws.id, Accounts.get_user_by_username(username).id)
    end

    test "refuses an invalid or revoked invite code and creates nobody", %{conn: conn} do
      {resp, username} = invite_signup(conn, "no-such-code")
      assert json_response(resp, 404)["error"]["code"] == "not_found"
      assert Accounts.get_user_by_username(username) == nil

      {_ws, invite} = live_invite()
      {:ok, _} = Workspaces.revoke_invite(invite, invite.created_by_id)
      {resp, username} = invite_signup(conn, invite.code)
      assert json_response(resp, 404)["error"]["code"] == "not_found"
      assert Accounts.get_user_by_username(username) == nil
    end

    test "still hands out a preview token (the invite form needs one)", %{conn: conn} do
      body = conn |> papi_conn() |> get("/papi/signup/preview-token") |> json_response(200)
      assert String.starts_with?(body["token"], "avl_")
    end

    test "sign-in, invite accept and the bootstrap", %{conn: conn} do
      assert_sign_in_works(conn)
      assert_existing_account_can_accept_invite(conn)
      assert bootstrap(conn)["signup"] == "invite"
    end
  end

  # ===== closed =====

  describe "closed" do
    setup do
      mode(:closed)
      :ok
    end

    test "mints no preview token", %{conn: conn} do
      resp = conn |> papi_conn() |> get("/papi/signup/preview-token")
      assert_closed(resp)
      refute Map.has_key?(json_response(resp, 403), "token")
    end

    test "refuses plain signup and creates nobody", %{conn: conn} do
      {resp, username} = plain_signup(conn)
      assert_closed(resp)
      assert Accounts.get_user_by_username(username) == nil
    end

    test "refuses invite signup, even with a valid code, and creates nobody", %{conn: conn} do
      {ws, invite} = live_invite()
      members_before = length(Workspaces.list_members(ws.id))

      {resp, username} = invite_signup(conn, invite.code)
      assert_closed(resp)
      assert Accounts.get_user_by_username(username) == nil
      assert length(Workspaces.list_members(ws.id)) == members_before
    end

    test "sign-in, invite accept for an existing account, and the bootstrap", %{conn: conn} do
      assert_sign_in_works(conn)
      assert_existing_account_can_accept_invite(conn)
      assert bootstrap(conn)["signup"] == "closed"
    end

    test "the gate page drops its sign-up hint", %{conn: conn} do
      owner = user_fixture()
      ws = workspace_fixture(owner)
      html = conn |> get("/w/#{ws.slug}") |> html_response(200)
      assert html =~ "This workspace is private"
      refute html =~ "New to Aveline?"

      mode(:open)
      assert build_conn() |> get("/w/#{ws.slug}") |> html_response(200) =~ "New to Aveline?"
    end
  end

  # ===== Accounts.signup/1 refuses on its own =====

  describe "Accounts.signup/1" do
    test "closed refuses both kinds" do
      mode(:closed)
      {_ws, invite} = live_invite()

      assert {:error, :signup_closed} =
               Accounts.signup(%{"username" => "c-#{unique_int()}", "workspace_name" => "C", "template" => "blank"})

      assert {:error, :signup_closed} =
               Accounts.signup(%{"username" => "c-#{unique_int()}", "invite_code" => invite.code})
    end

    test "invite refuses plain and a dead code, accepts a live code" do
      mode(:invite)
      {ws, invite} = live_invite()

      assert {:error, :signup_closed} =
               Accounts.signup(%{"username" => "i-#{unique_int()}", "workspace_name" => "I", "template" => "blank"})

      assert {:error, :signup_closed} =
               Accounts.signup(%{"username" => "i-#{unique_int()}", "invite_code" => "no-such-code"})

      assert {:ok, %{user: user, joined_workspace: joined}} =
               Accounts.signup(%{"username" => "i-#{unique_int()}", "invite_code" => invite.code})

      assert joined.id == ws.id
      assert Workspaces.member?(ws.id, user.id)
    end

    test "signup_allowed?/2 is the whole table" do
      assert Accounts.signup_allowed?(:open, :plain)
      assert Accounts.signup_allowed?(:open, :invite)
      refute Accounts.signup_allowed?(:invite, :plain)
      assert Accounts.signup_allowed?(:invite, :invite)
      refute Accounts.signup_allowed?(:closed, :plain)
      refute Accounts.signup_allowed?(:closed, :invite)
    end
  end
end
