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

    for tag <- @tags do
      assert Map.get(answer["tag_counts"], tag, 0) == length(walk(owner, query(parts, with_tag(on, tag)))),
             "#{tag} on #{where}"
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
    both = fn area, i -> rem(i, 2) == 0 and rem(i, 4) == area and rem(i, 5) < 3 end
    assert on["count"] == Enum.count(1..120, &both.(0, &1))
    assert on["tag_counts"]["area:ops"] == Enum.count(1..120, &both.(2, &1))
    assert on["tag_counts"]["area:api"] == on["count"]

    # Any word, when no doc has every one; a word still being typed; none at all.
    any = counted(owner, ["q=cache%20zebra"], [])
    assert {any["matched"], any["count"]} == {"any", 60}
    assert counted(owner, ["q=cac", "prefix=1"], [])["count"] == 60
    assert %{"count" => 0, "tag_counts" => tags} = counted(owner, ["q=the"], [])
    assert tags == %{}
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
