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
end
