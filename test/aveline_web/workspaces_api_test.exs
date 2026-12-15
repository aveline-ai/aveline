defmodule AvelineWeb.WorkspacesApiTest do
  @moduledoc """
  Workspaces (docs/api.md): making one makes its creator its owner; the
  reader's workspaces ride on /papi/me and the shell; and the workspace
  door answers a signed-out reader, a non-member and a slug that names
  nothing with the same bytes, for pages and for JSON.
  """
  use AvelineWeb.ConnCase, async: false

  # A refused creation logs its policy.
  @moduletag :capture_log

  alias Aveline.Repo
  import Ecto.Query, only: [from: 2]

  alias Aveline.Workspaces.{Membership, Workspace}

  setup do
    Aveline.Limiter.reset()
    :ok
  end

  defp create(browser, params), do: post(browser, "/papi/workspaces", params)

  describe "POST /papi/workspaces" do
    test "makes the workspace and its creator its owner" do
      owner = signed_in(build_conn(), "her@example.com")

      assert %{
               "ok" => true,
               "workspace" => %{"slug" => "acme-launch", "name" => "Acme Launch", "role" => "owner", "id" => id}
             } =
               owner |> create(%{"name" => "Acme Launch"}) |> json_response(200)

      workspace = Repo.get!(Workspace, id)
      user_id = workspace.created_by
      assert %Membership{role: "owner"} = Repo.get_by!(Membership, workspace_id: id, user_id: user_id)

      me = owner |> get("/papi/me") |> json_response(200)
      assert [%{"slug" => "acme-launch", "role" => "owner"}] = me["user"]["workspaces"]
      assert owner |> get("/") |> html_response(200) |> meta("me") =~ ~s("slug":"acme-launch")
    end

    test "a taken slug is refused, any case" do
      owner = signed_in(build_conn(), "her@example.com")
      owner |> create(%{"name" => "Acme"}) |> json_response(200)

      assert %{"error" => %{"code" => "slug_taken"}} = owner |> create(%{"name" => "ACME"}) |> json_response(409)

      assert %{"error" => %{"code" => "slug_taken"}} =
               owner |> create(%{"name" => "x", "slug" => "Acme"}) |> json_response(409)

      assert Repo.aggregate(Workspace, :count) == 1
    end

    test "a bad name or slug is refused with a sentence" do
      owner = signed_in(build_conn(), "her@example.com")

      assert %{"error" => %{"message" => "Give the workspace a name"}} =
               owner |> create(%{"name" => " "}) |> json_response(422)

      assert %{"error" => %{"code" => "validation_failed"}} =
               owner |> create(%{"name" => "x", "slug" => "-x"}) |> json_response(422)
    end

    test "a stranger makes nothing" do
      assert %{"error" => %{"code" => "signed_out"}} =
               build_conn() |> with_csrf() |> create(%{"name" => "Acme"}) |> json_response(401)

      assert Repo.aggregate(Workspace, :count) == 0
    end

    test "an account makes at most 20 workspaces" do
      owner = signed_in(build_conn(), "her@example.com")
      user_id = Repo.get_by!(Aveline.Accounts.User, email: "her@example.com").id

      for n <- 1..20 do
        Repo.insert!(%Workspace{slug: "made-#{n}", name: "Made #{n}", created_by: user_id})
      end

      assert %{"error" => %{"code" => "workspace_cap", "message" => message}} =
               owner |> create(%{"name" => "One more"}) |> json_response(422)

      assert message =~ "20 workspaces"
      assert Repo.aggregate(Workspace, :count) == 20
    end

    test "an account makes at most 5 workspaces an hour" do
      owner = signed_in(build_conn(), "her@example.com")
      for n <- 1..5, do: owner |> create(%{"name" => "Quick #{n}"}) |> json_response(200)

      assert %{"error" => %{"code" => "rate_limited"}} = owner |> create(%{"name" => "Quick 6"}) |> json_response(429)
      assert Repo.aggregate(Workspace, :count) == 5

      # another account is not held up by this one
      other = signed_in(build_conn(), "him@example.com")
      assert %{"ok" => true} = other |> create(%{"name" => "His"}) |> json_response(200)
    end

    test "a slug never changes once given" do
      owner = signed_in(build_conn(), "her@example.com")
      %{"workspace" => %{"id" => id}} = owner |> create(%{"name" => "Acme"}) |> json_response(200)

      assert_raise Postgrex.Error, ~r/a workspace slug never changes/, fn ->
        Repo.update_all(from(w in Workspace, where: w.id == ^id), set: [slug: "other"])
      end
    end
  end

  describe "the workspace door" do
    setup do
      owner = signed_in(build_conn(), "owner@example.com")
      owner |> create(%{"name" => "Acme"}) |> json_response(200)
      outsider = signed_in(build_conn(), "outsider@example.com")
      %{owner: owner, outsider: outsider}
    end

    test "a member enters the page and the JSON", %{owner: owner} do
      page = get(owner, "/w/acme")
      html = html_response(page, 200)
      assert html =~ "<title>Acme · Chat</title>"
      assert meta(html, "robots") == "noindex"

      assert %{"workspace" => %{"slug" => "acme", "role" => "owner"}} =
               owner |> get("/papi/workspaces/acme") |> json_response(200)

      assert owner |> get("/w/acme/docs/queries") |> html_response(200) =~ "<title>Acme · Queries</title>"
      assert owner |> get("/w/acme/anything/below") |> html_response(200) =~ "<title>Aveline</title>"
    end

    defp answer(conn),
      do:
        {conn.status, conn.resp_body, get_resp_header(conn, "content-type"), get_resp_header(conn, "cache-control"),
         Map.keys(conn.resp_cookies)}

    test "pages: a non-member's answer is byte-equal to a slug that names nothing", %{outsider: outsider} do
      for path <- ["/w/acme", "/w/acme/t/1"] do
        hidden = outsider |> get(path) |> answer()
        missing = outsider |> get(String.replace(path, "acme", "no-such-thing")) |> answer()
        assert hidden == missing
        assert elem(hidden, 0) == 404
        assert outsider |> get("/somewhere/else") |> answer() == hidden
      end
    end

    test "pages: a signed-out reader's answer is byte-equal to a slug that names nothing" do
      stranger = build_conn()
      hidden = stranger |> get("/w/acme") |> answer()
      assert hidden == build_conn() |> get("/w/no-such-thing") |> answer()
      assert hidden == build_conn() |> get("/w/Not_A_Slug") |> answer()
      refute elem(hidden, 1) =~ "Acme"
      assert elem(hidden, 1) =~ "<title>Not found · Aveline</title>"
      refute elem(hidden, 1) =~ "csrf-token"
    end

    test "JSON: a non-member, a stranger, a missing slug and an unknown path answer the same bytes", %{
      outsider: outsider
    } do
      expected = build_conn() |> get("/papi/nothing/here") |> answer()
      assert elem(expected, 0) == 404

      for conn <- [outsider, build_conn()],
          path <- ["/papi/workspaces/acme", "/papi/workspaces/no-such-thing", "/papi/workspaces/acme/threads"] do
        assert conn |> get(path) |> answer() == expected, path
      end
    end

    test "JSON: a write from a stranger with no CSRF token is the unknown answer, never a 403", %{outsider: outsider} do
      expected = build_conn() |> get("/papi/nothing") |> answer()

      for conn <- [outsider, build_conn()] do
        response = conn |> csrf_checked() |> delete_req_header("x-csrf-token") |> post("/papi/workspaces/acme", %{})
        assert answer(response) == expected
      end
    end

    test "the agents' API without a key is the unknown answer" do
      expected = build_conn() |> get("/papi/nothing") |> answer()
      assert build_conn() |> get("/api/workspaces/acme/agent/whoami") |> answer() == expected
    end
  end
end
