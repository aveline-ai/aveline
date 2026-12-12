defmodule AvelineWeb.InviteContinueTest do
  @moduledoc """
  A sign-in started from an invite link's page goes back to the join page
  without the invite's token ever being kept (docs/identity.md, "Invites";
  the security review's Q4): the sign-in's row stores no `/invite/<token>`
  path, no page shows the token, the finished sign-in continues at
  `/invite/continue` (the invite carried by id in the session of the
  browser that started it), joining is still a POST, and an invite revoked
  meanwhile is the unknown answer.
  """
  use AvelineWeb.ConnCase, async: false

  alias Aveline.Accounts.User
  alias Aveline.Repo

  setup do
    Aveline.Limiter.reset()
    owner = Repo.insert!(%User{email: "owner@example.com", username: "owner"})
    new = %Aveline.Workspaces.NewWorkspace{name: "Team", slug: "team"}
    {:ok, place} = Aveline.Workspaces.Store.create(new, owner.id, DateTime.utc_now())
    scope = Aveline.Chat.Scope.from_place(place)
    token = "inv_" <> Aveline.SignIn.Secrets.token()
    Aveline.Workspaces.Members.make_invite(scope, owner.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())
    %{scope: scope, owner: owner, token: token}
  end

  defp from_invite(token, email) do
    page = build_conn() |> get("/invite/#{token}")
    assert page.status == 200

    page
    |> recycle()
    |> with_csrf()
    |> start_sign_in(email, %{"invite" => token, "next" => "/invite/#{token}"})
  end

  defp no_token_kept!(token) do
    for row <- Repo.query!("SELECT * FROM login_tokens", []).rows, value <- row, is_binary(value) do
      refute value =~ token
      refute value =~ "/invite/"
    end
  end

  defp answer(conn), do: {conn.status, conn.resp_body}

  for mode <- [:open, :invite] do
    test "#{mode}: the link (another tab of the same browser) signs in and continues to join, token kept nowhere",
         ctx do
      with_signup(unquote(mode))
      %{conn: asked, token: link} = from_invite(ctx.token, "new@example.com")
      no_token_kept!(ctx.token)

      # the mailed link's page names no invite
      browser = carry_on(asked)
      page = browser |> get("/login/#{link}") |> html_response(200)
      refute page =~ ctx.token

      signed = browser |> post("/papi/auth/link", %{"token" => link})
      assert %{"next" => "/invite/continue", "new" => true} = json_response(signed, 200)
      no_token_kept!(ctx.token)

      joined = carry_on(signed)
      cont = get(joined, "/invite/continue")
      assert cont.status == 200
      refute cont.resp_body =~ ctx.token
      assert meta(cont.resp_body, "invite") =~ ~s("name":"Team")

      # a GET never joins; the POST does, once
      assert %{"invite" => %{"role" => nil}} = joined |> get("/papi/invites/continue") |> json_response(200)

      assert %{"workspace" => %{"slug" => "team", "role" => "member"}} =
               joined |> post("/papi/invites/continue/accept", %{}) |> json_response(200)
    end
  end

  test "by the code, too", ctx do
    %{conn: asked, code: code} = from_invite(ctx.token, "new@example.com")
    signed = asked |> carry_on() |> post("/papi/auth/code", %{"email" => "new@example.com", "code" => code})
    assert %{"next" => "/invite/continue"} = json_response(signed, 200)
    assert signed |> carry_on() |> post("/papi/invites/continue/accept", %{}) |> json_response(200)
  end

  test "another browser that opens the mailed link signs in, but is not carried to the invite", ctx do
    %{token: link} = from_invite(ctx.token, "new@example.com")
    other = build_conn() |> with_csrf()
    signed = post(other, "/papi/auth/link", %{"token" => link})
    assert %{"next" => "/"} = json_response(signed, 200)

    unknown = build_conn() |> get("/papi/nothing-here") |> answer()
    assert signed |> carry_on() |> get("/papi/invites/continue") |> answer() == unknown
  end

  test "an invite revoked meanwhile: the continue page and its join are the unknown answer", ctx do
    %{conn: asked, token: link} = from_invite(ctx.token, "member@example.com")
    signed = asked |> carry_on() |> post("/papi/auth/link", %{"token" => link})
    json_response(signed, 200)
    Aveline.Workspaces.Members.revoke_invite(ctx.scope, ctx.owner.id, DateTime.utc_now())

    joined = carry_on(signed)
    unknown_json = build_conn() |> get("/papi/nothing-here") |> answer()
    assert joined |> get("/papi/invites/continue") |> answer() == unknown_json
    assert joined |> post("/papi/invites/continue/accept", %{}) |> answer() == unknown_json
    assert joined |> get("/invite/continue") |> Map.get(:status) == 404
  end

  test "a browser with nothing carried meets the unknown answer at continue" do
    unknown = build_conn() |> get("/papi/nothing-here") |> answer()
    assert build_conn() |> get("/papi/invites/continue") |> answer() == unknown
    assert build_conn() |> get("/invite/continue") |> Map.get(:status) == 404
  end

  test "a next under /invite is never stored, with or without an invite" do
    for next <- ["/invite/inv_abc", "/invite", "/invite/continue"] do
      assert Aveline.SignIn.Rules.stored_next(next) == nil
    end

    assert Aveline.SignIn.Rules.stored_next("/w/team") == "/w/team"
    assert Aveline.SignIn.Rules.carry_invite(true, true) == :carry
    assert Aveline.SignIn.Rules.carry_invite(true, false) == :drop
    assert Aveline.SignIn.Rules.carry_invite(false, true) == :drop
  end
end
