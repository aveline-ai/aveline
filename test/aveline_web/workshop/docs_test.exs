defmodule AvelineWeb.Workshop.DocsTest do
  @moduledoc """
  Ported from the Workshop's `Workshop.Web.DocsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). Dropped: nothing dropped; the builder's `by` is matched for v2's added `agent_key_id` and `for`, raw rows carry `workspace_id` and an agent row, and N3 calls `Aveline.Docs.create_json/3` with v2's agent struct.

  Docs' doors (docs/workshop.md, "Docs"): every caller (a guest, an
  account with no role, a read-only view, a member, an owner, a builder's
  token, the deployer's token) at every door; versions with a why;
  `base` and 409 `changed`; exact-text edits; restore; delete and
  undelete, never the orientation; tags, one per scope, unknown refused.
  """
  use AvelineWeb.WorkshopCase, async: false

  @api "/papi/workshop"

  defp builder do
    member = account("member")
    Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
    {:ok, %{token: token}} = mint_builder_compat("Bo", true)
    token
  end

  defp new_doc(who, fields) do
    body =
      Map.merge(%{"title" => "Deploys", "body" => "Run the gate.", "why" => "A start."}, fields)

    case who do
      {:agent, token} -> agent_post("/docs", body, token)
      user -> person_post(user, "/docs", body)
    end
  end

  test "nobody without a role reaches a door: the unknown answer" do
    plain = account(nil)
    owner = account("owner")
    _ = new_doc(owner, %{}) |> ok!()

    gets = ["/docs", "/docs/deploys", "/docs/deploys/history", "/doc-tags"]

    posts = [
      "/docs",
      "/docs/deploys",
      "/docs/deploys/edit",
      "/docs/deploys/restore",
      "/docs/deploys/move",
      "/docs/deploys/delete",
      "/docs/deploys/undelete",
      "/doc-tags",
      "/doc-tags/x",
      "/doc-tags/x/delete"
    ]

    for conn <- [guest(), signed_in(plain), signed_in(owner, viewing: true)] do
      for path <- gets do
        assert unknown_answer(fn ->
                 conn
                 |> Phoenix.ConnTest.recycle()
                 |> Phoenix.ConnTest.dispatch(@endpoint, :get, @api <> path, nil)
               end) == {:unknown, 404},
               path
      end

      for path <- posts do
        assert unknown_answer(fn ->
                 conn |> Phoenix.ConnTest.recycle() |> post(@api <> path, %{"why" => "x"})
               end) == {:unknown, 404},
               path
      end
    end

    # The orientation door is the agents' alone.
    assert unknown_answer(fn -> person_get(owner, "/orientation") end) == {:unknown, 404}
  end

  test "a member, an owner, a builder and the deployer all read and write; each version says who and why" do
    member = account("member")
    owner = account("owner")
    b = builder()

    doc = new_doc(member, %{"summary" => "How we ship."}) |> ok!() |> Map.fetch!("doc")

    assert %{"slug" => "deploys", "version" => 1, "why" => "A start.", "orientation" => false} =
             doc

    assert doc["by"]["kind"] == "user"
    refute Map.has_key?(person_get(member, "/docs/deploys") |> ok!(), "note")

    saved =
      person_post(owner, "/docs/deploys", %{
        "base" => 1,
        "body" => "Run bin/gate.",
        "why" => "The command."
      })
      |> ok!()

    assert saved["doc"]["version"] == 2

    edited =
      agent_post(
        "/docs/deploys/edit",
        %{
          "base" => 2,
          "why" => "Say the flag.",
          "edits" => [%{"replace" => "bin/gate", "with" => "bin/gate --tip"}]
        },
        b
      )
      |> ok!()

    assert edited["doc"]["body"] == "Run bin/gate --tip."

    assert %{
             "kind" => "builder",
             "name" => "Bo's agent",
             "role_at_write" => nil,
             "for" => %{"name" => "Bo"}
           } = edited["doc"]["by"]

    # v2: the agent's key row is named, and its id is the builder's.
    assert edited["doc"]["by"]["agent_key_id"] == edited["doc"]["by"]["id"]

    assert edited["note"] == Aveline.Docs.Rules.note()

    restored =
      agent_post("/docs/deploys/restore", %{"version" => 1, "why" => "Back to the first words."})
      |> ok!()

    assert restored["doc"]["version"] == 4
    assert restored["doc"]["body"] == "Run the gate."
    assert restored["doc"]["by"]["kind"] == "deployer"

    # Every version opens; history is newest first with the why.
    old = agent_get("/docs/deploys?v=2", b) |> ok!()
    assert old["doc"]["version"] == 2 and old["doc"]["latest"] == 4
    assert old["note"] == Aveline.Docs.Rules.note()

    history = person_get(member, "/docs/deploys/history") |> ok!()
    assert Enum.map(history["versions"], & &1["version"]) == [4, 3, 2, 1]

    assert Enum.map(history["versions"], & &1["why"]) ==
             ["Back to the first words.", "Say the flag.", "The command.", "A start."]

    # The list: the orientation pinned first, then the docs.
    list = person_get(owner, "/docs") |> ok!()

    assert [%{"orientation" => true, "slug" => "orientation"}, %{"slug" => "deploys"}] =
             list["docs"]

    assert agent_get("/orientation") |> ok!() |> get_in(["doc", "orientation"])
    assert agent_get("/orientation") |> ok!() |> Map.fetch!("note") == Aveline.Docs.Rules.note()
  end

  test "a why is required of everyone; base is checked; an edit must match exactly once" do
    owner = account("owner")
    _ = new_doc(owner, %{"body" => "a b a"}) |> ok!()

    assert {422, _} = new_doc(owner, %{"title" => "Other", "why" => ""}) |> refused()
    assert {422, _} = agent_post("/docs", %{"title" => "Other", "body" => "x"}) |> refused()

    assert {422, _} =
             person_post(owner, "/docs/deploys", %{"base" => 1, "body" => "y"}) |> refused()

    conn = person_post(owner, "/docs/deploys", %{"base" => 1, "body" => "c", "why" => "w"})
    assert ok!(conn)["doc"]["version"] == 2

    stale = person_post(owner, "/docs/deploys", %{"base" => 1, "body" => "d", "why" => "w"})
    assert {409, "changed"} = refused(stale)
    assert Jason.decode!(stale.resp_body)["error"]["current"] == 2

    _ =
      person_post(owner, "/docs/deploys", %{"base" => 2, "body" => "a b a", "why" => "w"})
      |> ok!()

    twice =
      agent_post("/docs/deploys/edit", %{
        "base" => 3,
        "why" => "w",
        "edits" => [%{"replace" => "a", "with" => "z"}]
      })

    assert {422, _} = refused(twice)
    assert Jason.decode!(twice.resp_body)["error"]["message"] =~ "2 times"

    none =
      agent_post("/docs/deploys/edit", %{
        "base" => 3,
        "why" => "w",
        "edits" => [%{"replace" => "q", "with" => "z"}]
      })

    assert Jason.decode!(none.resp_body)["error"]["message"] =~ "0 times"
  end

  test "delete and undelete are versions; the orientation is never deleted; a deleted doc refuses saves" do
    owner = account("owner")
    _ = new_doc(owner, %{}) |> ok!()

    deleted = person_post(owner, "/docs/deploys/delete", %{"why" => "Old."}) |> ok!()
    assert deleted["doc"]["deleted"] and deleted["doc"]["version"] == 2

    assert {409, "unchanged"} =
             person_post(owner, "/docs/deploys/delete", %{"why" => "x"}) |> refused()

    assert {409, "deleted"} =
             person_post(owner, "/docs/deploys", %{"base" => 2, "body" => "x", "why" => "w"})
             |> refused()

    assert person_get(owner, "/docs") |> ok!() |> Map.fetch!("docs") |> Enum.map(& &1["slug"]) ==
             ["orientation"]

    # The slug stays the doc's while deleted: a new doc takes another.
    assert new_doc(owner, %{}) |> ok!() |> get_in(["doc", "slug"]) == "deploys-2"

    back = agent_post("/docs/deploys/undelete", %{"why" => "Still used."}) |> ok!()
    refute back["doc"]["deleted"]

    _ = person_get(owner, "/docs") |> ok!()

    for door <- [
          fn -> person_post(owner, "/docs/orientation/delete", %{"why" => "x"}) end,
          fn -> agent_post("/docs/orientation/delete", %{"why" => "x"}) end
        ] do
      assert {409, "orientation"} = refused(door.())
    end

    # The orientation is edited like any doc.
    o = agent_get("/orientation") |> ok!() |> Map.fetch!("doc")

    assert person_post(owner, "/docs/orientation", %{
             "base" => o["version"],
             "body" => "Ours.",
             "why" => "Our words."
           })
           |> ok!()
           |> get_in(["doc", "body"]) == "Ours."
  end

  test "tags: known only, one per scope; a rename changes current versions and leaves old ones" do
    owner = account("owner")

    assert {422, _} = new_doc(owner, %{"tags" => ["ops"]}) |> refused()

    for {slug, colour} <- [{"ops", "blue"}, {"area:ci", "green"}, {"area:db", "amber"}] do
      assert person_post(owner, "/doc-tags", %{
               "slug" => slug,
               "description" => "About " <> slug,
               "color" => colour
             })
             |> ok!()
             |> get_in(["tag", "slug"]) == slug
    end

    assert {422, _} = person_post(owner, "/doc-tags", %{"slug" => "x"}) |> refused()

    assert {409, "taken"} =
             agent_post("/doc-tags", %{"slug" => "ops", "description" => "d"}) |> refused()

    assert {422, _} = new_doc(owner, %{"tags" => ["area:ci", "area:db"]}) |> refused()

    _ = new_doc(owner, %{"tags" => ["ops", "area:ci"]}) |> ok!()
    _ = person_post(owner, "/docs/deploys", %{"base" => 1, "body" => "v2", "why" => "w"}) |> ok!()

    assert person_get(owner, "/docs?tag=area:ci")
           |> ok!()
           |> Map.fetch!("docs")
           |> Enum.map(& &1["slug"]) ==
             ["deploys"]

    renamed =
      agent_post("/doc-tags/ops", %{"slug" => "operations"}, builder()) |> ok!()

    assert renamed["tag"]["slug"] == "operations"

    assert person_get(owner, "/docs/deploys") |> ok!() |> get_in(["doc", "tags"]) == [
             "operations",
             "area:ci"
           ]

    assert person_get(owner, "/docs/deploys?v=1") |> ok!() |> get_in(["doc", "tags"]) == [
             "ops",
             "area:ci"
           ]

    _ = person_post(owner, "/doc-tags/area:ci/delete") |> ok!()

    assert person_get(owner, "/docs/deploys") |> ok!() |> get_in(["doc", "tags"]) == [
             "operations"
           ]

    tags = agent_get("/doc-tags") |> ok!()
    assert Enum.map(tags["tags"], & &1["slug"]) |> Enum.sort() == ["area:db", "operations"]
    assert tags["note"] == Aveline.Docs.Rules.note()
  end

  test "search, and a write says on the lobby that a newer version exists" do
    owner = account("owner")
    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
    _ = new_doc(owner, %{"title" => "Rollbacks", "body" => "Revert the machine."}) |> ok!()
    _ = new_doc(owner, %{"title" => "Mail", "body" => "Postmark."}) |> ok!()

    assert person_get(owner, "/docs?q=machine")
           |> ok!()
           |> Map.fetch!("docs")
           |> Enum.map(& &1["slug"]) ==
             ["rollbacks"]

    assert_receive %Phoenix.Socket.Broadcast{
      event: "activity",
      payload: %{"kind" => "doc", "slug" => "rollbacks", "version" => 1}
    }
  end

  test "every write of a doc, a tag or a view is said on the lobby, by anyone; a refusal and a read are not" do
    owner = account("owner")
    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())

    # A tag or a view says that one was written, and nothing of which.
    other = %{"kind" => "docs"}
    doc = &%{"kind" => "doc", "slug" => "note", "version" => &1, "deleted" => &2}
    on = &%{"from" => "stage:" <> &1, "to" => "stage:" <> &2}
    words = &%{"title" => "Note", "body" => "b", "why" => "w", "base" => &1}

    for {who, path, body, said} <- [
          {:person, "/doc-tags", %{"slug" => "stage:todo", "description" => "To do"}, other},
          {:agent, "/doc-tags", %{"slug" => "stage:done", "description" => "Done"}, other},
          {:person, "/doc-tags/stage:done", %{"description" => "Finished"}, other},
          {:person, "/doc-views", %{"name" => "Stages", "tags" => [], "group_by" => "stage", "layout" => "board"},
           other},
          {:agent, "/doc-views/stages", %{"name" => "The stages"}, other},
          {:person, "/docs", Map.put(words.(nil), "tags", ["stage:todo"]), doc.(1, false)},
          {:person, "/docs/note/move", on.("todo", "done"), doc.(2, false)},
          {:person, "/docs/note/move", on.("done", "todo"), doc.(3, false)},
          {:agent, "/docs/note", words.(3), doc.(4, false)},
          {:person, "/docs/note", words.(4), doc.(5, false)},
          {:person, "/docs/note/delete", %{"why" => "w"}, doc.(6, true)},
          {:agent, "/docs/note/undelete", %{"why" => "w"}, doc.(7, false)},
          {:agent, "/docs/note/restore", %{"version" => 1, "why" => "w"}, doc.(8, false)},
          {:person, "/docs/note/questions", %{"base" => 8, "add" => "How?", "why" => "w"}, doc.(9, false)},
          {:person, "/doc-tags/stage:done/delete", %{}, other},
          {:person, "/doc-views/stages/delete", %{}, other}
        ] do
      answer =
        if who == :agent,
          do: agent_post(path, body),
          else: person_post(owner, path, body)

      assert answer.status == 200, "#{path}: #{answer.resp_body}"
      assert_received %Phoenix.Socket.Broadcast{event: "activity", payload: ^said}
      refute_received %Phoenix.Socket.Broadcast{}
    end

    for {path, body, status} <- [
          {"/doc-tags", %{"slug" => "stage:todo", "description" => "Again"}, 409},
          {"/doc-tags/nothing/delete", %{}, 404},
          {"/doc-views/nothing/delete", %{}, 404},
          {"/docs/note/move", on.("gone", "todo"), 409}
        ],
        do: assert({path, person_post(owner, path, body).status} == {path, status})

    person_get(owner, "/docs") |> ok!()
    refute_received %Phoenix.Socket.Broadcast{}
  end

  test "an agent's day of doc versions is capped: 429 docs_budget" do
    Repo.query!(
      "INSERT INTO docs (id, workspace_id, base_id, version, superseded, slug, title, body, why, actor_kind, actor_agent, inserted_at) " <>
        "SELECT 900000 + g, $2::text::uuid, 900000 + g, 1, true, 'x' || g, 'T', 'b', 'w', 'deployer', $3, now() AT TIME ZONE 'UTC' " <>
        "FROM generate_series(1, $1::int) g",
      [Aveline.Docs.Rules.deployer_day(), workspace_id(), deployer_id()]
    )

    assert {429, "docs_budget"} =
             agent_post("/docs", %{"title" => "One more", "body" => "b", "why" => "w"})
             |> refused()

    # A builder's day is its own.
    assert agent_post("/docs", %{"title" => "Mine", "body" => "b", "why" => "w"}, builder())
           |> ok!()
  end

  # ---------- The security review's fixes ----------

  defp rows_for(actor_sql, n) do
    Repo.query!(
      "INSERT INTO docs (id, workspace_id, base_id, version, superseded, slug, title, body, why, actor_kind, actor_user, actor_agent, actor_role, inserted_at) " <>
        "SELECT 800000 + g, $2::text::uuid, 800000 + g, 1, true, 'y' || g, 'T', 'b', 'w', #{actor_sql}, now() AT TIME ZONE 'UTC' FROM generate_series(1, $1::int) g",
      [n, workspace_id()]
    )
  end

  test "S1: a person's day of doc versions is capped, counted in the database" do
    member = account("member")
    rows_for("'user', '#{member.id}'::uuid, NULL, 'member'", Aveline.Docs.Rules.person_day())
    assert {429, "docs_budget"} = new_doc(member, %{}) |> refused()
    # Another person's day is their own.
    assert new_doc(account("owner"), %{}) |> ok!()
  end

  test "S1: at most 300 tags, and tag writes have a minute's budget for every writer" do
    owner = account("owner")

    Repo.query!(
      "INSERT INTO doc_tags (workspace_id, slug, description, color, updated_kind, inserted_at, updated_at) " <>
        "SELECT $2::text::uuid, 't' || g, 'd', 'grey', 'user', now(), now() FROM generate_series(1, $1::int) g",
      [Aveline.Docs.Rules.max_tag_count(), workspace_id()]
    )

    assert {409, "tags_full"} =
             person_post(owner, "/doc-tags", %{"slug" => "one-more", "description" => "d"})
             |> refused()

    Repo.query!("DELETE FROM doc_tags WHERE workspace_id = $1::text::uuid", [workspace_id()])
    b = builder()

    answers =
      for i <- 1..(Aveline.Docs.Rules.tag_writes_per_minute() + 1) do
        agent_post("/doc-tags", %{"slug" => "b#{i}", "description" => "d"}, b).status
      end

    assert List.last(answers) == 429
    assert Enum.all?(Enum.drop(answers, -1), &(&1 == 200))
  end

  test "S1: the tags' counts are one grouped read, and right" do
    owner = account("owner")

    for t <- ~w(a b),
        do: person_post(owner, "/doc-tags", %{"slug" => t, "description" => "d"}) |> ok!()

    _ = new_doc(owner, %{"title" => "One", "tags" => ["a", "b"]}) |> ok!()
    _ = new_doc(owner, %{"title" => "Two", "tags" => ["a"]}) |> ok!()
    _ = person_post(owner, "/docs/two/delete", %{"why" => "w"}) |> ok!()

    assert person_get(owner, "/doc-tags")
           |> ok!()
           |> Map.fetch!("tags")
           |> Enum.map(&{&1["slug"], &1["count"]}) ==
             [{"a", 1}, {"b", 1}]
  end

  test "S3: a save checks its tags inside its write, so a tag gone meanwhile is refused, never worn" do
    owner = account("owner")
    _ = person_post(owner, "/doc-tags", %{"slug" => "ops", "description" => "d"}) |> ok!()
    _ = new_doc(owner, %{}) |> ok!()

    # As a save that validated before a delete landed reaches the store.
    assert {:error, {:invalid, :tags, {:gone, ["gone"]}}} =
             DStore.next("deploys", 1, :deployer, 300, fn _ ->
               {:ok, %{tags: ["ops", "gone"], why: "w"}}
             end)

    assert {:error, {:invalid, :tags, {:gone, ["gone"]}}} =
             DStore.create(
               %{title: "X", summary: nil, body: "", tags: ["gone"], why: "w"},
               :deployer,
               300
             )
  end

  test "S4: tag answers carry the note for agents; one-line fields refuse controls, separators and bidi marks" do
    owner = account("owner")
    note = Aveline.Docs.Rules.note()

    assert %{"note" => ^note} =
             agent_post("/doc-tags", %{"slug" => "ops", "description" => "d"}) |> ok!()

    assert %{"note" => ^note} = agent_post("/doc-tags/ops", %{"description" => "e"}) |> ok!()
    assert %{"note" => ^note} = agent_post("/doc-tags/ops/delete", %{}) |> ok!()

    refute Map.has_key?(
             person_post(owner, "/doc-tags", %{"slug" => "x", "description" => "d"}) |> ok!(),
             "note"
           )

    for bad <- ["a\tb", "a\e[31mb", "a\u2028b", "a\u2029b", "a\u202Eb", "a\u0085b", "a\u200Fb"] do
      assert {422, _} = new_doc(owner, %{"title" => bad}) |> refused(), inspect(bad)

      assert {422, _} = new_doc(owner, %{"title" => "Ok", "why" => bad}) |> refused(),
             inspect(bad)

      assert {422, _} = new_doc(owner, %{"title" => "Ok", "summary" => bad}) |> refused(),
             inspect(bad)

      assert {422, _} =
               person_post(owner, "/doc-tags", %{"slug" => "y", "description" => bad})
               |> refused(),
             inspect(bad)
    end

    # The database holds the same line.
    assert_raise Postgrex.Error, fn ->
      Repo.query!(
        "INSERT INTO docs (base_id, version, slug, title, body, why, actor_kind, inserted_at) " <>
          "VALUES (1, 1, 'z', $1, 'b', 'w', 'deployer', now())",
        ["a\u2028b"]
      )
    end
  end

  test "S5: a version past a Postgres integer is no version, never a 500" do
    owner = account("owner")
    _ = new_doc(owner, %{}) |> ok!()
    huge = "99999999999"
    assert {404, _} = person_get(owner, "/docs/deploys?v=" <> huge) |> refused()
    assert person_get(owner, "/docs/deploys/history?before=" <> huge) |> ok!()

    assert {422, _} =
             person_post(owner, "/docs/deploys/restore", %{
               "version" => 99_999_999_999,
               "why" => "w"
             })
             |> refused()

    assert {422, _} =
             person_post(owner, "/docs/deploys", %{"base" => huge, "body" => "x", "why" => "w"})
             |> refused()
  end

  test "N2: each version says the writer's role when they wrote it" do
    member = account("member")
    _ = new_doc(member, %{}) |> ok!()
    _ = agent_post("/docs/deploys", %{"base" => 1, "body" => "x", "why" => "w"}) |> ok!()
    versions = agent_get("/docs/deploys/history") |> ok!() |> Map.fetch!("versions")
    assert Enum.map(versions, & &1["by"]["role_at_write"]) == [nil, "member"]
    assert Enum.map(versions, & &1["by"]["kind"]) == ["deployer", "user"]
  end

  test "N3: an agent of no known kind is refused, never taken for the deployer" do
    other = %Aveline.Agents.Agent{
      id: 1,
      workspace_id: workspace_id(),
      kind: "other",
      user_id: nil,
      minted_by: nil,
      name: "x"
    }

    assert_raise FunctionClauseError, fn ->
      Aveline.Docs.create_json(scope(), {:agent, other}, %{"title" => "T", "body" => "b", "why" => "w"})
    end
  end

  test "N4: a long title's docs number on past 2 without a 500" do
    owner = account("owner")
    title = String.duplicate("long words ", 10)

    slugs =
      for _ <- 1..4 do
        new_doc(owner, %{"title" => title}) |> ok!() |> get_in(["doc", "slug"])
      end

    assert Enum.uniq(slugs) == slugs
    assert Enum.all?(slugs, &(String.length(&1) <= 60))
    assert slugs |> tl() |> Enum.map(&List.last(String.split(&1, "-"))) == ["2", "3", "4"]
  end

  describe "moving a doc on a board (POST docs/:doc/move)" do
    setup do
      owner = account("owner")

      for t <- ~w(stage:todo stage:doing ops),
          do: ok!(person_post(owner, "/doc-tags", %{"slug" => t, "description" => "d"}))

      _ = new_doc(owner, %{"tags" => ["stage:todo", "ops"], "questions" => ["How?"]}) |> ok!()
      %{owner: owner}
    end

    defp move(user, from, to, slug \\ "deploys"),
      do: person_post(user, "/docs/#{slug}/move", %{"from" => from, "to" => to})

    test "the scope's tag alone changes, in its place; a version with its why and who", %{owner: owner} do
      mover = account("member")
      %{"doc" => moved} = move(mover, "stage:todo", "stage:doing") |> ok!()
      assert %{"tags" => ["stage:doing", "ops"], "version" => 2, "why" => "Moved to stage:doing"} = moved
      assert %{"title" => "Deploys", "body" => "Run the gate."} = moved
      assert moved["by"]["name"] == mover.name

      assert %{"doc" => %{"tags" => ["ops"], "why" => "Taken out of stage:doing"}} =
               move(owner, "stage:doing", nil) |> ok!()

      assert %{"doc" => %{"tags" => ["ops", "stage:todo"], "version" => 4}} = move(owner, nil, "stage:todo") |> ok!()
      assert %{"doc" => %{"questions" => ["How?"]}} = person_get(owner, "/docs/deploys") |> ok!()
    end

    test "a tag nobody made, a tag of another scope, or no scope at all is refused, and nothing is written", %{
      owner: owner
    } do
      for {from, to} <- [
            {"stage:todo", "stage:nope"},
            {"stage:todo", "ops"},
            {"stage:todo", "other:doing"},
            {"ops", nil},
            {nil, nil},
            {"stage:todo", "stage:todo"},
            {"stage:todo", 5},
            {"stage:todo", "Bad Tag"}
          ] do
        assert refused(move(owner, from, to)) == {422, "validation_failed"}, inspect({from, to})
      end

      assert Aveline.Docs.Store.current(scope(), "deploys").version == 1
    end

    test "a doc that is elsewhere by then, deleted, or not here", %{owner: owner} do
      assert refused(move(owner, nil, "stage:doing")) == {409, "moved"}
      assert refused(move(owner, "stage:doing", nil)) == {409, "moved"}
      assert refused(move(owner, nil, "stage:doing", "nowhere")) == {404, "not_found"}
      _ = person_post(owner, "/docs/deploys/delete", %{"why" => "w"}) |> ok!()
      assert refused(move(owner, "stage:todo", "stage:doing")) == {409, "deleted"}
      assert Aveline.Docs.Store.current(scope(), "deploys").version == 2
    end

    test "a body saved meanwhile is kept, and who edits from before the move is told", %{owner: owner} do
      _ = person_post(owner, "/docs/deploys", %{"base" => 1, "body" => "New words.", "why" => "w"}) |> ok!()

      assert %{"doc" => %{"body" => "New words.", "version" => 3}} = move(owner, "stage:todo", "stage:doing") |> ok!()

      assert refused(person_post(owner, "/docs/deploys", %{"base" => 2, "body" => "Older.", "why" => "w"})) ==
               {409, "changed"}
    end

    test "a doc of sixteen tags takes no seventeenth", %{owner: owner} do
      tags = for i <- 1..16, do: "t#{i}"

      Repo.query!(
        "INSERT INTO doc_tags (workspace_id, slug, description, color, updated_kind, inserted_at, updated_at) " <>
          "SELECT $2::text::uuid, t, 'd', 'grey', 'user', now(), now() FROM unnest($1::text[]) t",
        [tags, workspace_id()]
      )

      _ = new_doc(owner, %{"title" => "Full", "tags" => tags}) |> ok!()
      assert refused(move(owner, nil, "stage:todo", "full")) == {422, "validation_failed"}
    end

    test "a doc of another workspace is not found", %{owner: owner} do
      there = AvelineWeb.ChatCase.workspace(owner, "elsewhere")
      post = &AvelineWeb.ChatCase.person_post(there, owner, &1, &2)
      for t <- ~w(stage:todo stage:doing), do: ok!(post.("/doc-tags", %{"slug" => t, "description" => "d"}))
      _ = post.("/docs", %{"title" => "Only there", "body" => "b", "why" => "w", "tags" => ["stage:todo"]}) |> ok!()
      assert refused(move(owner, "stage:todo", "stage:doing", "only-there")) == {404, "not_found"}
      assert %{"doc" => %{"version" => 1}} = AvelineWeb.ChatCase.person_get(there, owner, "/docs/only-there") |> ok!()
    end
  end
end
