defmodule AvelineWeb.Workshop.DocsCountsTest do
  @moduledoc """
  A docs list's counts (docs/api.md, "Counts"), held to what the lists
  themselves show: `count` is how many rows every page together has, and a
  tag's count how many there would be with that tag picked (in the place of
  another of its scope). Past a page, with a search, on a view, and never
  a deleted doc, an old version or another workspace's.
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

  defp scope_of(tag), do: if(String.contains?(tag, ":"), do: hd(String.split(tag, ":")))

  # The product's rule, said again: a tag picked takes the place of
  # another of its scope; the others stay.
  defp with_tag(on, tag),
    do: Enum.uniq(Enum.reject(on, &(scope_of(&1) && scope_of(&1) == scope_of(tag))) ++ [tag])

  defp query(parts, on), do: Enum.join(parts ++ if(on == [], do: [], else: ["tag=" <> Enum.join(on, ",")]), "&")

  defp counted(owner, parts, on), do: person_get(owner, "/docs?" <> query(parts ++ ["counts=1"], on)) |> ok!()

  defp holds(owner, parts, on) do
    answer = counted(owner, parts, on)
    where = inspect({parts, on})
    assert answer["count"] == length(walk(owner, query(parts, on))), where
    assert answer["total"] == length(walk(owner, query(Enum.reject(parts, &String.starts_with?(&1, "q=")), []))), where

    # A search has no tag counts (a tag can change whether every word or
    # any word is asked for); where one is said, it is what its list holds.
    searched? = Enum.any?(parts, &String.starts_with?(&1, "q="))
    assert Map.has_key?(answer, "tag_counts") == not searched?, where

    for tag <- @tags, counts = answer["tag_counts"] do
      assert Map.get(counts, tag, 0) == length(walk(owner, query(parts, with_tag(on, tag)))), "#{tag} on #{where}"
    end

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
    assert answer["tag_counts"]["decision"] == 72
    refute Map.has_key?(answer["tag_counts"], "unused")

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

    # Another tag of the view's own scope would leave nothing: no doc has both.
    assert counted(owner, ["view=web"], [])["tag_counts"] |> Map.keys() |> Enum.filter(&(scope_of(&1) == "area")) ==
             ["area:web"]

    # A view's list without counts=1 still says its count, and no more.
    plain = person_get(owner, "/docs?view=web&tag=decision") |> ok!()
    assert plain["count"] == counted(owner, ["view=web"], ["decision"])["count"]
    refute Map.has_key?(plain, "total") or Map.has_key?(plain, "tag_counts")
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

  # Every word or any word is chosen for the tags that are on, so what a
  # tag would leave is not a part of what is listed, either way.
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
    assert twice["tag_counts"]["area:web"] == 30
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
      refute Enum.any?(~w(count total tag_counts), &Map.has_key?(answer, &1)), path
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
      refute Enum.any?(~w(count total tag_counts), &Map.has_key?(answer, &1)), path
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
