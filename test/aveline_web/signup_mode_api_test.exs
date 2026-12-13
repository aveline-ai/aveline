defmodule AvelineWeb.SignupModeApiTest do
  @moduledoc """
  SIGNUP (docs/identity.md, "Sign-up mode"): closed and invite (closed
  until invites exist) make no account for an unknown address, and the
  answer to a start is the same bytes whatever the address and the mode.
  """
  use AvelineWeb.ConnCase, async: false

  alias Aveline.Accounts.User
  alias Aveline.Repo
  alias Aveline.SignIn.LoginToken

  setup do
    Aveline.Limiter.reset()
    :ok
  end

  for mode <- [:closed, :invite] do
    test "#{mode}: an unknown address is answered the same, gets its row like any other, and no mail" do
      with_signup(unquote(mode))
      body = build_conn() |> with_csrf() |> post("/papi/auth/start", %{"email" => "new@example.com"}) |> response(200)
      assert body == ~s({"ok":true})
      refute_receive {:email, _}, 200
      assert Repo.aggregate(LoginToken, :count) == 1
    end

    test "#{mode}: an existing account still signs in" do
      Repo.insert!(%User{email: "her@example.com", username: "her"})
      with_signup(unquote(mode))
      browser = signed_in(build_conn(), "her@example.com")
      assert browser |> get("/papi/me") |> json_response(200) |> get_in(["user", "username"]) == "her"
    end

    test "#{mode}: a token minted while open cannot make the account once closed" do
      %{conn: asked, token: token} = build_conn() |> with_csrf() |> start_sign_in("new@example.com")
      with_signup(unquote(mode))

      body = asked |> carry_on() |> post("/papi/auth/link", %{"token" => token}) |> json_response(422)
      assert body["error"]["code"] == "signup_closed"
      assert Repo.aggregate(User, :count) == 0
    end
  end

  test "open: an unknown address becomes an account" do
    with_signup(:open)
    signed_in(build_conn(), "new@example.com")
    assert Repo.get_by!(User, email: "new@example.com").username =~ ~r/^user/
  end

  test "the answer to a start is byte-equal across modes and addresses" do
    Repo.insert!(%User{email: "her@example.com", username: "her"})

    answers =
      for mode <- [:open, :invite, :closed], email <- ["her@example.com", "new@example.com"] do
        with_signup(mode)
        response = build_conn() |> with_csrf() |> post("/papi/auth/start", %{"email" => email})
        {response.status, response.resp_body}
      end

    assert Enum.uniq(answers) == [{200, ~s({"ok":true})}]
  end

  test "the answer to a start is byte-equal for an account and a stranger, with or without an invite held, in invite and closed" do
    Repo.insert!(%User{email: "her@example.com", username: "her"})
    {_scope, _owner, token} = invite_token()

    for mode <- [:invite, :closed], held <- [%{}, %{"invite" => token}] do
      with_signup(mode)

      answers =
        for email <- ["her@example.com", "new@example.com"] do
          response = build_conn() |> with_csrf() |> post("/papi/auth/start", Map.put(held, "email", email))
          {response.status, response.resp_body, get_resp_header(response, "content-type")}
        end

      assert [{200, ~s({"ok":true}), _}] = Enum.uniq(answers), "#{mode} #{inspect(Map.keys(held))}"
    end
  end

  for mode <- [:open, :invite, :closed] do
    test "the shell tells the page the mode (#{mode}), the same for a stranger and an account, and never an email" do
      Repo.insert!(%User{email: "her@example.com", username: "her"})
      with_signup(unquote(mode))
      browser = signed_in(build_conn(), "her@example.com")

      for conn <- [build_conn(), browser] do
        html = conn |> get("/") |> html_response(200)
        assert Jason.decode!(meta(html, "me"))["signup"] == unquote(to_string(mode))
        refute html =~ "her@example.com"
      end
    end
  end

  describe "SIGNUP=invite: a valid invite held by the browser that signs in" do
    defp invite_token do
      owner = Repo.insert!(%User{email: "owner@example.com", username: "owner"})
      new = %Aveline.Workspaces.NewWorkspace{name: "Team", slug: "team"}
      {:ok, place} = Aveline.Workspaces.Store.create(new, owner.id, DateTime.utc_now())
      scope = Aveline.Chat.Scope.from_place(place)
      token = "inv_" <> Aveline.SignIn.Secrets.token()
      Aveline.Workspaces.Members.make_invite(scope, owner.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())
      {scope, owner, token}
    end

    test "makes the new account; the next stop is the join page (by no token), where Join is a POST" do
      {_scope, _owner, token} = invite_token()
      with_signup(:invite)

      %{conn: asked, token: link} =
        build_conn()
        |> with_csrf()
        |> start_sign_in("new@example.com", %{"invite" => token, "next" => "/invite/#{token}"})

      body = asked |> carry_on() |> post("/papi/auth/link", %{"token" => link}) |> json_response(200)
      assert body["new"] == true
      assert body["next"] == "/invite/continue"
      assert Repo.get_by!(User, email: "new@example.com")
    end

    test "without an invite, or with a wrong one, no mail goes and no account is made" do
      {_scope, _owner, _token} = invite_token()
      with_signup(:invite)

      for params <- [%{}, %{"invite" => "inv_wrong"}, %{"invite" => 7}] do
        assert build_conn()
               |> with_csrf()
               |> post("/papi/auth/start", Map.put(params, "email", "new@example.com"))
               |> response(200) == ~s({"ok":true})
      end

      refute_receive {:email, _}, 200
      refute Repo.get_by(User, email: "new@example.com")
    end

    test "an invite revoked between the start and the sign-in makes no account" do
      {scope, owner, token} = invite_token()
      with_signup(:invite)

      %{conn: asked, token: link} =
        build_conn() |> with_csrf() |> start_sign_in("new@example.com", %{"invite" => token})

      Aveline.Workspaces.Members.revoke_invite(scope, owner.id, DateTime.utc_now())

      assert %{"error" => %{"code" => "signup_closed"}} =
               asked |> carry_on() |> post("/papi/auth/link", %{"token" => link}) |> json_response(422)

      refute Repo.get_by(User, email: "new@example.com")
    end

    test "closed still refuses a new account, invite or not" do
      {_scope, _owner, token} = invite_token()
      with_signup(:closed)

      assert build_conn()
             |> with_csrf()
             |> post("/papi/auth/start", %{"email" => "new@example.com", "invite" => token})
             |> response(200) == ~s({"ok":true})

      refute_receive {:email, _}, 200
    end

    test "open needs no invite" do
      with_signup(:open)
      signed_in(build_conn(), "new@example.com")
      assert Repo.get_by!(User, email: "new@example.com")
    end
  end
end
