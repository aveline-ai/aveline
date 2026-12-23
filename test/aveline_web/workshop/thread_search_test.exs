defmodule AvelineWeb.Workshop.ThreadSearchTest do
  @moduledoc """
  Finding threads (docs/api.md, "Finding threads"): the list's
  three views and what an archived row carries; the search over titles,
  summaries and questions, open and archived, ranked and marked as the
  docs search is; what is never searched (a message's words, an aside);
  the agent's doors (`threads?q=&archived=`, `doc-questions?q=` answering
  from threads too); who may ask and how often; and what an old page and
  an old CLI still read.
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.ThreadSearch.Rules

  defp search(user, q, extra \\ "&archived=all"),
    do: person_get(user, "/threads?q=" <> URI.encode_www_form(q) <> extra)

  defp found(user, q, extra \\ "&archived=all"), do: search(user, q, extra) |> ok!()

  defp agent_search(q, extra \\ "&archived=all", key \\ token()),
    do: agent_get("/threads?q=" <> URI.encode_www_form(q) <> extra, key)

  defp ids(answer), do: Enum.map(answer["threads"], & &1["id"])

  # Parts back to text with the marked words in brackets.
  defp marked(parts) do
    parts
    |> Enum.with_index()
    |> Enum.map_join(fn {p, i} -> if rem(i, 2) == 1, do: "[" <> p <> "]", else: p end)
  end

  # A thread archived with its card: its record is the summary and the questions.
  defp archived(owner, title, summary, questions) do
    t = thread(token(), title)
    person_post(owner, "/threads/#{t}/archive-card", %{}) |> ok!()
    agent_post("/archive-cards", %{"thread_id" => t, "summary" => summary, "questions" => questions}) |> ok!()

    card =
      (person_get(owner, "/threads/#{t}") |> ok!())["messages"]
      |> Enum.map(& &1["archive"])
      |> Enum.reject(&is_nil/1)
      |> List.last()

    person_post(owner, "/threads/#{t}/archive-cards/#{card["id"]}/answer", %{"answer" => "archive", "at" => card["at"]})
    |> ok!()

    t
  end

  defp wait_until(fun, tries \\ 100) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("never came true")
      true -> Process.sleep(10) && wait_until(fun, tries - 1)
    end
  end

  describe "the list's views" do
    test "open, archived, all: an archived row says its record, an open one has no such field" do
      owner = account("owner")
      open = thread(token(), "hover-card-on-phones")

      for {version, sha} <- [{"v25", "a"}, {"v26", "b"}] do
        agent_post("/releases", %{
          "version" => version,
          "sha" => String.duplicate(sha, 40),
          "text" => "Pictures.",
          "thread_ids" => [open]
        })
        |> ok!()
      end

      kept =
        archived(owner, "profile-pictures", "Profile pictures and the online dot.", ["How do I change my picture?"])

      plain = thread(token(), "board-delete-race")
      person_post(owner, "/threads/#{plain}/archive", %{}) |> ok!()

      opened = person_get(owner, "") |> ok!()
      assert ids(opened) == [open]
      refute Map.has_key?(hd(opened["threads"]), "record")

      only = person_get(owner, "?archived=1") |> ok!()
      assert Enum.sort(ids(only)) == Enum.sort([kept, plain])
      assert only["archived"] == true
      row = Enum.find(only["threads"], &(&1["id"] == kept))

      assert %{"summary" => "Profile pictures and the online dot.", "questions" => ["How do I change my picture?"]} =
               row["record"]

      assert is_integer(row["record"]["archived_ms"])
      assert row["record"]["releases"] == []

      # Archived with the bar's button: no summary, its date all the same.
      bare = Enum.find(only["threads"], &(&1["id"] == plain))
      assert %{"summary" => nil, "questions" => [], "written" => nil} = bare["record"]
      assert is_integer(bare["record"]["archived_ms"])

      all = person_get(owner, "?archived=all") |> ok!()
      assert Enum.sort(ids(all)) == Enum.sort([open, kept, plain])
      assert all["archived"] == "all"
      refute Map.has_key?(Enum.find(all["threads"], &(&1["id"] == open)), "record")
      assert Enum.find(all["threads"], &(&1["id"] == kept))["record"]["summary"] =~ "Profile pictures"
    end

    test "a record rewritten is said to the lobby as an archive is, so a list of archived threads reads again" do
      owner = account("owner")
      t = archived(owner, "kept-one", "A summary.", [])
      Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())

      person_post(owner, "/threads/#{t}/record", %{
        "summary" => "A better summary.",
        "questions" => [],
        "at" => (person_get(owner, "/threads/#{t}") |> ok!())["record"]["written"]["at_ms"]
      })
      |> ok!()

      assert_receive %Phoenix.Socket.Broadcast{event: "activity", payload: %{"thread_id" => ^t, "kind" => "archived"}}
      row = (person_get(owner, "?archived=1") |> ok!())["threads"] |> Enum.find(&(&1["id"] == t))
      assert row["record"]["summary"] == "A better summary."
    end

    test "the archived view pages as the list does, each page's rows with their records" do
      owner = account("owner")
      n = Aveline.Chat.People.list_page_size() + 2

      made =
        for i <- 1..n do
          t = thread(token(), "old-#{i}")
          person_post(owner, "/threads/#{t}/archive", %{}) |> ok!()
          t
        end

      first = person_get(owner, "?archived=1") |> ok!()
      assert length(first["threads"]) == Aveline.Chat.People.list_page_size()
      assert is_binary(first["more"])
      second = person_get(owner, "?archived=1&before=#{first["more"]}") |> ok!()
      assert second["more"] == nil
      assert Enum.sort(ids(first) ++ ids(second)) == Enum.sort(made)
      assert Enum.all?(first["threads"] ++ second["threads"], &is_integer(&1["record"]["archived_ms"]))
    end

    test "the agent's list: archived=1 the archived alone, all both, none the open as before" do
      owner = account("owner")
      open = thread(token(), "open-one")
      kept = archived(owner, "kept-one", "A summary.", ["What was kept?"])

      before = agent_get("/threads") |> ok!()
      assert ids(before) == [open]
      assert Map.keys(before) |> Enum.sort() == ["ok", "threads", "more"] |> Enum.sort()

      only = agent_get("/threads?archived=1") |> ok!()
      assert ids(only) == [kept]
      assert hd(only["threads"])["record"]["questions"] == ["What was kept?"]

      assert agent_get("/threads?archived=all") |> ok!() |> ids() |> Enum.sort() == Enum.sort([open, kept])
      # Anything else is the open list, as it always was.
      assert agent_get("/threads?archived=yes") |> ok!() |> ids() == [open]

      # A card waiting for an owner leads the open list and the list of all, not the archived alone.
      card(open, "ref-1")
      assert agent_get("/threads?archived=1") |> ok!() |> ids() == [kept]
      assert agent_get("/threads?archived=all") |> ok!() |> ids() |> hd() == open
    end
  end

  describe "the search" do
    test "over title, summary and questions, open and archived together, a question first" do
      owner = account("owner")
      in_title = thread(token(), "hover-card-on-phones")

      in_question =
        archived(owner, "profile-pictures", "Pictures, and the online dot.", [
          "How do I change my picture?",
          "What does a person's card show?"
        ])

      in_summary =
        archived(owner, "board-delete-race", "A deleted card could come back on a board for a moment.", [
          "Why did it come back?"
        ])

      _other = thread(token(), "switcher-badges")

      answer = found(owner, "card")
      assert answer["matched"] == "all"
      assert answer["count"] == 3
      assert answer["in"] == "all"
      assert ids(answer) == [in_question, in_title, in_summary]

      [q, t, s] = answer["threads"]
      assert q["matched_in"] == ["question"]
      assert [%{"text" => "What does a person's card show?", "parts" => parts}] = q["matched_questions"]
      assert marked(parts) == "What does a person's [card] show?"
      assert q["archived"] == true
      assert q["record"]["summary"] == "Pictures, and the online dot."
      assert q["summary_parts"] == ["Pictures, and the online dot."]
      assert q["title_parts"] == ["profile-pictures"]

      assert t["matched_in"] == ["title"]
      assert marked(t["title_parts"]) == "hover-[card]-on-phones"
      assert t["archived"] == false
      assert t["record"] == nil
      assert t["summary_parts"] == nil
      assert t["matched_questions"] == []

      assert s["matched_in"] == ["summary"]
      assert marked(s["summary_parts"]) == "A deleted [card] could come back on a board for a moment."
      # Its row is the list's: what the page draws a row from.
      assert %{"title" => "board-delete-race", "last_message_ms" => ms, "releases" => 0} = s
      assert is_integer(ms)
    end

    test "which threads: none said the open ones, 1 the archived, all both" do
      owner = account("owner")
      open = thread(token(), "bell-moves")
      kept = archived(owner, "bell-badge", "The bell's badge stuck.", [])

      assert found(owner, "bell", "") |> ids() == [open]
      assert found(owner, "bell", "")["in"] == "open"
      assert found(owner, "bell", "&archived=1") |> ids() == [kept]
      assert found(owner, "bell", "&archived=1")["in"] == "archived"
      assert found(owner, "bell") |> ids() |> Enum.sort() == Enum.sort([open, kept])

      # Unarchived, it is an open thread that still has its summary.
      person_post(owner, "/threads/#{kept}/unarchive", %{}) |> ok!()
      assert found(owner, "stuck", "") |> ids() == [kept]
      assert found(owner, "stuck", "&archived=1") |> ids() == []
    end

    test "words forgive their forms; any word when no thread holds every word; the last word as a prefix" do
      owner = account("owner")
      t = archived(owner, "deploys", "Approving a deploy from the phone.", ["Who can approve a deploy?"])

      assert found(owner, "who approves deploys") |> ids() == [t]
      assert found(owner, "who approves deploys")["matched"] == "all"

      loose = found(owner, "approve zanzibar")
      assert loose["matched"] == "any"
      assert ids(loose) == [t]

      assert found(owner, "appro") |> ids() == []
      assert found(owner, "appro", "&archived=all&prefix=1") |> ids() == [t]

      assert found(owner, "zanzibar") == %{
               "ok" => true,
               "threads" => [],
               "matched" => "any",
               "count" => 0,
               "in" => "all"
             }
    end

    test "a long summary shows the words around the match, and says where it was cut" do
      owner = account("owner")

      long =
        String.duplicate("plain words go on and on ", 12) <>
          "until the zebra crossing appears " <> String.duplicate("and more words follow ", 8)

      t = archived(owner, "long-one", String.trim(long), [])

      [row] = found(owner, "zebra")["threads"]
      assert row["id"] == t
      text = marked(row["summary_parts"])
      assert text =~ "[zebra]"
      assert String.starts_with?(text, "… ")
      assert String.ends_with?(text, " …")
      assert String.length(text) < 260
      # The row still carries the whole summary.
      assert row["record"]["summary"] == String.trim(long)
    end

    test "twenty at most, and how many there are in all" do
      owner = account("owner")
      for i <- 1..(Rules.results() + 3), do: thread(token(), "ticket-#{i}")

      answer = found(owner, "ticket")
      assert length(answer["threads"]) == Rules.results()
      assert answer["count"] == Rules.results() + 3
    end

    test "the list's own search reads no message's words; the agent's reads them, never an aside's" do
      owner = named("owner", "Alexa")
      member = named("member", "Kimmy")
      t = thread(token(), "quiet-title")
      person_post(owner, "/threads/#{t}/messages", %{"text" => "the walrus plan is here"}) |> ok!()
      person_post(owner, "/threads/#{t}/messages", %{"text" => "@kimmy the narwhal secret"}) |> ok!()

      for word <- ["walrus", "narwhal", "secret"] do
        assert found(owner, word) |> ids() == [], word
        assert found(member, word) |> ids() == [], word
      end

      # Messages are the one search's (`MessageSearchTest`) and the agent's.
      assert agent_search("walrus") |> ok!() |> ids() == [t]
      for word <- ["narwhal", "secret"], do: assert(agent_search(word) |> ok!() |> ids() == [], word)

      assert found(member, "quiet") |> ids() == [t]
    end

    test "a thread that is only asides: people find it by its title, the agent does not" do
      owner = named("owner", "Alexb")
      _member = named("member", "Kimmo")

      %{"thread" => %{"id" => t}} =
        person_post(owner, "/threads", %{"text" => "@kimmo between us"}) |> ok!()

      person_post(owner, "/threads/#{t}/title", %{"title" => "narwhal-notes"}) |> ok!()

      assert agent_get("/threads/#{t}").status == 404
      assert found(owner, "narwhal") |> ids() == [t]
      assert agent_search("narwhal") |> ok!() |> ids() == []
      {:ok, %{token: builder}} = mint_builder("Alexb")
      assert agent_search("narwhal", "&archived=all", builder) |> ok!() |> ids() == []
    end

    test "the words are never a query language, and never HTML" do
      owner = account("owner")
      t = thread(token(), "notes-on <b>bold</b>")

      for q <- [
            "'); DROP TABLE threads; --",
            "a:* & b | !c",
            "\"unclosed quote",
            "((((",
            "-",
            "<script>alert(1)</script>",
            "%_\\",
            String.duplicate("word ", 39) <> "w"
          ] do
        assert search(owner, q).status == 200, q
      end

      [row] = found(owner, "bold")["threads"]
      assert row["id"] == t
      assert marked(row["title_parts"]) == "notes-on <b>[bold]</b>"
      assert Aveline.Repo.query!("SELECT count(*) FROM threads WHERE id = $1", [t]).rows == [[1]]
    end

    test "a summary cannot forge a mark" do
      owner = account("owner")
      open = <<0xE000::utf8>>
      close = <<0xE001::utf8>>

      t =
        archived(owner, "forged", "Nothing #{open}here#{close} matched but the walrus.", [
          "Is #{open}this#{close} a walrus?"
        ])

      [row] = found(owner, "walrus")["threads"]
      assert row["id"] == t
      assert marked(row["summary_parts"]) == "Nothing here matched but the [walrus]."
      assert [%{"parts" => parts}] = row["matched_questions"]
      assert marked(parts) == "Is this a [walrus]?"
    end
  end

  describe "who may search, and how" do
    test "a member, an owner, the deployer and a builder; a signed-out browser gets the unknown answer" do
      owner = account("owner")
      member = account("member")
      t = thread(token(), "gate-notes")
      {:ok, %{token: builder}} = mint_builder(member.name)

      assert found(owner, "gate") |> ids() == [t]
      assert found(member, "gate") |> ids() == [t]
      assert agent_search("gate") |> ok!() |> ids() == [t]
      assert agent_search("gate", "", builder) |> ok!() |> ids() == [t]

      assert unknown_answer(fn -> get(guest(), "/papi/workshop/threads?q=gate") end)
      assert unknown_answer(fn -> get(signed_in(account()), "/papi/workshop/threads?q=gate") end)
      assert agent_get("/threads?q=gate", "wsa_not_a_key").status in [401, 404]
    end

    test "the refusals are the docs search's: no words, too long, not text, a NUL" do
      owner = account("owner")
      assert refused(person_get(owner, "/threads")) == {422, "validation_failed"}
      assert refused(person_get(owner, "/threads?q=++")) == {422, "validation_failed"}
      assert refused(search(owner, String.duplicate("a", 201))) == {422, "validation_failed"}
      assert search(owner, String.duplicate("a", 200)).status == 200
      assert refused(person_get(owner, "/threads?q[]=a")) == {422, "validation_failed"}
      assert refused(person_get(owner, "/threads?q=a%00b")) == {422, "validation_failed"}

      assert refused(agent_get("/threads?q=" <> String.duplicate("a", 201))) == {422, "validation_failed"}
      assert refused(agent_get("/threads?q[]=a")) == {422, "validation_failed"}
      # The agent's door with no words is its list.
      assert agent_get("/threads?q=").status == 200
    end

    test "sixty a minute a caller, counted apart from the docs' searches" do
      owner = account("owner")
      member = account("member")
      thread(token(), "gate-notes")

      for {name, get} <- [{"owner", &person_get(owner, &1)}, {"deployer", &agent_get(&1)}] do
        for i <- 1..Rules.per_minute(), do: assert(get.("/threads?q=gate").status == 200, "#{name} #{i}")

        conn = get.("/threads?q=gate")
        assert {429, "search_limited"} = refused(conn), name
        error = Jason.decode!(conn.resp_body)["error"]
        assert error["message"] == "60 searches a minute: wait a moment and search again."
        assert error["retry_after_s"] >= 1

        # The docs' minute is its own, and a list is not a search.
        assert get.("/docs?q=gate").status == 200, name
      end

      assert person_get(owner, "?archived=all").status == 200
      assert agent_get("/threads?archived=all").status == 200
      assert person_get(member, "/threads?q=gate").status == 200
    end

    test "its slots are its own: a workspace's are two, and neither the docs' search nor another workspace waits on them" do
      owner = account("owner")
      thread(token(), "gate-notes")
      scope = scope()
      parent = self()
      slots = Aveline.Chat.ThreadSearch.Slots

      hold = fn take ->
        pid =
          spawn(fn ->
            {:ok, _} = take.()
            send(parent, :held)

            receive do
              :go -> :ok
            end
          end)

        assert_receive :held
        pid
      end

      # This workspace's two are held: its searches are told busy; the
      # docs' search, with slots of its own, runs.
      mine = for _ <- 1..slots.per_workspace(), do: hold.(fn -> slots.acquire(scope.workspace_id) end)
      assert {429, "search_busy"} = search(owner, "gate") |> refused()
      assert {429, "search_busy"} = agent_search("gate") |> refused()
      assert {429, "search_busy"} = agent_get("/doc-questions?q=gate") |> refused()
      assert person_get(owner, "/docs?q=gate").status == 200
      # Another workspace still has a slot.
      assert {:ok, other} = slots.acquire(Ecto.UUID.generate())
      slots.release(other)
      for h <- mine, do: send(h, :go)
      wait_until(fn -> slots.held() == 0 end)
      assert search(owner, "gate").status == 200

      # Other workspaces holding every slot but the node's last leave this one room; past the node's, none.
      others =
        for _ <- 1..(slots.per_node() - 1) do
          id = Ecto.UUID.generate()
          hold.(fn -> slots.acquire(id) end)
        end

      assert search(owner, "gate").status == 200
      last = hold.(fn -> slots.acquire(Ecto.UUID.generate()) end)
      assert {429, "search_busy"} = search(owner, "gate") |> refused()
      for h <- [last | others], do: send(h, :go)
      wait_until(fn -> slots.held() == 0 end)

      # The docs' slots all held: the threads' search does not wait on them.
      docs =
        for _ <- 1..Aveline.Docs.SearchSlots.per_node(), do: hold.(fn -> Aveline.Docs.SearchSlots.acquire() end)

      assert {429, "search_busy"} = person_get(owner, "/docs?q=gate") |> refused()
      assert search(owner, "gate").status == 200
      assert agent_search("gate").status == 200
      for h <- docs, do: send(h, :go)
      wait_until(fn -> Aveline.Docs.SearchSlots.held() == 0 end)
    end

    test "a slot's rule: two a workspace, six a node" do
      slots = Aveline.Chat.ThreadSearch.Slots
      assert slots.free?(0, 0) and slots.free?(1, 5)
      refute slots.free?(2, 2)
      refute slots.free?(0, 6)
      assert {slots.per_workspace(), slots.per_node()} == {2, 6}
    end
  end

  describe "the agent's questions" do
    test "doc-questions?q= answers from threads' questions too, each marked as a thread; a person's has the docs' alone" do
      owner = account("owner")

      agent_post("/docs", %{
        "title" => "Pins",
        "body" => "Words.",
        "why" => "A start.",
        "questions" => ["How do I pin a doc?"]
      })
      |> ok!()

      kept =
        archived(owner, "doc-pins", "Pin a doc to the top of the list.", [
          "How do I pin a saved view?",
          "Where do pins go?"
        ])

      open = archived(owner, "thread-pins", "Pin a thread.", ["How do I pin a thread?"])
      person_post(owner, "/threads/#{open}/unarchive", %{}) |> ok!()

      answer = agent_get("/doc-questions?q=" <> URI.encode_www_form("how do I pin")) |> ok!()
      assert answer["matched"] == "all"
      kinds = Enum.map(answer["questions"], & &1["kind"])
      # "how", "do" and "I" are no words to a search: every question with "pin" in it.
      assert Enum.sort(kinds) == ["doc", "thread", "thread", "thread"]

      doc = Enum.find(answer["questions"], &(&1["kind"] == "doc"))
      assert %{"question" => "How do I pin a doc?", "slug" => "pins", "title" => "Pins"} = doc
      refute Map.has_key?(doc, "thread_id")

      from_kept = Enum.find(answer["questions"], &(&1["thread_id"] == kept))

      assert from_kept == %{
               "question" => "How do I pin a saved view?",
               "parts" => from_kept["parts"],
               "kind" => "thread",
               "thread_id" => kept,
               "ref" => "##{kept}",
               "title" => "doc-pins",
               "archived" => true
             }

      assert marked(from_kept["parts"]) == "How do I [pin] a saved view?"
      assert Enum.find(answer["questions"], &(&1["thread_id"] == open))["archived"] == false

      # A builder is answered the same way.
      {:ok, %{token: builder}} = mint_builder(owner.name)
      built = agent_get("/doc-questions?q=pin", builder) |> ok!()
      assert Enum.count(built["questions"], &(&1["kind"] == "thread")) == 3
      assert Enum.count(built["questions"], &(&1["kind"] == "doc")) == 1

      # The Docs page's question search is the docs' alone, as before.
      people = person_get(owner, "/doc-questions?q=pin") |> ok!()
      assert [%{"slug" => "pins", "kind" => "doc"}] = people["questions"]

      # The list without words is the docs', by doc, as before.
      listed = agent_get("/doc-questions") |> ok!()
      assert Enum.map(listed["docs"], & &1["slug"]) == ["pins"]
    end

    test "every word in one side's question leaves the other side's any-word matches out" do
      owner = account("owner")

      agent_post("/docs", %{
        "title" => "Bell",
        "body" => "Words.",
        "why" => "A start.",
        "questions" => ["Where is the bell?"]
      })
      |> ok!()

      t = archived(owner, "bell-badge", "The badge.", ["Why did the bell badge stick?"])

      answer = agent_get("/doc-questions?q=" <> URI.encode_www_form("bell badge stick")) |> ok!()
      assert answer["matched"] == "all"
      assert [%{"kind" => "thread", "thread_id" => ^t}] = answer["questions"]

      loose = agent_get("/doc-questions?q=" <> URI.encode_www_form("bell zanzibar")) |> ok!()
      assert loose["matched"] == "any"
      assert Enum.map(loose["questions"], & &1["kind"]) |> Enum.sort() == ["doc", "thread"]
    end

    test "a question of a thread the agent may not read is not answered from" do
      owner = named("owner", "Alexc")
      _member = named("member", "Kimmi")

      %{"thread" => %{"id" => t}} =
        person_post(owner, "/threads", %{"text" => "@kimmi between us"}) |> ok!()

      person_post(owner, "/threads/#{t}/archive", %{}) |> ok!()

      person_post(owner, "/threads/#{t}/record", %{
        "summary" => "Ours.",
        "questions" => ["What is the walrus plan?"],
        "at" => nil
      })
      |> ok!()

      assert found(owner, "walrus") |> ids() == [t]
      assert (agent_get("/doc-questions?q=walrus") |> ok!())["questions"] == []
      assert agent_search("walrus") |> ok!() |> ids() == []
    end
  end

  describe "another workspace's threads" do
    test "are not found, not counted, and do not take a place among the twenty" do
      owner = account("owner")
      mine = archived(owner, "walrus-notes", "The walrus summary.", ["Where is the walrus?"])

      # Thirty threads elsewhere, each a better match: the word in the title, the summary and a question.
      other = Ecto.UUID.generate()

      Repo.query!(
        "INSERT INTO workspaces (id, slug, name, inserted_at, updated_at) VALUES ($1::text::uuid, $2, 'Other', now(), now())",
        [other, "other-" <> String.slice(other, 0, 8)]
      )

      Repo.query!(
        """
        WITH made AS (
          INSERT INTO threads (workspace_id, title, named, archived_at, last_message_at, inserted_at)
          SELECT $1::text::uuid, 'walrus walrus ' || g, true, now(), now(), now() FROM generate_series(1, 30) g
          RETURNING workspace_id, id)
        INSERT INTO thread_records (workspace_id, thread_id, summary, questions, updated_at)
        SELECT workspace_id, id, 'walrus walrus walrus', '["walrus?", "Where is the walrus?"]'::jsonb, now() FROM made
        """,
        [other]
      )

      assert Repo.query!("SELECT count(*) FROM thread_search WHERE workspace_id = $1::text::uuid", [other]).rows == [
               [30]
             ]

      for answer <- [found(owner, "walrus"), agent_search("walrus") |> ok!()] do
        assert ids(answer) == [mine]
        assert answer["count"] == 1
      end

      assert (agent_get("/doc-questions?q=walrus") |> ok!())["questions"] |> Enum.map(& &1["thread_id"]) == [mine]
    end
  end

  describe "a builder's key" do
    test "finds every thread of the workspace, as its list and its read of a thread already show them" do
      _owner = account("owner")
      member = account("member")
      Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
      {:ok, %{token: builder}} = mint_builder("Bo")
      t = thread(token(), "walrus-notes")

      # Not its own thread: it lists it and reads it, so the search opens nothing new.
      assert t in (agent_get("/threads", builder) |> ok!() |> ids())
      assert (agent_get("/threads/#{t}", builder) |> ok!())["thread"]["id"] == t
      assert agent_search("walrus", "&archived=all", builder) |> ok!() |> ids() == [t]
      # And it still writes only in its own.
      assert agent_post("/messages", %{"thread_id" => t, "text" => "Mine?"}, builder).status in [403, 404]
    end
  end

  describe "the stored words (thread_search)" do
    defp stored(thread_id) do
      Repo.query!(
        "SELECT words::text, array_length(questions, 1) FROM thread_search WHERE workspace_id = $1::text::uuid AND thread_id = $2",
        [workspace_id(), thread_id]
      ).rows
    end

    test "every write that changes a thread's words changes them here: a new thread, a rename, the card's tap, an edit, unarchive" do
      owner = account("owner")

      # A new thread: its title, at once.
      t = thread(token(), "walrus-notes")
      assert [[words, nil]] = stored(t)
      assert words =~ "walrus"
      assert found(owner, "walrus") |> ids() == [t]

      # Renamed, by a person and (another thread) by the agent: the old title finds nothing.
      person_post(owner, "/threads/#{t}/title", %{"title" => "ocelot-notes"}) |> ok!()
      assert found(owner, "walrus") |> ids() == []
      assert found(owner, "ocelot") |> ids() == [t]
      a = thread(token(), "Notes")
      agent_post("/threads/#{a}/title", %{"title" => "pangolin-plan"}) |> ok!()
      assert found(owner, "pangolin") |> ids() == [a]

      # The card's tap writes the record: its summary and questions are found.
      k = archived(owner, "tapir-work", "The quokka summary.", ["Where is the axolotl?", "Why a numbat?"])
      assert [[_, 2]] = stored(k)
      assert found(owner, "quokka") |> ids() == [k]
      assert found(owner, "axolotl") |> ids() == [k]

      assert (agent_get("/doc-questions?q=numbat") |> ok!())["questions"] |> Enum.map(& &1["question"]) == [
               "Why a numbat?"
             ]

      # An edit of the record: the words taken out find nothing, the new ones do.
      at = (person_get(owner, "/threads/#{k}") |> ok!())["record"]["written"]["at_ms"]

      person_post(owner, "/threads/#{k}/record", %{
        "summary" => "The wombat summary.",
        "questions" => ["Where is the dugong?"],
        "at" => at
      })
      |> ok!()

      assert [[_, 1]] = stored(k)
      assert found(owner, "quokka") |> ids() == []
      assert found(owner, "axolotl") |> ids() == []
      assert found(owner, "wombat") |> ids() == [k]
      assert (agent_get("/doc-questions?q=numbat") |> ok!())["questions"] == []
      assert (agent_get("/doc-questions?q=dugong") |> ok!())["questions"] |> Enum.map(& &1["thread_id"]) == [k]

      # Unarchived: the record is kept, and so are its words; only which list it is in changes.
      person_post(owner, "/threads/#{k}/unarchive", %{}) |> ok!()
      assert found(owner, "wombat", "") |> ids() == [k]
      assert found(owner, "wombat", "&archived=1") |> ids() == []

      # One row a thread, and none of a thread that is gone.
      assert Repo.query!(
               "SELECT (SELECT count(*) FROM threads WHERE workspace_id = $1::text::uuid) = (SELECT count(*) FROM thread_search WHERE workspace_id = $1::text::uuid)",
               [workspace_id()]
             ).rows == [[true]]

      Repo.query!("DELETE FROM threads WHERE workspace_id = $1::text::uuid AND id = $2", [workspace_id(), k])
      assert stored(k) == []
    end

    test "the backfill writes what is missing, in batches, and leaves a row that is there alone" do
      owner = account("owner")
      kept = archived(owner, "tapir-work", "The quokka summary.", ["Where is the axolotl?"])
      plain = thread(token(), "walrus-notes")
      renamed = thread(token(), "ocelot-notes")

      # As before the table: no rows; then one written by a trigger while the backfill runs.
      Repo.query!("DELETE FROM thread_search WHERE workspace_id = $1::text::uuid", [workspace_id()])
      assert found(owner, "quokka") |> ids() == []
      person_post(owner, "/threads/#{renamed}/title", %{"title" => "pangolin-plan"}) |> ok!()
      [[before, _]] = stored(renamed)

      source = File.read!("priv/repo/migrations/20261226000001_thread_search_backfill.exs")
      [_, sql] = Regex.run(~r/repo\(\)\.query!\(\s*"""\n(.*?)"""/s, source)
      sql = String.replace(sql, ~S(#{@batch}), "2")

      fill = fn fill, after_id, statements ->
        case Repo.query!(sql, [after_id]).rows do
          [[nil]] -> statements
          [[last]] -> fill.(fill, last, statements + 1)
        end
      end

      # Three threads, two a statement: two statements that wrote, and the one that found no more.
      assert fill.(fill, 0, 0) == 2
      assert found(owner, "quokka") |> ids() == [kept]
      assert found(owner, "axolotl") |> ids() == [kept]
      assert found(owner, "walrus") |> ids() == [plain]
      assert [[^before, _]] = stored(renamed)
      # Again: nothing changes.
      assert fill.(fill, 0, 0) == 2
      assert found(owner, "pangolin") |> ids() == [renamed]
    end

    test "the index is there, valid, and written straight into (no pending list)" do
      assert Repo.query!("""
             SELECT i.indisvalid, c.reloptions FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
             WHERE c.relname = 'thread_search_words_index'
             """).rows == [[true, ["fastupdate=off"]]]
    end
  end

  describe "words the database cannot read, and words that only leave out" do
    test "fifty dashes and more are no 500 at any search door: they are no words" do
      owner = account("owner")
      t = thread(token(), "walrus-notes")

      agent_post("/docs", %{
        "title" => "Walrus",
        "body" => "Words.",
        "why" => "A start.",
        "questions" => ["Where is the walrus?"]
      })
      |> ok!()

      for n <- [50, 60, 190],
          q <- [
            String.duplicate("-", n),
            String.duplicate("-", n - 6) <> "walrus",
            String.duplicate("- ", div(n, 2)) <> "walrus"
          ] do
        e = URI.encode_www_form(q)

        for {door, conn} <- [
              {"people's threads", person_get(owner, "/threads?archived=all&q=" <> e)},
              {"agent's threads", agent_get("/threads?archived=all&q=" <> e)},
              {"agent's doc-questions", agent_get("/doc-questions?q=" <> e)},
              {"people's doc-questions", person_get(owner, "/doc-questions?q=" <> e)},
              {"people's docs", person_get(owner, "/docs?q=" <> e)},
              {"agent's docs", agent_get("/docs?q=" <> e)}
            ] do
          assert conn.status == 200,
                 "#{door}: #{n} #{inspect(String.slice(q, -8, 8))} -> #{conn.status} #{conn.resp_body}"
        end
      end

      # The dashes before a word are one minus, and a search of only minuses is its words.
      assert found(owner, String.duplicate("-", 60) <> "walrus") |> ids() == [t]

      assert (person_get(owner, "/docs?q=" <> String.duplicate("-", 60) <> "walrus") |> ok!())["docs"]
             |> Enum.map(& &1["slug"]) == ["walrus"]
    end

    test "what the database still refuses to read is a worded 422, and the slot is given back" do
      scope = scope()
      slots = Aveline.Chat.ThreadSearch.Slots

      raise_it = fn -> Repo.query!("SELECT websearch_to_tsquery('english', repeat('-', 60))::text", []) end
      assert slots.bounded(scope, raise_it) == {:error, :unreadable}
      assert Aveline.Docs.Search.bounded(raise_it) == {:error, :unreadable}

      assert Aveline.Docs.Search.bounded(fn -> Repo.query!("SELECT to_tsquery('simple', 'a b')::text", []) end) ==
               {:error, :unreadable}

      assert slots.held() == 0 and Aveline.Docs.SearchSlots.held() == 0

      # Anything else is still a failure, not a refusal.
      assert_raise Postgrex.Error, fn -> Aveline.Docs.Search.bounded(fn -> Repo.query!("SELECT 1 / 0", []) end) end
      assert Aveline.Docs.SearchSlots.held() == 0

      assert Aveline.Chat.People.searched({:error, :unreadable}) == {:error, {:search, :unreadable}}
    end

    test "a search of only -words is read as those words, not as every thread without them" do
      owner = account("owner")
      with_it = thread(token(), "walrus-notes")
      without = thread(token(), "ocelot-notes")

      assert found(owner, "-walrus") |> ids() == [with_it]
      assert found(owner, "-walrus -notes") |> ids() |> Enum.sort() == Enum.sort([with_it])
      assert agent_search("-walrus") |> ok!() |> ids() == [with_it]
      # With a word to find, a minus still narrows.
      assert found(owner, "notes -walrus") |> ids() == [without]
      # A negated phrase alone is the phrase; with a word to find it still leaves out.
      assert found(owner, ~s(-"walrus notes")) |> ids() == [with_it]
      assert found(owner, ~s(notes -"walrus notes")) |> ids() == [without]
      assert found(owner, ~s(""-walrus)) |> ids() == [with_it]
      assert found(owner, ~s("") <> String.duplicate("-", 60) <> "walrus") |> ids() == [with_it]
      assert found(owner, "notes --walrus") |> ids() == [without]
      assert found(owner, "notes - walrus") |> ids() == [with_it]

      agent_post("/docs", %{"title" => "Walrus", "body" => "Words.", "why" => "A start."}) |> ok!()
      agent_post("/docs", %{"title" => "Ocelot", "body" => "Words.", "why" => "A start."}) |> ok!()
      assert (agent_get("/docs?q=-walrus") |> ok!())["docs"] |> Enum.map(& &1["slug"]) == ["walrus"]

      assert (agent_get("/docs?q=" <> URI.encode_www_form(~s(-"walrus"))) |> ok!())["docs"] |> Enum.map(& &1["slug"]) ==
               ["walrus"]

      assert (agent_get("/docs?q=" <> URI.encode_www_form("words -walrus")) |> ok!())["docs"] |> Enum.map(& &1["slug"]) ==
               ["ocelot"]
    end

    test "no text a caller can send is a 500: a thousand hostile searches at the people's and the agent's doors" do
      owner = account("owner")
      thread(token(), "walrus-notes")
      # The limits are not what is under test.
      bits = [
        "-",
        "--",
        "\"",
        "'",
        "(",
        ")",
        "&",
        "|",
        "!",
        ":",
        "*",
        ":*",
        "<->",
        "<",
        ">",
        "\\",
        "%",
        "_",
        " ",
        "  ",
        "or",
        "OR",
        "and",
        "walrus",
        "a",
        "é",
        "日本",
        "\t",
        "\n",
        "\u00a0",
        "\u{E000}",
        "\u{E001}",
        "0",
        "1e9",
        "$1",
        ";",
        "--x",
        "/*",
        "''",
        "\"\"",
        "<a>",
        "@",
        "#12",
        "."
      ]

      :rand.seed(:exsss, {1, 2, 3})

      texts =
        for _ <- 1..500 do
          1..(1 + :rand.uniform(40)) |> Enum.map_join(fn _ -> Enum.random(bits) end) |> String.slice(0, 200)
        end

      scope = scope()

      for q <- texts, prefix <- [true, false] do
        run = fn fun ->
          case Aveline.Chat.ThreadSearch.Slots.bounded(scope, fun) do
            {:ok, _} -> :ok
            {:error, :unreadable} -> :ok
            other -> flunk("#{inspect(q)}: #{inspect(other)}")
          end
        end

        case Aveline.Docs.SearchRules.query(q) do
          {:ok, nil} ->
            :ok

          {:ok, asked} ->
            run.(fn -> Aveline.Chat.Store.ThreadSearch.run(scope, :people, asked, :all, prefix: prefix) end)
            run.(fn -> Aveline.Chat.Store.ThreadSearch.run(scope, :agent, asked, :open, prefix: prefix) end)
            run.(fn -> Aveline.Chat.Store.ThreadSearch.questions(scope, asked, prefix: prefix) end)
            assert match?({:ok, _}, Aveline.Docs.Search.run(scope, asked, [], prefix: prefix)), inspect(q)
            assert match?({:ok, _}, Aveline.Docs.Search.questions(scope, asked, prefix: prefix)), inspect(q)

          {:error, _} ->
            :ok
        end
      end

      # And through the doors themselves, a few.
      for q <- Enum.take(texts, 20) do
        assert person_get(owner, "/threads?q=" <> URI.encode_www_form(q)).status in [200, 422], inspect(q)
        assert agent_get("/doc-questions?q=" <> URI.encode_www_form(q)).status in [200, 422], inspect(q)
      end
    end
  end
end
