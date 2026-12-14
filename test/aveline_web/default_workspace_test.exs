defmodule AvelineWeb.DefaultWorkspaceTest do
  @moduledoc """
  A person's default workspace (docs/api.md, "The default workspace"):
  `POST /papi/me/default-workspace {slug}` sets it (only to a workspace
  they hold a role in now; any other slug is the unknown answer) and
  `{slug: null}` clears it; a fresh load of `/` opens it while they still
  hold a role there, and shows the list otherwise. It is the person's
  own: nobody else's arrival moves.
  """
  use AvelineWeb.ChatCase, async: false

  setup do
    Aveline.Limiter.reset()
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "main")
    side = workspace(owner, "side")
    member!(ws, member, "member")
    theirs = workspace(account("oth"), "theirs")
    %{owner: owner, member: member, ws: ws, side: side, theirs: theirs}
  end

  defp set(user, slug), do: post(signed_in(user), "/papi/me/default-workspace", %{"slug" => slug})
  defp defaults(%{"workspaces" => places}), do: for(%{"default" => true, "slug" => slug} <- places, do: slug)
  defp home(user), do: signed_in(user) |> get("/")
  defp bytes(conn), do: {conn.status, conn.resp_body}

  test "a member sets one, changes it and clears it; the answer is their workspaces", ctx do
    assert %{"workspaces" => places} = set(ctx.owner, ctx.ws.slug) |> ok!()
    assert length(places) == 2
    assert defaults(%{"workspaces" => places}) == [ctx.ws.slug]

    assert set(ctx.owner, ctx.side.slug) |> ok!() |> defaults() == [ctx.side.slug]
    assert signed_in(ctx.owner) |> get("/papi/me") |> ok!() |> Map.fetch!("user") |> defaults() == [ctx.side.slug]
    assert set(ctx.owner, nil) |> ok!() |> defaults() == []

    # A member (no owner) has one as well, and it is theirs alone.
    assert set(ctx.member, ctx.ws.slug) |> ok!() |> defaults() == [ctx.ws.slug]
    assert signed_in(ctx.owner) |> get("/papi/me") |> ok!() |> Map.fetch!("user") |> defaults() == []
  end

  test "a workspace they are not in, one that names nothing and a shape that names nothing: one answer", ctx do
    assert set(ctx.owner, ctx.ws.slug) |> ok!() |> defaults() == [ctx.ws.slug]
    unknown = unknown_body()

    for {what, body} <- [
          {"someone else's workspace", %{"slug" => ctx.theirs.slug}},
          {"no such workspace", %{"slug" => "no-such-workspace"}},
          {"not a slug", %{"slug" => "Not A Slug"}},
          {"a workspace's id", %{"slug" => ctx.theirs.id}},
          {"no slug", %{}},
          {"a number", %{"slug" => 7}}
        ] do
      conn = post(signed_in(ctx.owner), "/papi/me/default-workspace", body)
      assert bytes(conn) == unknown, what
      assert get_resp_header(conn, "content-type") == ["application/json; charset=utf-8"], what
    end

    # Nothing moved.
    assert signed_in(ctx.owner) |> get("/papi/me") |> ok!() |> Map.fetch!("user") |> defaults() == [ctx.ws.slug]
  end

  test "signed out: log in first; without the page's token: forged; neither writes", ctx do
    assert post(guest(), "/papi/me/default-workspace", %{"slug" => ctx.ws.slug}) |> refused() == {401, "signed_out"}

    forged =
      signed_in(ctx.owner)
      |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
      |> post("/papi/me/default-workspace", %{"slug" => ctx.ws.slug})

    assert refused(forged) == {403, "csrf"}
    assert Repo.query!("SELECT count(*) FROM users WHERE default_workspace_id IS NOT NULL", []).rows == [[0]]
  end

  test "thirty changes a minute", ctx do
    results = for _ <- 1..31, do: set(ctx.owner, nil)
    assert Enum.take(results, 30) |> Enum.all?(&(&1.status == 200))
    assert List.last(results) |> refused() == {429, "rate_limited"}
  end

  describe "arrival at /" do
    test "a fresh load opens the default; with none, and signed out, the page is as it was", ctx do
      assert html_response(home(ctx.owner), 200) =~ ~s(<meta name="me")
      assert html_response(get(guest(), "/"), 200) =~ ~s(<meta name="me")

      set(ctx.owner, ctx.ws.slug) |> ok!()
      conn = home(ctx.owner)
      assert redirected_to(conn, 302) == "/w/" <> ctx.ws.slug
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]

      # The shell says which is the default (and still never the email).
      page = signed_in(ctx.owner) |> get("/new") |> html_response(200)
      assert page =~ ~s(&quot;default&quot;:true)
      refute page =~ ctx.owner.email

      # Only `/`: every other address is itself.
      assert signed_in(ctx.owner) |> get("/new") |> html_response(200)
      assert signed_in(ctx.owner) |> get("/w/" <> ctx.side.slug) |> html_response(200)

      # Theirs alone: the member's arrival is the list.
      assert html_response(home(ctx.member), 200)

      set(ctx.owner, nil) |> ok!()
      assert html_response(home(ctx.owner), 200)
    end

    test "a removed member's stale default is ignored: the list, no error, and no word of the workspace", ctx do
      set(ctx.member, ctx.ws.slug) |> ok!()
      assert redirected_to(home(ctx.member), 302) == "/w/" <> ctx.ws.slug

      unmember!(ctx.ws, ctx.member)
      page = html_response(home(ctx.member), 200)
      refute page =~ ctx.ws.slug
      assert signed_in(ctx.member) |> get("/papi/me") |> ok!() |> Map.fetch!("user") |> Map.fetch!("workspaces") == []

      # Back in: it applies again (the column never moved).
      member!(ctx.ws, ctx.member, "member")
      assert redirected_to(home(ctx.member), 302) == "/w/" <> ctx.ws.slug
    end

    test "a deleted workspace's default stops applying: soft-deleted, then gone", ctx do
      set(ctx.owner, ctx.ws.slug) |> ok!()
      Repo.query!("UPDATE workspaces SET deleted_at = now() WHERE id = $1::text::uuid", [ctx.ws.id])
      assert html_response(home(ctx.owner), 200)

      Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [ctx.ws.id])

      assert Repo.query!("SELECT default_workspace_id FROM users WHERE id = $1::text::uuid", [ctx.owner.id]).rows == [
               [nil]
             ]

      assert html_response(home(ctx.owner), 200)
    end
  end
end
