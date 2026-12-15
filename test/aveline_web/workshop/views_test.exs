defmodule AvelineWeb.Workshop.ViewsTest do
  @moduledoc """
  Ported from the Workshop's `Workshop.Web.ViewsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). Dropped: nothing; raw view rows carry `workspace_id` and an agent row.

  Saved views and the board (docs/workshop.md, "Views"): every caller at
  every door; a view's filter, window, order and grouping; the board's
  columns (a tag of the scope each, in the tags' order, then none), their
  counts and paging; the cap on views.
  """
  use AvelineWeb.WorkshopCase, async: false

  @api "/papi/workshop"

  defp tag!(who, slug),
    do: person_post(who, "/doc-tags", %{"slug" => slug, "description" => "About #{slug}."}) |> ok!()

  defp doc!(who, title, tags),
    do:
      person_post(who, "/docs", %{"title" => title, "body" => "b", "tags" => tags, "why" => "w"})
      |> ok!()

  defp seed(owner) do
    for t <- ~w(status:todo status:doing status:done area:ci), do: tag!(owner, t)
    for i <- 1..23, do: doc!(owner, "Todo #{i}", ["status:todo", "area:ci"])
    doc!(owner, "Done one", ["status:done", "area:ci"])
    doc!(owner, "Loose", ["area:ci"])
    doc!(owner, "Elsewhere", [])
  end

  test "nobody without a role reaches a door: the unknown answer" do
    plain = account(nil)
    owner = account("owner")

    for conn <- [guest(), signed_in(plain), signed_in(owner, viewing: true)] do
      for path <- ["/doc-views", "/docs-board?view=x", "/docs?view=x"] do
        assert unknown_answer(fn ->
                 conn
                 |> Phoenix.ConnTest.recycle()
                 |> Phoenix.ConnTest.dispatch(@endpoint, :get, @api <> path, nil)
               end) == {:unknown, 404},
               path
      end

      for path <- ["/doc-views", "/doc-views/x", "/doc-views/x/delete"] do
        assert unknown_answer(fn ->
                 conn |> Phoenix.ConnTest.recycle() |> post(@api <> path, %{"name" => "x"})
               end) ==
                 {:unknown, 404},
               path
      end
    end
  end

  test "people and both agents make, change and delete views; the board groups by the scope" do
    owner = account("owner")
    member = account("member")
    seed(owner)

    view =
      person_post(member, "/doc-views", %{
        "name" => "Work board",
        "tags" => ["area:ci"],
        "group_by" => "status",
        "layout" => "board"
      })
      |> ok!()
      |> Map.fetch!("view")

    assert %{
             "slug" => "work-board",
             "group_by" => "status",
             "layout" => "board",
             "sort" => "recent"
           } = view

    board = person_get(owner, "/docs-board?view=work-board") |> ok!()

    assert Enum.map(board["columns"], &{&1["tag"], &1["count"], length(&1["docs"])}) ==
             [
               {"status:doing", 0, 0},
               {"status:done", 1, 1},
               {"status:todo", 23, 20},
               {"none", 1, 1}
             ]

    todo = Enum.find(board["columns"], &(&1["tag"] == "status:todo"))
    assert todo["more"] == "20"

    # Positions put the columns in the work's order: todo, doing, then done;
    # a tag with none goes after, by name. A builder sets one too.
    member = account("member")

    assert %{"tag" => %{"position" => 1}} =
             person_post(owner, "/doc-tags/status:todo", %{"position" => 1}) |> ok!()

    _ = person_post(member, "/doc-tags/status:doing", %{"position" => 2}) |> ok!()
    _ = agent_post("/doc-tags/status:done", %{"position" => 3}) |> ok!()
    board = person_get(owner, "/docs-board?view=work-board") |> ok!()

    assert Enum.map(board["columns"], & &1["tag"]) == [
             "status:todo",
             "status:doing",
             "status:done",
             "none"
           ]

    # The tag list too: by scope, then position, then name.
    tags = person_get(owner, "/doc-tags") |> ok!()

    assert Enum.map(tags["tags"], & &1["slug"]) == [
             "area:ci",
             "status:todo",
             "status:doing",
             "status:done"
           ]

    # Left out: kept. Null: back to by name. Out of range or not a number: refused.
    _ = person_post(owner, "/doc-tags/status:todo", %{"description" => "Not started."}) |> ok!()

    todo =
      Enum.find((person_get(owner, "/doc-tags") |> ok!())["tags"], &(&1["slug"] == "status:todo"))

    assert todo["position"] == 1

    for bad <- [1000, -1, "2", 1.5],
        do:
          assert(
            {422, "validation_failed"} =
              person_post(owner, "/doc-tags/status:todo", %{"position" => bad}) |> refused()
          )

    assert %{"tag" => %{"position" => nil}} =
             person_post(owner, "/doc-tags/status:done", %{"position" => nil}) |> ok!()

    board = person_get(owner, "/docs-board?view=work-board") |> ok!()

    assert Enum.map(board["columns"], & &1["tag"]) == [
             "status:todo",
             "status:doing",
             "status:done",
             "none"
           ]

    # None left: by name again.
    for t <- ~w(status:todo status:doing),
        do: person_post(owner, "/doc-tags/#{t}", %{"position" => nil}) |> ok!()

    board = person_get(owner, "/docs-board?view=work-board") |> ok!()

    assert Enum.map(board["columns"], & &1["tag"]) == [
             "status:doing",
             "status:done",
             "status:todo",
             "none"
           ]

    page = person_get(owner, "/docs?view=work-board&column=status:todo&offset=20") |> ok!()
    assert length(page["docs"]) == 3 and page["count"] == 23

    # Agents: the note; a title order; a builder edits, the deployer deletes.
    b =
      (fn ->
         m = account("member")
         Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [m.id])
         {:ok, %{token: t}} = mint_builder_compat("Bo", true)
         t
       end).()

    edited = agent_post("/doc-views/work-board", %{"sort" => "title"}, b) |> ok!()
    assert edited["view"]["sort"] == "title" and edited["view"]["by"] == "Bo's agent"
    assert edited["note"] == Aveline.Docs.Rules.note()

    titles =
      agent_get("/docs?view=work-board&column=status:todo")
      |> ok!()
      |> Map.fetch!("docs")
      |> Enum.map(& &1["title"])

    assert Enum.take(titles, 3) == ["Todo 1", "Todo 10", "Todo 11"]

    assert agent_post("/doc-views/work-board/delete", %{}) |> ok!()
    assert {404, _} = person_get(owner, "/docs-board?view=work-board") |> refused()
  end

  test "oldest is recent backwards, ties too, in a list and a column, page by page; all docs stay newest first" do
    owner = account("owner")
    seed(owner)

    # More than a page of the list.
    Repo.query!(
      "INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, tags, why, actor_kind, inserted_at) " <>
        "SELECT nextval('docs_id_seq'), d.workspace_id, currval('docs_id_seq'), 1, 'old-' || g, 'Old ' || g, 'b', " <>
        "'{area:ci,status:done}', 'w', 'library', d.inserted_at FROM docs d, generate_series(1, 40) g WHERE d.slug = 'loose'",
      []
    )

    # Changed in four moments: ties in each.
    Repo.query!(
      "UPDATE docs SET inserted_at = date_trunc('day', inserted_at) - make_interval(days => (id % 4)::int)",
      []
    )

    read = fn path -> person_get(owner, path) |> ok!() end

    pages = fn path ->
      Stream.unfold("0", fn
        nil -> nil
        from -> (page = read.("#{path}&offset=#{from}")) && {Enum.map(page["docs"], & &1["slug"]), page["more"]}
      end)
      |> Enum.to_list()
    end

    view = %{"name" => "Work", "tags" => ["area:ci"], "group_by" => "status", "layout" => "board"}
    before = read.("/docs")["docs"]
    person_post(owner, "/doc-views", view) |> ok!()
    recent = pages.("/docs?view=work")
    todo = pages.("/docs?view=work&column=status:todo")
    assert person_post(owner, "/doc-views/work", %{"sort" => "oldest"}) |> ok!() |> get_in(["view", "sort"]) == "oldest"

    assert [_, _ | _] = oldest = pages.("/docs?view=work")
    assert Enum.concat(oldest) == recent |> Enum.concat() |> Enum.reverse()
    assert length(Enum.concat(oldest)) == 65

    # A board's column, then its next page.
    all = todo |> Enum.concat() |> Enum.reverse()
    {first, rest} = Enum.split(all, 20)
    assert pages.("/docs?view=work&column=status:todo") == [all]
    assert read.("/docs?view=work&column=status:todo&offset=20")["docs"] |> Enum.map(& &1["slug"]) == rest
    column = read.("/docs-board?view=work")["columns"] |> Enum.find(&(&1["tag"] == "status:todo"))
    assert {Enum.map(column["docs"], & &1["slug"]), column["more"]} == {first, "20"}

    # A change puts a doc last.
    assert person_post(owner, "/docs/#{hd(first)}/move", %{"from" => "status:todo", "to" => "status:done"}) |> ok!()
    done = read.("/docs-board?view=work")["columns"] |> Enum.find(&(&1["tag"] == "status:done"))
    assert done["count"] == 42 and done["more"] == "20"
    assert pages.("/docs?view=work&column=status:done") |> Enum.concat() |> List.last() == hd(first)

    moved = hd(first)
    assert [_, ^moved | _] = read.("/docs")["docs"] |> Enum.map(& &1["slug"])
    assert Enum.map(before, & &1["slug"]) |> hd() == "orientation"
  end

  defp many!(n, tags) do
    Repo.query!(
      "INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, tags, why, actor_kind, inserted_at) " <>
        "SELECT nextval('docs_id_seq'), d.workspace_id, currval('docs_id_seq'), 1, 'm' || currval('docs_id_seq'), " <>
        "'M ' || md5(g::text), 'b', $2, 'w', 'library', d.inserted_at - make_interval(hours => g) " <>
        "FROM docs d, generate_series(1, $1) g WHERE d.orientation AND NOT d.superseded",
      [n, tags]
    )
  end

  test "a board is read as far as asked: each column from its top, whatever was written since, and no further than may be" do
    owner = account("owner")
    for t <- ~w(status:todo status:doing), do: tag!(owner, t)
    read = fn path -> person_get(owner, path) |> ok!() end
    read.("/docs")
    many!(130, ["status:todo"])
    many!(30, ["status:doing"])
    person_post(owner, "/doc-views", %{"name" => "Work", "group_by" => "status", "layout" => "board"}) |> ok!()

    column = fn rows, tag ->
      c = read.("/docs-board?view=work#{rows}")["columns"] |> Enum.find(&(&1["tag"] == tag))
      {Enum.map(c["docs"], & &1["slug"]), c["more"], c["count"]}
    end

    whole = fn tag ->
      for offset <- [0, 50, 100, 150],
          d <- read.("/docs?view=work&column=#{tag}&offset=#{offset}")["docs"],
          do: d["slug"]
    end

    # One above what is shown, one under it and one in it: made, gone, and
    # written again; by each order.
    writes = [
      "UPDATE docs SET inserted_at = inserted_at + interval '9 days', title = 'A' WHERE slug = $1",
      "UPDATE docs SET inserted_at = inserted_at - interval '99 days', title = 'z' WHERE slug = $1",
      "UPDATE docs SET tags = '{status:doing}' WHERE slug = $1",
      "UPDATE docs SET deleted_at = inserted_at WHERE slug = $1"
    ]

    for sort <- ~w(recent oldest title), write <- writes, at <- [3, 45, 90] do
      Repo.query!("UPDATE doc_views SET sort = $1", [sort])
      Repo.query!(write, [Enum.at(whole.("status:todo"), at)])
      all = whole.("status:todo")
      assert column.("&rows=status:todo:70", "status:todo") == {Enum.take(all, 70), "70", length(all)}
      assert {first, "20", _} = column.("&rows=status:todo:70", "status:doing")
      assert length(first) == 20
    end

    all = whole.("status:todo")
    assert column.("&rows=status:todo:#{length(all)}", "status:todo") == {all, nil, length(all)}
    assert column.("&rows=status:todo:#{length(all) - 1}", "status:todo") |> elem(1) == "#{length(all) - 1}"
    assert column.("&rows=status:todo:5,gone:70", "status:todo") |> elem(1) == "20"
    many!(200, ["status:todo"])
    assert {shown, "220", _} = column.("&rows=status:todo:9999", "status:todo")
    assert length(shown) == 220

    # And all the columns no further than 1,000 past their first pages.
    for i <- 1..6, do: tag!(owner, "big:t#{i}") && many!(230, ["big:t#{i}"])
    person_post(owner, "/doc-views/work", %{"group_by" => "big"}) |> ok!()
    rows = Enum.map_join(1..6, ",", &"big:t#{&1}:220")
    lengths = read.("/docs-board?view=work&rows=#{rows}")["columns"] |> Enum.map(&length(&1["docs"]))
    assert lengths == [220, 220, 220, 220, 220, 20, 20]
  end

  test "a view's rules: a board needs a scope; tags must exist; edited within 1 to 365 days" do
    owner = account("owner")
    tag!(owner, "status:todo")

    assert {422, _} =
             person_post(owner, "/doc-views", %{"name" => "B", "layout" => "board"}) |> refused()

    assert {422, _} =
             person_post(owner, "/doc-views", %{"name" => "T", "tags" => ["nope"]}) |> refused()

    assert {422, _} =
             person_post(owner, "/doc-views", %{"name" => "E", "edited_days" => 0}) |> refused()

    assert {422, _} = person_post(owner, "/doc-views", %{"name" => "a\tb"}) |> refused()

    assert {422, _} =
             person_post(owner, "/doc-views", %{"name" => "G", "group_by" => "Status!"})
             |> refused()

    recent = person_post(owner, "/doc-views", %{"name" => "Recent", "edited_days" => 7}) |> ok!()
    assert recent["view"]["edited_days"] == 7

    assert person_post(owner, "/doc-views", %{"name" => "Recent"})
           |> ok!()
           |> get_in(["view", "slug"]) == "recent-2"

    Repo.query!("UPDATE docs SET inserted_at = inserted_at - interval '30 days'", [])
    _ = person_post(owner, "/docs", %{"title" => "Fresh", "body" => "b", "why" => "w"}) |> ok!()

    assert person_get(owner, "/docs?view=recent")
           |> ok!()
           |> Map.fetch!("docs")
           |> Enum.map(& &1["title"]) == ["Fresh"]

    assert {422, _} = person_get(owner, "/docs?view=recent&column=none") |> refused()
  end

  test "at most 50 views" do
    owner = account("owner")

    Repo.query!(
      "INSERT INTO doc_views (workspace_id, slug, name, updated_kind, updated_agent, inserted_at, updated_at) " <>
        "SELECT $1::text::uuid, 'v' || g, 'V' || g, 'deployer', $2, now(), now() FROM generate_series(1, 50) g",
      [workspace_id(), deployer_id()]
    )

    assert {409, "views_full"} =
             person_post(owner, "/doc-views", %{"name" => "One more"}) |> refused()

    assert length(person_get(owner, "/doc-views") |> ok!() |> Map.fetch!("views")) == 50
  end

  test "a board shows at most 50 tag columns, says how many there are, and its counts match the columns" do
    owner = account("owner")
    # Made in the store: past the doors' minute of tag writes.
    for i <- 1..53,
        do:
          {:ok, _} =
            DStore.create_tag(
              "step:s#{String.pad_leading(to_string(i), 2, "0")}",
              "A step.",
              "grey",
              owner.id
            )

    for i <- 1..3, do: doc!(owner, "In s01 #{i}", ["step:s01"])
    doc!(owner, "In s52", ["step:s52"])
    doc!(owner, "No step", [])

    _ =
      person_post(owner, "/doc-views", %{
        "name" => "Steps",
        "group_by" => "step",
        "layout" => "board"
      })
      |> ok!()

    board = person_get(owner, "/docs-board?view=steps") |> ok!()
    assert board["tags_in_scope"] == 53
    assert length(board["columns"]) == 51
    assert List.last(board["columns"])["tag"] == "none"
    refute Enum.any?(board["columns"], &(&1["tag"] == "step:s52"))

    # Each column's count is what paging that column alone finds.
    for c <- board["columns"] do
      page = person_get(owner, "/docs?view=steps&column=#{c["tag"]}") |> ok!()
      assert c["count"] == page["count"], c["tag"]
    end

    assert Enum.find(board["columns"], &(&1["tag"] == "step:s01"))["count"] == 3
    # none: the doc with no step.
    assert List.last(board["columns"])["count"] == 1
  end
end
