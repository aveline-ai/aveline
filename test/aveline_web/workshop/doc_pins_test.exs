defmodule AvelineWeb.Workshop.DocPinsTest do
  @moduledoc """
  A person's own pinned docs and views (docs/api.md, "Pins of docs and
  views"): theirs alone, in the order they were pinned, with the first
  page of any list of docs and with the views; said to their own lobby
  alone; never a word of them to an agent or to anybody else; gone with
  the view, unseen with the doc until it is brought back.
  """
  use AvelineWeb.WorkshopCase, async: false

  import Phoenix.ChannelTest, except: [push: 3]

  alias Aveline.Docs.{PinRules, Pins}

  @member_only ["/docs/a/pin", "/docs/a/unpin", "/doc-views/v/pin", "/doc-views/v/unpin"]

  # Docs a to e, the newest last made, and two views.
  setup do
    owner = account("owner")

    for title <- ~w(A B C D E),
        do: person_post(owner, "/docs", %{"title" => title, "body" => "b", "why" => "w"}) |> ok!()

    for name <- ~w(V W), do: person_post(owner, "/doc-views", %{"name" => name}) |> ok!()
    %{owner: owner, member: account("member")}
  end

  defp press(user, path), do: person_post(user, path, %{})
  defp pins(user, query \\ ""), do: person_get(user, "/docs" <> query) |> ok!() |> Map.get("pins")
  defp slugs(nil), do: nil
  defp slugs(docs), do: Enum.map(docs, & &1["slug"])
  defp view_pins(user), do: person_get(user, "/doc-views") |> ok!() |> Map.fetch!("pins")

  defp elsewhere(user) do
    slug = "other-#{System.unique_integer([:positive])}"
    new = %Aveline.Workspaces.NewWorkspace{name: slug, slug: slug}
    {:ok, place} = Aveline.Workspaces.Store.create(new, user.id, DateTime.utc_now())
    Aveline.Chat.Scope.from_place(place)
  end

  test "a doc pinned comes with the first page of any list, in the order pinned, a row like the list's", ctx do
    rows = person_get(ctx.owner, "/docs") |> ok!() |> Map.fetch!("docs")
    for slug <- ~w(c a e), do: press(ctx.owner, "/docs/#{slug}/pin") |> ok!()

    assert slugs(pins(ctx.owner)) == ~w(c a e)
    assert hd(pins(ctx.owner)) == Enum.find(rows, &(&1["slug"] == "c"))

    for query <- ["?counts=1", "?q=A", "?view=v", "?tag="],
        do: assert(slugs(pins(ctx.owner, query)) == ~w(c a e), query)

    # The rows themselves are today's, the pinned among them; a later page,
    # and a column's, says nothing of pins.
    assert person_get(ctx.owner, "/docs") |> ok!() |> Map.fetch!("docs") == rows
    assert pins(ctx.owner, "?before=#{hd(rows)["at_ms"]}_1") == nil
    assert pins(ctx.owner, "?view=v&offset=1") == nil
  end

  test "twice is once and keeps its place; unpinned and pinned again, it is last", ctx do
    for slug <- ~w(a b a), do: press(ctx.owner, "/docs/#{slug}/pin") |> ok!()
    assert slugs(pins(ctx.owner)) == ~w(a b)

    assert %{"kind" => "doc", "slug" => "a", "pinned" => false, "doc" => nil} =
             press(ctx.owner, "/docs/a/unpin") |> ok!()

    press(ctx.owner, "/docs/a/unpin") |> ok!()
    assert slugs(pins(ctx.owner)) == ~w(b)

    assert %{"pinned" => true, "doc" => %{"slug" => "a", "title" => "A", "summary" => nil}} =
             press(ctx.owner, "/docs/a/pin") |> ok!()

    assert slugs(pins(ctx.owner)) == ~w(b a)
  end

  test "a doc edited keeps its place and is as it is now; its pin is on every version of it", ctx do
    for slug <- ~w(a b), do: press(ctx.owner, "/docs/#{slug}/pin") |> ok!()

    person_post(ctx.member, "/docs/b", %{"base" => 1, "title" => "B two", "why" => "w"}) |> ok!()
    person_post(ctx.member, "/docs/a", %{"base" => 1, "title" => "A two", "why" => "w"}) |> ok!()

    assert Enum.map(pins(ctx.owner), &{&1["slug"], &1["title"], &1["version"]}) == [
             {"a", "A two", 2},
             {"b", "B two", 2}
           ]

    for path <- ["/docs/a", "/docs/a?v=1", "/docs/a/history"],
        do: assert((person_get(ctx.owner, path) |> ok!())["doc"]["pinned"] == true, path)

    assert (person_get(ctx.owner, "/docs/c") |> ok!())["doc"]["pinned"] == false
  end

  test "a doc deleted: its pin is unseen and does not count, and is back in its place with it", ctx do
    for slug <- ~w(a b c), do: press(ctx.owner, "/docs/#{slug}/pin") |> ok!()
    person_post(ctx.member, "/docs/b/delete", %{"why" => "w"}) |> ok!()
    assert slugs(pins(ctx.owner)) == ~w(a c)

    said = fn ->
      for path <- ["", "?v=1", "/history"], do: (person_get(ctx.owner, "/docs/b" <> path) |> ok!())["doc"]["pinned"]
    end

    assert said.() == [false, false, false]

    assert {409, "deleted"} = press(ctx.member, "/docs/b/pin") |> refused()
    person_post(ctx.member, "/docs/b/undelete", %{"why" => "w"}) |> ok!()
    assert slugs(pins(ctx.owner)) == ~w(a b c)
    assert said.() == [true, true, true]

    # Unpinned while it is deleted, it is not back with it.
    person_post(ctx.member, "/docs/b/delete", %{"why" => "w"}) |> ok!()
    press(ctx.owner, "/docs/b/unpin") |> ok!()
    person_post(ctx.member, "/docs/b/undelete", %{"why" => "w"}) |> ok!()
    assert slugs(pins(ctx.owner)) == ~w(a c)
  end

  test "views: in the order pinned; one changed keeps its pin; one deleted takes it along", ctx do
    for slug <- ~w(w v w), do: press(ctx.owner, "/doc-views/#{slug}/pin") |> ok!()
    assert view_pins(ctx.owner) == ~w(w v)
    assert person_get(ctx.owner, "/doc-views") |> ok!() |> Map.fetch!("views") |> slugs() == ~w(v w)

    person_post(ctx.member, "/doc-views/w", %{"name" => "W two"}) |> ok!()
    assert view_pins(ctx.owner) == ~w(w v)

    person_post(ctx.member, "/doc-views/w/delete", %{}) |> ok!()
    assert view_pins(ctx.owner) == ~w(v)

    assert Repo.query!("SELECT count(*) FROM view_pins WHERE workspace_id = $1::text::uuid", [workspace_id()]).rows == [
             [1]
           ]

    # One made again at the same address is another view.
    person_post(ctx.member, "/doc-views", %{"name" => "W"}) |> ok!()
    assert view_pins(ctx.owner) == ~w(v)

    press(ctx.owner, "/doc-views/v/unpin") |> ok!()
    press(ctx.owner, "/doc-views/v/unpin") |> ok!()
    assert view_pins(ctx.owner) == []
  end

  test "theirs alone: somebody else's answers are the same, byte for byte, whatever is pinned", ctx do
    paths = ["/docs", "/docs?q=A", "/docs?view=v", "/docs/a", "/docs/a/history", "/doc-views", "/docs-board?view=v"]
    read = fn -> for p <- paths, do: person_get(ctx.member, p) |> Map.fetch!(:resp_body) end
    before = read.()

    press(ctx.owner, "/docs/a/pin") |> ok!()
    press(ctx.owner, "/doc-views/v/pin") |> ok!()
    assert read.() == before
    assert pins(ctx.member) == [] and view_pins(ctx.member) == []

    press(ctx.member, "/docs/b/pin") |> ok!()
    assert slugs(pins(ctx.owner)) == ~w(a)
  end

  test "an agent is told nothing of pins and has no door to them", ctx do
    Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [ctx.member.id])
    {:ok, %{token: builder}} = mint_builder("Bo")

    paths = [
      "/docs",
      "/docs?counts=1",
      "/docs?q=A",
      "/docs?view=v",
      "/docs/a",
      "/docs/a/history",
      "/doc-views",
      "/orientation"
    ]

    for key <- [token(), builder] do
      read = fn -> for p <- paths, do: agent_get(p, key) |> Map.fetch!(:resp_body) end
      before = read.()
      for who <- [ctx.owner, ctx.member], path <- ["/docs/a/pin", "/doc-views/v/pin"], do: press(who, path) |> ok!()
      assert read.() == before
      refute Enum.any?(before, &(&1 =~ ~s("pins") or &1 =~ ~s("pinned")))

      for path <- @member_only, do: assert(agent_post(path, %{}, key).status == 404, path)
      for who <- [ctx.owner, ctx.member], path <- ["/docs/a/unpin", "/doc-views/v/unpin"], do: press(who, path) |> ok!()
    end
  end

  test "another workspace's doc or view is a 404, and neither is pinned there", ctx do
    other = elsewhere(ctx.owner)
    theirs = "/papi/workspaces/#{other.slug}"
    ctx.owner |> signed_in() |> post(theirs <> "/docs", %{"title" => "Theirs", "body" => "b", "why" => "w"}) |> ok!()
    ctx.owner |> signed_in() |> post(theirs <> "/doc-views", %{"name" => "Their view"}) |> ok!()

    for path <- ["/docs/theirs/pin", "/docs/theirs/unpin", "/doc-views/their-view/pin", "/doc-views/their-view/unpin"],
        do: assert(press(ctx.owner, path).status == 404, path)

    # The same person's pins in the other workspace are that one's.
    ctx.owner |> signed_in() |> post(theirs <> "/docs/theirs/pin", %{}) |> ok!()
    assert pins(ctx.owner) == []
    assert [%{slug: "theirs"}] = Pins.docs(other, ctx.owner.id)
  end

  test "a guest and an account with no role are told nothing; a slug that names nothing is a 404", ctx do
    plain = account()

    for path <- @member_only do
      assert unknown_answer(fn -> guest() |> post("/papi/workshop" <> path, %{}) end) == {:unknown, 404}
      assert unknown_answer(fn -> plain |> signed_in() |> post("/papi/workshop" <> path, %{}) end) == {:unknown, 404}
    end

    for path <- ["/docs/nope/pin", "/docs/No!/pin", "/doc-views/nope/pin", "/doc-views/No!/unpin"],
        do: assert(press(ctx.member, path).status == 404, path)
  end

  test "thirty of each at most, said plainly; one more of what is pinned already is no press", ctx do
    max = PinRules.max_pins()

    Repo.query!(
      "INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, why, actor_kind, inserted_at) " <>
        "SELECT nextval('docs_id_seq'), $1::text::uuid, currval('docs_id_seq'), 1, 'd' || g, 'D' || g, 'b', 'w', 'library', now() " <>
        "FROM generate_series(1, $2) g",
      [workspace_id(), max]
    )

    for g <- 1..max, do: press(ctx.owner, "/docs/d#{g}/pin") |> ok!()

    assert %{"error" => %{"code" => "pins_full", "message" => "You can pin 30 docs at most: unpin one first."}} =
             press(ctx.owner, "/docs/a/pin") |> json_response(409)

    press(ctx.owner, "/docs/d1/pin") |> ok!()
    assert length(pins(ctx.owner)) == max

    # Views have their own thirty; a deleted doc's pin leaves its room.
    press(ctx.owner, "/doc-views/v/pin") |> ok!()
    person_post(ctx.member, "/docs/d2/delete", %{"why" => "w"}) |> ok!()
    press(ctx.owner, "/docs/a/pin") |> ok!()
  end

  test "said to the person's own lobby alone, with the doc's row; nobody else's hears a word", ctx do
    {:ok, _, _} = user_socket(ctx.owner.id) |> subscribe_and_join(AvelineWeb.WorkspaceChannel, lobby_topic())
    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())

    press(ctx.owner, "/docs/a/pin") |> ok!()
    assert_push "doc_pinned", %{"kind" => "doc", "slug" => "a", "pinned" => true, "doc" => %{"title" => "A"}}, 1000
    press(ctx.owner, "/doc-views/v/pin") |> ok!()
    assert_push "doc_pinned", %{"kind" => "view", "slug" => "v", "pinned" => true, "doc" => nil}, 1000
    press(ctx.owner, "/docs/a/unpin") |> ok!()
    assert_push "doc_pinned", %{"kind" => "doc", "slug" => "a", "pinned" => false, "doc" => nil}, 1000
    refute_receive %Phoenix.Socket.Broadcast{}, 200

    press(ctx.member, "/docs/b/pin") |> ok!()
    refute_push "doc_pinned", _, 200

    # A doc written says nothing of who pinned it.
    press(ctx.owner, "/docs/c/pin") |> ok!()
    person_post(ctx.member, "/docs/c", %{"base" => 1, "body" => "b2", "why" => "w"}) |> ok!()
    assert_receive %Phoenix.Socket.Broadcast{event: "activity", payload: payload}, 1000
    refute inspect(payload) =~ "pin"
  end

  test "a person gone, or the workspace: their pins with them", ctx do
    press(ctx.member, "/docs/a/pin") |> ok!()
    press(ctx.owner, "/docs/a/pin") |> ok!()
    press(ctx.owner, "/doc-views/v/pin") |> ok!()
    left = fn -> Repo.query!("SELECT (SELECT count(*) FROM doc_pins), (SELECT count(*) FROM view_pins)", []).rows end
    assert left.() == [[2, 1]]

    Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [ctx.member.id])
    assert left.() == [[1, 1]]
    Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [workspace_id()])
    assert left.() == [[0, 0]]
  end
end
