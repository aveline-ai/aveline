defmodule AvelineWeb.Workshop.DocsCountsTest do
  @moduledoc """
  A docs list's counts (docs/api.md, "Counts"), held to what the lists
  themselves show: `count` is how many rows every page together has,
  `total` how many there are with no tag and no search. And the lists held
  to what their tags ask (docs/api.md, "Filtering by tags"). Past a page,
  with a search, on a view, and never a deleted doc, an old version or
  another workspace's.
  """
  use AvelineWeb.WorkshopCase, async: false

  @tags ~w(area:api area:web area:ops status:open status:done decision runbook unused)

  defp tag!(who, slug),
    do: person_post(who, "/doc-tags", %{"slug" => slug, "description" => "About #{slug}."}) |> ok!()

  # Docs written straight into the table: more than a page of them, and a
  # writer's day does not matter here.
  defp docs!(workspace_id, agent_id, docs) do
    for {{title, tags, opts}, i} <- Enum.with_index(docs) do
      Repo.query!(
        "INSERT INTO docs (id, workspace_id, base_id, version, superseded, slug, title, body, tags, why, actor_kind, " <>
          "actor_agent, inserted_at, deleted_at) " <>
          "SELECT nextval('docs_id_seq'), $1::text::uuid, currval('docs_id_seq'), 1, $2, $3, $4, $5, $6, 'w', 'deployer', $7, " <>
          "now() AT TIME ZONE 'UTC' - make_interval(hours => $8), " <>
          "CASE WHEN $9 THEN now() AT TIME ZONE 'UTC' END",
        [
          workspace_id,
          Keyword.get(opts, :old, false),
          "doc-#{i}",
          title,
          Keyword.get(opts, :body, "words"),
          tags,
          agent_id,
          i,
          Keyword.get(opts, :deleted, false)
        ]
      )
    end
  end

  defp seed(owner) do
    for t <- @tags, do: tag!(owner, t)

    docs =
      for i <- 1..120 do
        tags =
          [Enum.at(["area:api", "area:web", "area:ops", nil], rem(i, 4))] ++
            [Enum.at(["status:open", "status:done", nil], rem(i, 3))] ++
            [if(rem(i, 5) < 3, do: "decision")] ++ [if(rem(i, 7) == 0, do: "runbook")]

        {"Doc #{i}", Enum.reject(tags, &is_nil/1), body: if(rem(i, 2) == 0, do: "a cache of tiles", else: "a queue")}
      end

    hidden = [
      {"Gone", ["area:api", "decision", "status:open"], deleted: true, body: "a cache of tiles"},
      {"Older", ["area:api", "decision", "status:open"], old: true, body: "a cache of tiles"}
    ]

    docs!(workspace_id(), deployer_id(), docs ++ hidden)

    # Another workspace with the same tags and words: none of it counts.
    n = System.unique_integer([:positive])
    host = account(nil)
    new = %Aveline.Workspaces.NewWorkspace{name: "Other #{n}", slug: "other-#{n}"}
    {:ok, place} = Aveline.Workspaces.Store.create(new, host.id, DateTime.utc_now())

    {:ok, %{agent: agent}} =
      Aveline.Agents.mint_deployer(Aveline.Chat.Scope.from_place(place), nil, DateTime.utc_now())

    docs!(place.id, agent.id, for(_ <- 1..9, do: {"Theirs", ["area:api", "decision"], body: "a cache of tiles"}))
  end

  # Every row of a list, page after page.
  defp walk(owner, query, page \\ "") do
    # A minute's searches are few; this asks more than a person would.
    Aveline.Limiter.reset()
    Aveline.Chat.Limiter.reset()
    answer = person_get(owner, "/docs?" <> query <> page) |> ok!()
    next = if String.contains?(query, "view="), do: "&offset=", else: "&before="
    rest = if answer["more"], do: walk(owner, query, next <> answer["more"]), else: []
    Enum.map(answer["docs"], & &1["slug"]) ++ rest
  end

  defp query(parts, on), do: Enum.join(parts ++ if(on == [], do: [], else: ["tag=" <> Enum.join(on, ",")]), "&")

  defp counted(owner, parts, on), do: person_get(owner, "/docs?" <> query(parts ++ ["counts=1"], on)) |> ok!()

  defp holds(owner, parts, on) do
    answer = counted(owner, parts, on)
    where = inspect({parts, on})
    assert answer["count"] == length(walk(owner, query(parts, on))), where
    assert answer["total"] == length(walk(owner, query(Enum.reject(parts, &String.starts_with?(&1, "q=")), []))), where

    answer
  end

  test "every count is the rows its list shows, past a page, whatever tags are on" do
    owner = account("owner")
    seed(owner)

    for on <- [
          [],
          ["decision"],
          ["status:open"],
          ["decision", "status:open"],
          ["area:web", "status:done", "decision"],
          ["area:web", "runbook"],
          ["unused"],
          ["unused", "area:api"]
        ] do
      holds(owner, [], on)
    end

    # In numbers: 120 docs and the orientation; every page has at most 50.
    answer = counted(owner, [], [])
    assert {answer["total"], answer["count"]} == {121, 121}
    assert answer["more"]
    refute Map.has_key?(answer, "tag_counts")

    # An agent's list counts the same.
    assert (agent_get("/docs?counts=1&tag=decision") |> ok!())["count"] == 72
  end

  test "on a view: its own docs are the total, a tag on top narrows them" do
    owner = account("owner")
    seed(owner)

    for {name, tags, days} <- [{"Web", ["area:web"], nil}, {"Lately", [], 2}, {"Web lately", ["area:web"], 2}] do
      view =
        (person_post(owner, "/doc-views", %{"name" => name, "tags" => tags, "edited_days" => days}) |> ok!())["view"]

      for on <- [[], ["decision"], ["status:open", "decision"]],
          q <- [[], ["q=cache"]],
          do: holds(owner, ["view=" <> view["slug"]] ++ q, on)
    end

    # A view's list without counts=1 still says its count, and no more.
    plain = person_get(owner, "/docs?view=web&tag=decision") |> ok!()
    assert plain["count"] == counted(owner, ["view=web"], ["decision"])["count"]
    refute Map.has_key?(plain, "total")
  end

  test "with a search: every doc it matches, past the best twenty it shows" do
    owner = account("owner")
    seed(owner)

    # 60 docs say "cache", in the words of this fixture.
    answer = counted(owner, ["q=cache"], [])
    assert {answer["total"], answer["count"], length(answer["docs"])} == {121, 60, 20}
    assert answer["matched"] == "all"

    on = counted(owner, ["q=cache"], ["area:api", "decision"])
    assert on["count"] == Enum.count(1..120, &(rem(&1, 4) == 0 and rem(&1, 5) < 3))
    assert on["total"] == 121

    # Any word, when no doc has every one; a word still being typed; none at all.
    any = counted(owner, ["q=cache%20zebra"], [])
    assert {any["matched"], any["count"]} == {"any", 60}
    assert counted(owner, ["q=cac", "prefix=1"], [])["count"] == 60
    assert counted(owner, ["q=the"], [])["count"] == 0
  end

  # Every word or any word is chosen for the tags that are on.
  test "a search of several words says only what its own list holds" do
    owner = account("owner")
    for t <- ~w(area:api area:web), do: tag!(owner, t)

    docs!(workspace_id(), deployer_id(), [
      {"One", ["area:api"], body: "kettle lantern"},
      {"Two", ["area:web"], body: "kettle"},
      {"Three", ["area:web"], body: "lantern"}
    ])

    # Every word finds one; under area:web no doc has both, so any word: two.
    assert %{"matched" => "all", "count" => 1} = counted(owner, ["q=kettle%20lantern"], [])
    assert %{"matched" => "any", "count" => 2} = counted(owner, ["q=kettle%20lantern"], ["area:web"])

    for q <- ["kettle%20lantern", "kettle", "kettle%20zebra"],
        on <- [[], ["area:api"], ["area:web"]],
        do: holds(owner, ["q=" <> q], on)
  end

  test "a tag named twice is on once" do
    owner = account("owner")
    seed(owner)
    once = counted(owner, [], ["area:api"])
    twice = counted(owner, [], ["area:api", "area:api"])
    assert Map.delete(twice, "docs") == Map.delete(once, "docs")
  end

  test "a view's docs name the view they are the docs of, as it is now" do
    owner = account("owner")
    seed(owner)
    person_post(owner, "/doc-views", %{"name" => "Web", "tags" => ["area:web"]}) |> ok!()
    person_post(owner, "/doc-views/web", %{"tags" => ["area:ops"]}) |> ok!()

    answer = person_get(owner, "/docs?view=web") |> ok!()
    assert %{"slug" => "web", "tags" => ["area:ops"], "edited_days" => nil} = answer["view"]
    assert Enum.all?(answer["docs"], &("area:ops" in &1["tags"]))
    refute Map.has_key?(person_get(owner, "/docs") |> ok!(), "view")
  end

  # The rule, said again plainly: any of a scope's tags, every scope and
  # every tag without one.
  defp answers?(tags, asked) do
    Enum.all?(asked, fn tag ->
      case String.split(tag, ":") do
        [_] -> tag in tags
        [scope, _] -> Enum.any?(asked, &(String.starts_with?(&1, scope <> ":") and &1 in tags))
      end
    end)
  end

  defp seeded do
    for i <- 0..119, into: %{} do
      j = i + 1

      {"doc-#{i}",
       %{
         tags:
           Enum.reject(
             [
               Enum.at(["area:api", "area:web", "area:ops", nil], rem(j, 4)),
               Enum.at(["status:open", "status:done", nil], rem(j, 3))
             ] ++
               [if(rem(j, 5) < 3, do: "decision"), if(rem(j, 7) == 0, do: "runbook")],
             &is_nil/1
           ),
         cache: rem(j, 2) == 0,
         hours: i
       }}
    end
  end

  test "any of a scope's, all of the rest: random tags, on every doc, a search and a view, list and counts" do
    owner = account("owner")
    seed(owner)
    docs = seeded()

    views =
      for {name, tags, days} <- [
            {"None", [], nil},
            {"Two", ["status:open", "status:done"], nil},
            {"Mixed", ~w(area:api area:web decision), 3}
          ] do
        (person_post(owner, "/doc-views", %{"name" => name, "tags" => tags, "edited_days" => days}) |> ok!())["view"]
      end

    :rand.seed(:exsss, {1, 2, ExUnit.configuration()[:seed]})

    for _ <- 1..60 do
      on = Enum.take_random(@tags, :rand.uniform(6) - 1)
      view = Enum.random([nil | views])
      q? = :rand.uniform(3) == 1

      shown = fn rule ->
        for {slug, d} <- docs,
            view == nil or
              (answers?(d.tags, view["tags"]) and (view["edited_days"] == nil or d.hours < 24 * view["edited_days"])),
            rule.(d.tags, on),
            not q? or d.cache,
            into: MapSet.new(),
            do: slug
      end

      expected = shown.(&answers?/2)
      parts = if(view, do: ["view=" <> view["slug"]], else: []) ++ if(q?, do: ["q=cache"], else: [])
      where = inspect({parts, on})
      answer = counted(owner, parts, on)
      listed = walk(owner, query(parts, on))

      # A search of every doc shows its best twenty.
      if q? and view == nil,
        do:
          assert(
            MapSet.subset?(MapSet.new(listed), expected) and length(listed) == min(20, MapSet.size(expected)),
            where
          ),
        else: assert(MapSet.new(listed -- ["orientation"]) == expected, where)

      orientation = if on == [] and not q? and (view == nil or view["tags"] == []), do: 1, else: 0
      assert answer["count"] == MapSet.size(expected) + orientation, where

      # Asked for all at once, as before, two of a scope found nothing:
      # those answers alone are others now.
      before = shown.(fn tags, on -> Enum.all?(on, &(&1 in tags)) end)
      scopes = for t <- on, String.contains?(t, ":"), do: hd(String.split(t, ":"))
      assert if(scopes == Enum.uniq(scopes), do: before == expected, else: before == MapSet.new()), where
    end
  end

  test "a view of two of a scope: its count, its board and what is added on top" do
    owner = account("owner")
    seed(owner)

    person_post(owner, "/doc-views", %{
      "name" => "Moving",
      "tags" => ["status:open", "status:done"],
      "group_by" => "status",
      "layout" => "board"
    })
    |> ok!()

    assert [%{"count" => 80, "tags" => ["status:open", "status:done"]}] =
             (person_get(owner, "/doc-views") |> ok!())["views"]

    columns = fn query ->
      (person_get(owner, "/docs-board?view=moving" <> query) |> ok!())["columns"] |> Map.new(&{&1["tag"], &1["count"]})
    end

    assert columns.("") == %{"status:open" => 40, "status:done" => 40, "none" => 0}
    assert columns.("&tag=status:open") == %{"status:open" => 40, "status:done" => 0, "none" => 0}
    assert columns.("&tag=area:api,area:web") == %{"status:open" => 20, "status:done" => 20, "none" => 0}

    # Added of its own scope, it narrows; another scope's two, any of them.
    assert holds(owner, ["view=moving"], ["status:open"])["count"] == 40
    assert holds(owner, ["view=moving"], ["area:api", "area:web"])["count"] == 40
    assert holds(owner, ["view=moving"], ["unused"])["count"] == 0

    # An agent's `tag=` reads the same.
    assert (agent_get("/docs?counts=1&tag=status:open,status:done,decision") |> ok!())["count"] == 48
  end

  # Another's write lands between the board's count and its columns.
  test "a column sent whole counts what it sends, whatever is written while it is read" do
    owner = account("owner")
    seed(owner)
    person_post(owner, "/doc-views", %{"name" => "Moving", "tags" => ["status:open"], "group_by" => "status"}) |> ok!()

    column = fn rows ->
      (person_get(owner, "/docs-board?view=moving" <> rows) |> ok!())["columns"]
      |> Enum.find(&(&1["tag"] == "status:open"))
    end

    assert %{"count" => 40, "more" => nil, "docs" => [%{"slug" => slug} | _]} = column.("&rows=status:open:70")
    me = self()

    :telemetry.attach(
      "write-between",
      [:aveline, :repo, :query],
      fn _, _, %{query: sql}, _ ->
        if self() == me and String.starts_with?(sql, "SELECT coalesce(s.x, 'none')"),
          do: Repo.query!("UPDATE docs SET deleted_at = now() WHERE slug = $1 AND NOT superseded", [slug])
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach("write-between") end)
    assert %{"count" => 39, "more" => nil, "docs" => docs} = column.("&rows=status:open:70")
    assert length(docs) == 39 and slug not in Enum.map(docs, & &1["slug"])
    # One with more to ask for says the count there was.
    assert %{"count" => 39, "more" => "20"} = column.("")
  end

  # What a tally asks of the database fails here, whatever it is: its
  # savepoint's statement is heard, and the transaction broken behind it.
  test "a tally that fails leaves the docs and the views standing, without counts" do
    owner = account("owner")
    seed(owner)
    person_post(owner, "/doc-views", %{"name" => "Web", "tags" => ["area:web"]}) |> ok!()
    me = self()

    :telemetry.attach(
      "break-tallies",
      [:aveline, :repo, :query],
      fn _, _, %{query: sql}, _ ->
        if self() == me and String.starts_with?(sql, "SAVEPOINT tally"), do: Repo.query("SELECT 1/0", [])
      end,
      nil
    )

    on_exit(fn -> :telemetry.detach("break-tallies") end)

    for {path, n} <- [
          {"/docs?counts=1", 51},
          {"/docs?counts=1&tag=decision", 50},
          {"/docs?counts=1&q=cache", 20},
          {"/docs?counts=1&view=web", 30},
          {"/docs?counts=1&view=web&q=queue", 30}
        ] do
      answer = person_get(owner, path) |> ok!()
      assert length(answer["docs"]) == n, path
      refute Enum.any?(~w(count total), &Map.has_key?(answer, &1)), path
    end

    views = person_get(owner, "/doc-views") |> ok!()
    assert [%{"slug" => "web"} = web] = views["views"]
    refute Map.has_key?(web, "count") or Map.has_key?(views, "total")

    :telemetry.detach("break-tallies")
    assert (person_get(owner, "/docs?counts=1") |> ok!())["count"] == 121
  end

  test "no count unless asked" do
    owner = account("owner")

    for path <- ["/docs", "/docs?tag=decision", "/docs?q=cache"] do
      answer = person_get(owner, path) |> ok!()
      refute Enum.any?(~w(count total), &Map.has_key?(answer, &1)), path
    end
  end

  test "the views say how many docs each shows, and how many there are" do
    owner = account("owner")
    seed(owner)

    for {name, tags, days} <- [{"Web", ["area:web"], nil}, {"Lately", [], 2}, {"None", ["unused"], nil}],
        do: person_post(owner, "/doc-views", %{"name" => name, "tags" => tags, "edited_days" => days}) |> ok!()

    answer = person_get(owner, "/doc-views") |> ok!()
    assert answer["total"] == 121

    for view <- answer["views"],
        do: assert(view["count"] == length(walk(owner, "view=" <> view["slug"])), view["slug"])

    assert Enum.map(answer["views"], & &1["count"]) == [30, 49, 0]
  end

  test "the orientation is a doc like any other once a tag it carries is on" do
    owner = account("owner")
    tag!(owner, "runbook")
    o = (person_get(owner, "/docs/orientation") |> ok!())["doc"]

    person_post(owner, "/docs/orientation", %{"base" => o["version"], "tags" => ["runbook"], "why" => "w"}) |> ok!()

    assert walk(owner, "tag=runbook") == ["orientation"]
    assert counted(owner, [], ["runbook"])["count"] == 1
    assert walk(owner, "") == ["orientation"]
  end
end
