defmodule AvelineWeb.OperatorLinkTest do
  @moduledoc """
  An instance with no mail (docs/identity.md, "No mail"): its operator
  prints a one-time link (`Aveline.Release.sign_in_link/2`). It obeys
  SIGNUP unless told `create: true`, lives fifteen minutes, is spent by the
  page's POST like any mailed link, and only once.
  """
  use AvelineWeb.ConnCase, async: false

  import ExUnit.CaptureIO

  alias Aveline.Accounts.User
  alias Aveline.Repo

  defp printed_token(output) do
    [_, token] = Regex.run(~r{/login/([A-Za-z0-9_-]+)}, output)
    token
  end

  test "prints a link that signs in the browser that opens it and presses Log in" do
    output = capture_io(fn -> assert Aveline.Release.sign_in_link("Op@Example.com", write: true) == :ok end)
    token = printed_token(output)

    assert build_conn() |> get("/login/#{token}") |> html_response(200) |> meta("login") =~ ~s("state":"confirm")

    browser = with_csrf(build_conn())

    assert %{"ok" => true, "new" => true} =
             browser |> post("/papi/auth/link", %{"token" => token}) |> json_response(200)

    assert %{"ok" => false} =
             with_csrf(build_conn()) |> post("/papi/auth/link", %{"token" => token}) |> json_response(422)
  end

  test "closed: no link for an unknown address, unless create: true" do
    with_signup(:closed)

    output =
      capture_io(fn ->
        assert Aveline.Release.sign_in_link("new@example.com", write: true) == {:error, :signup_closed}
      end)

    refute output =~ "/login/"

    output =
      capture_io(fn -> assert Aveline.Release.sign_in_link("new@example.com", create: true, write: true) == :ok end)

    token = printed_token(output)
    with_csrf(build_conn()) |> post("/papi/auth/link", %{"token" => token}) |> json_response(200)
    assert Repo.get_by!(User, email: "new@example.com")
  end

  test "closed: an existing account gets its link" do
    Repo.insert!(%User{email: "her@example.com", username: "her"})
    with_signup(:closed)
    assert capture_io(fn -> Aveline.Release.sign_in_link("her@example.com", write: true) end) =~ "/login/"
  end

  test "a dry run prints no link and writes no row" do
    output = capture_io(fn -> assert Aveline.Release.sign_in_link("op@example.com") == :ok end)
    assert output =~ "dry run"
    refute output =~ "/login/"
    assert Repo.aggregate(Aveline.SignIn.LoginToken, :count) == 0
  end

  test "not an address: nothing printed but the refusal" do
    assert capture_io(fn -> Aveline.Release.sign_in_link("nobody") end) =~ "doesn't look like"
  end
end
