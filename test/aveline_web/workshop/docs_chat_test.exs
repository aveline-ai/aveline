defmodule AvelineWeb.Workshop.DocsChatTest do
  @moduledoc """
  Ported from the Workshop's `Workshop.Web.DocsChatTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). Dropped: the `#query:` reference resolving (saved queries arrive in PR 6: it stays words, and the test no longer makes a query).

  Docs in the chat (docs/workshop.md, "Docs in the chat"): `#doc:`,
  `#view:` and `#query:` references resolved on people's wire (current
  titles; nothing for what is gone), where a doc is mentioned, a doc's
  change as a quiet line in a thread (collapsed, never a message, a bell,
  an unread or an agent's line; the same thread rule as `send`), the
  questions a doc answers and the search that finds them, and the chart
  block's preview words.
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.Rules

  @api "/papi/workshop"

  defp new_thread(user, text) do
    user |> signed_in() |> post(@api <> "/threads", %{"text" => text}) |> json_response(200)
  end

  defp say(user, thread_id, text) do
    user
    |> signed_in()
    |> post(@api <> "/threads/#{thread_id}/messages", %{"text" => text})
    |> json_response(200)
    |> Map.fetch!("message")
  end

  defp read(user, thread_id),
    do: user |> signed_in() |> get(@api <> "/threads/#{thread_id}") |> json_response(200)

  defp doc!(title, extra \\ %{}) do
    agent_post(
      "/docs",
      Map.merge(%{"title" => title, "body" => "Words.", "why" => "A start."}, extra)
    )
    |> ok!()
    |> Map.fetch!("doc")
  end

  describe "references" do
    test "#doc:, #view: and #query: where a thread reference may stand; each once, in order" do
      assert Rules.links("see #doc:on-call and #view:work-board, #query:by-day.") ==
               [{"doc", "on-call"}, {"view", "work-board"}, {"query", "by-day"}]

      assert Rules.links("a#doc:x #doc:Bad #doc:x- #docs:x #doc: #doc:x #doc:x") == [{"doc", "x"}]
      assert Rules.links(nil) == []
    end

    test "people's wire carries each reference that exists with its title now; the gone stay words" do
      owner = account("owner")
      doc = doc!("On call")
      _ = doc!("Gone soon") |> then(&agent_post("/docs/#{&1["slug"]}/delete", %{"why" => "Old."}))

      _ =
        person_post(owner, "/doc-views", %{"name" => "Work board"})
        |> ok!()

      # v2: saved queries arrive in PR 6, so `#query:by-day` stays words.
      here = new_thread(owner, "Here")["thread"]["id"]

      said =
        say(
          owner,
          here,
          "see #doc:#{doc["slug"]}, #view:work-board, #query:by-day, #doc:gone-soon and #doc:nothing"
        )

      assert [
               %{"kind" => "doc", "key" => "on-call", "title" => "On call"},
               %{"kind" => "view", "key" => "work-board", "title" => "Work board"}
             ] = said["links"]

      # Retitled: the next read shows the new title.
      _ =
        agent_post("/docs/on-call", %{
          "base" => 1,
          "title" => "Who is on call",
          "why" => "Clearer."
        })
        |> ok!()

      [_, line] = read(owner, here)["messages"]
      assert hd(line["links"])["title"] == "Who is on call"

      # The agent reads the words as written.
      thread = agent_get("/threads/#{here}") |> ok!()
      assert List.last(thread["messages"])["text"] =~ "#doc:on-call"
      refute Map.has_key?(List.last(thread["messages"]), "links")
    end

    test "a doc's page lists the threads and releases that mention it, newest first; agents' reads do not" do
      owner = account("owner")
      doc = doc!("Runbook")
      a = new_thread(owner, "First")["thread"]["id"]
      b = new_thread(owner, "Second")["thread"]["id"]
      say(owner, a, "#doc:runbook")
      say(owner, a, "again #doc:runbook")
      say(owner, b, "#doc:runbook")

      _ =
        agent_post("/releases", %{
          "version" => "v7",
          "sha" => String.duplicate("a1", 20),
          "text" => "Ships #doc:#{doc["slug"]}."
        })
        |> ok!()

      page = person_get(owner, "/docs/runbook") |> ok!()

      assert Enum.map(page["doc"]["mentions"], &{&1["kind"], &1["id"] || &1["version"]}) == [
               {"release", "v7"},
               {"thread", b},
               {"thread", a}
             ]

      releases = person_get(owner, "/releases") |> ok!()

      assert [%{"kind" => "doc", "key" => "runbook", "title" => "Runbook"}] =
               hd(releases["releases"])["links"]

      refute Map.has_key?((agent_get("/docs/runbook") |> ok!())["doc"], "mentions")
    end

    test "doc-links lists what a reference may name, for the picker" do
      owner = account("owner")
      doc!("Pricing")
      links = person_get(owner, "/doc-links") |> ok!()
      assert Enum.any?(links["docs"], &(&1["slug"] == "pricing" and &1["title"] == "Pricing"))
      assert is_list(links["views"]) and is_list(links["queries"])
    end
  end

  describe "a doc's change in a thread" do
    test "one quiet line, collapsed while nothing is written between; never a message, a bell or an unread" do
      owner = account("owner")
      t = thread()
      cursor = WStore.latest_id()
      owner |> signed_in() |> post(@api <> "/threads/#{t}/read", %{"message_id" => 0})
      bell = owner |> signed_in() |> get(@api <> "/bell") |> json_response(200)
      listed = fn -> Enum.find(read_list(owner), &(&1["id"] == t)) end
      before = listed.()

      doc = doc!("Pricing", %{"thread" => t})

      for n <- 1..2 do
        _ =
          agent_post("/docs/pricing", %{
            "base" => n,
            "body" => "Words #{n}.",
            "why" => "Change #{n}.",
            "thread" => t
          })
          |> ok!()
      end

      page = read(owner, t)
      assert [line] = page["doc_events"]
      assert line["doc"] == %{"slug" => doc["slug"], "title" => "Pricing"}
      assert line["changes"] == 3
      assert line["why"] == "Change 2."
      assert line["change"] == "created"
      assert line["by"]["name"] == "The agent"
      assert length(page["messages"]) == 1

      # No message, no bell, no unread, nothing for an agent's wait.
      assert WStore.latest_id() == cursor

      assert (owner |> signed_in() |> get(@api <> "/bell") |> json_response(200))["unread"] ==
               bell["unread"]

      assert listed.()["unread"] == before["unread"]

      # A message between: the next change is a line of its own.
      say(owner, t, "Thanks.")

      _ =
        agent_post("/docs/pricing/questions", %{
          "add" => "What does it cost?",
          "why" => "Asked.",
          "thread" => t
        })
        |> ok!()

      assert [%{"changes" => 3}, %{"changes" => 1, "change" => "updated"}] =
               read(owner, t)["doc_events"]
    end

    test "the same thread rule as send: a builder only in its own; a person never; nothing written when refused" do
      owner = account("owner")
      member = account("member")
      Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
      {:ok, %{token: token}} = mint_builder_compat("Bo", true)
      deployers = thread()
      mine = thread(token, "Mine")

      assert {403, "not_your_thread"} =
               agent_post(
                 "/docs",
                 %{"title" => "Nope", "body" => "b", "why" => "w", "thread" => deployers},
                 token
               )
               |> refused()

      refute DStore.current("nope")

      assert %{"doc" => _} =
               agent_post(
                 "/docs",
                 %{"title" => "Yes", "body" => "b", "why" => "w", "thread" => mine},
                 token
               )
               |> ok!()

      assert [%{"by" => %{"name" => "Bo's agent"}}] = read(owner, mine)["doc_events"]

      assert {422, _} =
               person_post(owner, "/docs", %{
                 "title" => "Mine",
                 "body" => "b",
                 "why" => "w",
                 "thread" => mine
               })
               |> refused()

      assert {404, _} =
               agent_post("/docs", %{
                 "title" => "Nowhere",
                 "body" => "b",
                 "why" => "w",
                 "thread" => 999_999
               })
               |> refused()
    end
  end

  defp read_list(user),
    do: (user |> signed_in() |> get(@api) |> json_response(200))["threads"]

  describe "questions a doc answers" do
    test "added and removed as versions with a why; checked; found by search with the question it matched" do
      owner = account("owner")
      doc!("Signups")

      assert %{"doc" => %{"questions" => ["How many users signed up last week?"], "version" => 2}} =
               agent_post("/docs/signups/questions", %{
                 "add" => " How many users signed up last week? ",
                 "why" => "Asked in a thread."
               })
               |> ok!()

      assert {422, _} =
               agent_post("/docs/signups/questions", %{
                 "add" => "How many users signed up last week?",
                 "why" => "w"
               })
               |> refused()

      assert {422, _} =
               agent_post("/docs/signups/questions", %{
                 "add" => String.duplicate("x", 141),
                 "why" => "w"
               })
               |> refused()

      assert {422, _} =
               agent_post("/docs/signups/questions", %{"remove" => "Never asked", "why" => "w"})
               |> refused()

      # A person's whole save carries them too.
      assert %{"doc" => %{"questions" => ["Who signs up?", "Why?"]}} =
               person_post(owner, "/docs/signups", %{
                 "base" => 2,
                 "questions" => ["Who signs up?", "Why?", "Why?"],
                 "why" => "Mine."
               })
               |> ok!()

      too_many = for i <- 1..21, do: "Q#{i}?"

      assert {422, _} =
               person_post(owner, "/docs/signups", %{
                 "base" => 3,
                 "questions" => too_many,
                 "why" => "w"
               })
               |> refused()

      _ =
        agent_post("/docs/signups/questions", %{
          "add" => "How many users signed up?",
          "why" => "w"
        })
        |> ok!()

      # The words of a question, in any order and case: the doc, and the question.
      found = agent_get("/docs?q=" <> URI.encode_www_form("users SIGNED")) |> ok!()

      assert [%{"slug" => "signups", "question" => "How many users signed up?"}] =
               found["answers"]

      assert Enum.any?(found["docs"], &(&1["slug"] == "signups"))

      # Restore brings an old version's questions back.
      _ = agent_post("/docs/signups/restore", %{"version" => 2, "why" => "Back."}) |> ok!()

      assert (agent_get("/docs/signups") |> ok!())["doc"]["questions"] == [
               "How many users signed up last week?"
             ]

      # A word no question holds: no answers.
      assert (agent_get("/docs?q=zebra") |> ok!())["answers"] == []
    end
  end

  test "a preview shows a reference as its title, or its bare slug; never #doc:" do
    assert Rules.preview_words("See #doc:pricing and #view:board.", %{
             {"doc", "pricing"} => "Pricing"
           }) ==
             "See Pricing and board."

    owner = account("owner")
    doc!("Pricing")
    t = new_thread(owner, "Here")["thread"]["id"]
    say(owner, t, "It is in #doc:pricing now")
    [line] = Enum.filter(read_list(owner), &(&1["id"] == t))
    assert line["preview"]["text"] == "It is in pricing now"
  end

  test "a doc's read resolves the references in its own text, for people" do
    owner = account("owner")
    doc!("Pricing")
    doc!("Plans", %{"body" => "See #doc:pricing and #doc:nothing."})

    assert [%{"kind" => "doc", "key" => "pricing", "title" => "Pricing"}] =
             (person_get(owner, "/docs/plans") |> ok!())["doc"]["links"]
  end

  test "no agent door answers a resolved title: messages, releases and docs carry the words alone" do
    owner = account("owner")
    doc!("Pricing")
    t = new_thread(owner, "Here")["thread"]["id"]
    say(owner, t, "ship #doc:pricing")

    written =
      agent_post("/releases", %{
        "version" => "v9",
        "sha" => String.duplicate("b2", 20),
        "text" => "Ships #doc:pricing."
      })
      |> ok!()

    doc!("Plans", %{"body" => "See #doc:pricing."})

    answers = [
      written,
      agent_get("/releases") |> ok!(),
      agent_get("/threads/#{t}") |> ok!(),
      agent_get("/docs/plans") |> ok!(),
      agent_get("/inbox?after=0&wait=0") |> ok!()
    ]

    for a <- answers, do: refute(Jason.encode!(a) =~ ~s("links"), Jason.encode!(a))
  end

  test "a chart block is [chart: name] in a preview" do
    assert Rules.preview_words("Here:\n```chart\nquery: signups-by-day\ndraw: line\n```\nDone.") ==
             "Here:\n[chart: signups-by-day]\nDone."
  end
end
