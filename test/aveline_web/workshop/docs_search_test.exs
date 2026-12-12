defmodule AvelineWeb.Workshop.DocsSearchTest do
  @moduledoc """
  Ported from the Workshop's `Workshop.Web.DocsSearchTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). Dropped: "the language" (the `search_language` config is gone: English is fixed) and "out of time: 429 search_slow" (it lowered `search_timeout_ms`, which is gone: the timeout is a fixed 2000 ms).

  Searching the docs (docs/workshop.md, "Searching the docs"): words that
  forgive their forms, ranking a person would expect (a question, then
  the title, the summary, the body), any word when no doc holds every
  word (`matched`), what matched with the words marked safely, the
  questions alone, a section read alone, the language setting's
  allow-list, and who may ask.
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Docs.Sections
  alias Aveline.Docs.SearchRules, as: Search

  @api "/papi/workshop"

  defp doc!(title, extra) do
    agent_post(
      "/docs",
      Map.merge(%{"title" => title, "body" => "Words.", "why" => "A start."}, extra)
    )
    |> ok!()
    |> Map.fetch!("doc")
  end

  defp ask!(slug, question) do
    agent_post("/docs/#{slug}/questions", %{"add" => question, "why" => "Asked."}) |> ok!()
  end

  defp search(q, extra \\ ""),
    do: agent_get("/docs?q=" <> URI.encode_www_form(q) <> extra) |> ok!()

  defp slugs(answer), do: Enum.map(answer["docs"], & &1["slug"])

  # Parts back to text with the marked words in brackets.
  defp marked(parts) do
    parts
    |> Enum.with_index()
    |> Enum.map_join(fn {p, i} -> if rem(i, 2) == 1, do: "[" <> p <> "]", else: p end)
  end

  describe "words forgive their forms" do
    test "\"approves a deploy\" finds the question \"Who can approve a deploy?\"" do
      doc!("Shipping", %{"body" => "Cards and taps."})
      ask!("shipping", "Who can approve a deploy?")
      doc!("Mail", %{"body" => "Postmark sends it."})

      found = search("who approves a deploy")
      assert found["matched"] == "all"
      assert [%{"slug" => "shipping"} = hit] = found["docs"]
      assert hit["matched_in"] == ["question"]

      assert [%{"text" => "Who can approve a deploy?", "parts" => parts}] =
               hit["matched_questions"]

      assert marked(parts) == "Who can [approve] a [deploy]?"

      # The old field still answers, for clients before 0.13.1.
      assert found["answers"] == [
               %{
                 "slug" => "shipping",
                 "title" => "Shipping",
                 "question" => "Who can approve a deploy?"
               }
             ]

      assert found["note"] == Aveline.Docs.Rules.note()
      assert found["more"] == nil
    end

    test "quotes and minus as a person types them" do
      doc!("Rollbacks", %{"body" => "Revert the machine, then roll back the database."})
      doc!("Restarts", %{"body" => "Restart the machine."})

      assert slugs(search("machine -database")) == ["restarts"]
      assert slugs(search(~s("roll back"))) == ["rollbacks"]
    end
  end

  describe "ranking" do
    test "a question beats the title, the title the summary, the summary the body" do
      doc!("Body one", %{"body" => "How the zephyr runs."})
      doc!("Summary one", %{"summary" => "All about the zephyr.", "body" => "x"})
      doc!("Zephyr", %{"body" => "x"})
      doc!("Question one", %{"body" => "x"})
      ask!("question-one", "What is the zephyr?")

      found = search("zephyr")
      assert slugs(found) == ["question-one", "zephyr", "summary-one", "body-one"]

      assert Enum.map(found["docs"], &hd(&1["matched_in"])) ==
               ["question", "title", "summary", "body"]
    end

    test "every word in one field beats the words spread across a doc" do
      doc!("Spread", %{"summary" => "Billing.", "body" => "Refunds."})
      doc!("Together", %{"body" => "Billing refunds happen weekly."})

      assert slugs(search("billing refunds")) == ["together", "spread"]
    end
  end

  describe "any word when no doc holds every word" do
    test "the fallback says so, and finds each doc holding a word" do
      doc!("Deploys", %{"body" => "Run the gate."})
      doc!("Mail", %{"body" => "Postmark."})

      found = search("deploys zebra")
      assert found["matched"] == "any"
      assert slugs(found) == ["deploys"]

      none = search("zebra giraffe")
      assert none["matched"] == "any"
      assert none["docs"] == []
    end

    test "stop words alone, punctuation alone, long words: an empty answer, never a 500" do
      doc!("Deploys", %{"body" => "Run the gate."})

      for q <- ["the of and", "?!... ---", "\"\"\"", "-", "or or or", String.duplicate("a", 200)] do
        found = search(q)
        assert found["docs"] == [], q
      end

      many = Enum.map_join(1..40, " ", &"w#{&1}")
      assert String.length(many) <= 200
      assert search(many)["docs"] == []

      assert {422, "validation_failed"} =
               agent_get("/docs?q=" <> String.duplicate("x", 201)) |> refused()
    end
  end

  describe "snippets" do
    test "up to two, about twenty words, under their heading, the words marked" do
      body = """
      Intro words that say nothing much at all.

      ## Rolling back

      When a deploy fails, the owner rolls back to the previous release and says so in the thread.

      ## Other things

      Unrelated words about mail and Postmark and nothing else of note here at all.

      ### Deep

      A second rollback happens rarely, and only after a deploy check fails twice.
      """

      doc!("Releases", %{"body" => body})
      [hit] = search("rollback deploy")["docs"]
      assert "body" in hit["matched_in"]
      assert length(hit["snippets"]) in 1..2

      for s <- hit["snippets"] do
        assert s["heading"] in ["Rolling back", "Deep"]
        assert s["text"] == Enum.join(s["parts"])
        assert length(String.split(s["text"])) <= 30
      end

      assert Enum.any?(hit["snippets"], &(marked(&1["parts"]) =~ "[deploy]"))
      assert Enum.any?(hit["snippets"], &(marked(&1["parts"]) =~ ~r/\[roll(s|back)\]/))
    end

    test "a body with no headings: a snippet with no heading" do
      doc!("Flat", %{"body" => "Just one paragraph about the canary, nothing more."})
      [hit] = search("canary")["docs"]
      assert [%{"heading" => nil, "parts" => parts}] = hit["snippets"]
      assert marked(parts) =~ "[canary]"
    end

    test "hostile text: the delimiter, HTML and very long lines neither inject nor mis-mark" do
      open = <<0xE000::utf8>>
      close = <<0xE001::utf8>>
      frag = <<0xE002::utf8>>

      body =
        "# Head#{open}er\n" <>
          "Watch the #{open}falcon#{close} and <script>alert(1)</script> <b>bold</b> falcon " <>
          "#{frag} more " <>
          String.duplicate("long", 3000) <>
          " falcon end\n" <>
          String.duplicate("filler ", 5000) <> "falcon"

      doc!("Hostile #{open}title", %{"body" => body})
      ask!("hostile-title", "Where is the #{close}falcon#{open}?")

      [hit] = search("falcon")["docs"]

      for s <- hit["snippets"] do
        refute s["text"] =~ open
        refute s["text"] =~ close
        refute s["text"] =~ frag
        assert String.length(s["text"]) <= 241
        # The marked places hold only the searched word.
        marks = s["parts"] |> Enum.drop(1) |> Enum.take_every(2)
        assert Enum.all?(marks, &(String.downcase(&1) == "falcon")), inspect(s["parts"])
        assert s["heading"] in [nil, "Header"]
      end

      [q] = hit["matched_questions"]
      assert q["text"] == "Where is the falcon?"
      assert marked(q["parts"]) == "Where is the [falcon]?"

      # Text stays text: whatever survives of the HTML is plain words in parts.
      json = Jason.encode!(hit)
      refute json =~ "<mark"
    end
  end

  describe "what never matches" do
    test "a superseded version and a deleted doc" do
      doc!("Pelican", %{"body" => "The old words about kestrels."})

      _ =
        agent_post("/docs/pelican", %{
          "base" => 1,
          "body" => "New words about herons.",
          "why" => "Rewritten."
        })
        |> ok!()

      assert search("kestrels")["docs"] == []
      assert slugs(search("herons")) == ["pelican"]

      _ = agent_post("/docs/pelican/delete", %{"why" => "Gone."}) |> ok!()
      assert search("herons")["docs"] == []
      assert (agent_get("/doc-questions?q=herons") |> ok!())["questions"] == []
    end
  end

  describe "the questions alone" do
    test "matched with forgiving words, each with its doc; without words every question by doc" do
      doc!("Deploys", %{"body" => "b"})
      ask!("deploys", "How do we deploy?")
      ask!("deploys", "Who can approve a deploy?")
      doc!("Mail", %{"body" => "Deploy words in the body do not count here."})
      ask!("mail", "Which service sends mail?")

      found = agent_get("/doc-questions?q=deploying") |> ok!()
      assert found["matched"] == "all"
      assert found["note"] == Aveline.Docs.Rules.note()

      assert found["questions"] |> Enum.map(& &1["question"]) |> Enum.sort() ==
               ["How do we deploy?", "Who can approve a deploy?"]

      assert Enum.all?(
               found["questions"],
               &(&1["slug"] == "deploys" and &1["title"] == "Deploys")
             )

      any = agent_get("/doc-questions?q=" <> URI.encode_www_form("mail zebra")) |> ok!()
      assert any["matched"] == "any"
      assert [%{"question" => "Which service sends mail?", "slug" => "mail"}] = any["questions"]

      all = agent_get("/doc-questions") |> ok!()

      assert all["docs"] == [
               %{
                 "slug" => "deploys",
                 "title" => "Deploys",
                 "questions" => ["How do we deploy?", "Who can approve a deploy?"]
               },
               %{
                 "slug" => "mail",
                 "title" => "Mail",
                 "questions" => ["Which service sends mail?"]
               }
             ]

      assert all["more"] == nil
    end

    test "every question pages by doc, fifty a page" do
      Repo.query!(
        "INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, why, actor_kind, actor_agent, inserted_at, questions) " <>
          "SELECT nextval('docs_id_seq'), $1::text::uuid, currval('docs_id_seq'), 1, 'q' || g, 'Q ' || lpad(g::text, 3, '0'), " <>
          "'b', 'w', 'deployer', $2, now() AT TIME ZONE 'UTC', ARRAY['Question ' || g || '?'] FROM generate_series(1, 55) g",
        [workspace_id(), deployer_id()]
      )

      first = agent_get("/doc-questions") |> ok!()
      assert length(first["docs"]) == 50
      assert first["more"] == "50"
      second = agent_get("/doc-questions?offset=50") |> ok!()
      assert length(second["docs"]) == 5
      assert second["more"] == nil
    end
  end

  describe "a section read alone" do
    test "the section under a heading, subsections included; a heading not found names the headings" do
      body = """
      Intro.

      ## Deploying

      Run the gate.

      ### Rollback

      Revert.

      ## Mail ##

      Postmark.
      """

      doc!("Ops", %{"body" => body})

      s = agent_get("/docs/ops?section=deploying") |> ok!()
      assert s["note"] == Aveline.Docs.Rules.note()

      assert %{
               "slug" => "ops",
               "title" => "Ops",
               "version" => 1,
               "heading" => "Deploying",
               "level" => 2,
               "text" => "## Deploying\n\nRun the gate.\n\n### Rollback\n\nRevert."
             } = s["section"]

      assert (agent_get("/docs/ops?section=Mail") |> ok!())["section"]["text"] ==
               "## Mail ##\n\nPostmark."

      # The start of one heading is enough when only one starts so.
      assert (agent_get("/docs/ops?section=roll") |> ok!())["section"]["heading"] == "Rollback"

      conn = agent_get("/docs/ops?section=Billing")
      assert {422, "validation_failed"} = refused(conn)
      assert Jason.decode!(conn.resp_body)["error"]["message"] =~ "Deploying; Rollback; Mail"

      doc!("Flat", %{"body" => "No headings."})
      assert {422, _} = agent_get("/docs/flat?section=x") |> refused()

      # The whole read is unchanged.
      assert (agent_get("/docs/ops") |> ok!())["doc"]["body"] == body
    end

    test "a # line inside a fenced code block is code, not a heading: snippets and the section read agree" do
      body = """
      ## Deploying

      Run these:

      ```sh
      # build the release first
      mix release
      ```

      ~~~
      # still code
      ~~~

      Then watch the gauges.

      ## Mail

      Postmark.
      """

      doc!("Fenced", %{"body" => body})

      [hit] = search("gauges")["docs"]
      assert [%{"heading" => "Deploying"}] = hit["snippets"]

      [hit] = search("release")["docs"]
      assert Enum.all?(hit["snippets"], &(&1["heading"] == "Deploying"))

      text = (agent_get("/docs/fenced?section=Deploying") |> ok!())["section"]["text"]
      assert text =~ "# build the release first"
      assert text =~ "Then watch the gauges."
      refute text =~ "Postmark"

      conn = agent_get("/docs/fenced?section=" <> URI.encode_www_form("build the release first"))
      assert {422, _} = refused(conn)
      assert Jason.decode!(conn.resp_body)["error"]["message"] =~ "Its headings: Deploying; Mail"

      assert Sections.headings(body) == [{2, "Deploying"}, {2, "Mail"}]
      assert Sections.headings("```\n# a\n```\n# b\n   ~~~\n# c") == [{1, "b"}]
    end

    test "Sections: the same heading rule as the snippets" do
      assert Sections.heading_of("## Two ##") == {2, "Two"}
      assert Sections.heading_of("#nospace") == nil
      assert Sections.heading_of("####### seven") == nil
      assert Sections.headings("# A\ntext\n  # indented\n### B\r") == [{1, "A"}, {3, "B"}]
    end
  end

  describe "a view's search" do
    test "matches as the docs search does: word forms, questions and tags" do
      owner = account("owner")
      doc!("Shipping", %{"body" => "Cards."})
      ask!("shipping", "Who can approve a deploy?")
      doc!("Mail", %{"body" => "Postmark."})
      _ = person_post(owner, "/doc-views", %{"name" => "All of it"}) |> ok!()

      found =
        agent_get("/docs?view=all-of-it&q=" <> URI.encode_www_form("approves deploys")) |> ok!()

      assert slugs(found) == ["shipping"]
      assert found["count"] == 1
      assert (agent_get("/docs?view=all-of-it&q=postmark") |> ok!())["count"] == 1
      assert (agent_get("/docs?view=all-of-it&q=the") |> ok!())["count"] == 0
    end
  end

  describe "the page's as-you-type box" do
    test "prefix=1 matches the last, unfinished word as a prefix" do
      doc!("Deployments", %{"body" => "How deployments go."})
      assert search("deplo")["docs"] == []
      assert slugs(search("deplo", "&prefix=1")) == ["deployments"]
      # A space after it: a finished word, no prefix.
      assert search("deplo ", "&prefix=1")["docs"] == []
    end
  end

  describe "who may search" do
    test "people and both kinds of agent; anybody else the unknown answer" do
      owner = account("owner")
      member = account("member")
      plain = account(nil)
      doc!("Deploys", %{"body" => "Run the gate."})
      ask!("deploys", "How do we deploy?")

      Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
      {:ok, %{token: token}} = mint_builder_compat("Bo", true)

      for path <- [
            "/docs?q=gate",
            "/doc-questions?q=deploy",
            "/doc-questions",
            "/docs/deploys?section=x"
          ] do
        expected = if path =~ "section", do: 422, else: 200
        assert person_get(owner, path).status == expected, path
        assert person_get(member, path).status == expected, path
        assert agent_get(path).status == expected, path
        assert agent_get(path, token).status == expected, path

        for conn <- [guest(), signed_in(plain), signed_in(owner, viewing: true)] do
          assert unknown_answer(fn ->
                   conn
                   |> Phoenix.ConnTest.recycle()
                   |> Phoenix.ConnTest.dispatch(@endpoint, :get, @api <> path, nil)
                 end) == {:unknown, 404},
                 path
        end
      end

      # People's answer has no note.
      refute Map.has_key?(person_get(owner, "/docs?q=gate") |> ok!(), "note")
    end
  end

  describe "a search's limits" do
    test "60 searches a minute for each caller, people and both kinds of agent; a plain list is free" do
      owner = account("owner")
      member = account("member")
      doc!("Deploys", %{"body" => "Run the gate."})
      ask!("deploys", "How do we deploy?")
      Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
      {:ok, %{token: token}} = mint_builder_compat("Bo", true)
      _ = person_post(owner, "/doc-views", %{"name" => "Everything"}) |> ok!()

      callers = [
        {"owner", &person_get(owner, &1)},
        {"deployer", &agent_get(&1)},
        {"builder", &agent_get(&1, token)}
      ]

      for {name, get} <- callers do
        # Each search door counts against the same minute.
        doors = ["/docs?q=gate", "/doc-questions?q=deploy", "/docs?view=everything&q=gate"]

        for i <- 1..Aveline.Docs.Search.per_minute() do
          assert get.(Enum.at(doors, rem(i, 3))).status == 200, "#{name} #{i}"
        end

        conn = get.("/docs?q=gate")
        assert {429, "search_limited"} = refused(conn), name
        assert Jason.decode!(conn.resp_body)["error"]["message"] =~ "60 searches a minute"
        assert {429, "search_limited"} = refused(get.("/doc-questions?q=gate")), name

        # Reading without a search is not a search.
        assert get.("/docs").status == 200
        assert get.("/doc-questions").status == 200
        assert get.("/docs/deploys").status == 200
      end

      # Another person's minute is their own.
      assert person_get(member, "/docs?q=gate").status == 200
    end

    test "two searches at once a node; a third waits briefly, then 429 search_busy" do
      doc!("Deploys", %{"body" => "Run the gate."})
      assert Aveline.Docs.SearchSlots.per_node() == 2
      parent = self()

      holders =
        for _ <- 1..2 do
          spawn(fn ->
            {:ok, _} = Aveline.Docs.SearchSlots.acquire()
            send(parent, :held)

            receive do
              :go -> :ok
            end
          end)
        end

      for _ <- holders, do: assert_receive(:held)

      started = System.monotonic_time(:millisecond)
      assert {429, "search_busy"} = agent_get("/docs?q=gate") |> refused()

      assert System.monotonic_time(:millisecond) - started >=
               Aveline.Docs.SearchSlots.wait_ms() - 30

      assert {429, "search_busy"} = agent_get("/doc-questions?q=gate") |> refused()

      # A holder that ends gives its slot back.
      for h <- holders, do: send(h, :go)
      wait_until(fn -> Aveline.Docs.SearchSlots.held() == 0 end)
      assert slugs(search("gate")) == ["deploys"]
      assert Aveline.Docs.SearchSlots.held() == 0
    end
  end

  defp wait_until(fun, tries \\ 100) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("never came true")
      true -> Process.sleep(10) && wait_until(fun, tries - 1)
    end
  end

  describe "parts" do
    test "a mark left open or a stray close is dropped; parts start plain" do
      o = <<0xE000::utf8>>
      c = <<0xE001::utf8>>
      assert Search.parts("a #{o}b#{c} c") == ["a ", "b", " c"]
      assert Search.parts("#{o}b#{c}") == ["", "b", ""]
      assert Search.parts("x#{c}y") == ["xy"]
      assert Search.parts("a\n\n  b") == ["a b"]
      assert Search.parts(String.duplicate("z", 500), 10) == [String.duplicate("z", 10) <> "…"]
    end

    test "words: cut to sixteen, any word plain, the prefix only on an unfinished word" do
      w = Search.words(Enum.map_join(1..20, " ", &"w#{&1}"))
      assert length(String.split(w.all)) == 16
      assert Search.words(~s(deploy -mail "roll back" or)).any == "deploy or roll or back"
      assert %{last: "dep", head: "how to"} = Search.words("how to dep", prefix: true)
      assert %{last: nil} = Search.words("how to dep ", prefix: true)
      assert %{last: nil} = Search.words(~s("how to dep), prefix: true)
      assert %{last: nil} = Search.words("how to dep")
    end
  end
end
