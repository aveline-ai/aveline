defmodule AvelineWeb.Workshop.AgentSearchLinesTest do
  @moduledoc """
  An agent's searches in a thread (docs/api.md, "An agent's searches in
  a thread"): a search door called with `thread_id` records what was
  searched, where and how many it found; people read it with the
  thread's messages and hear it on the thread's channel. Never a
  message: the unread counts, the bell, the list's preview and order,
  the archive card and the record, and what an agent reads all stay as
  they were. Without `thread_id` nothing is recorded; a thread the key
  only reads still gets its search and no line (`recorded: false`); a
  thread that is not there is refused before the search; a record that
  fails never breaks the search; a thread keeps a hundred.
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.SearchLines
  alias Aveline.Chat.SearchLines.Rules

  @api "/papi/workshop"

  defp read(user, t), do: person_get(user, "/threads/#{t}") |> ok!()
  defp lines(user, t), do: read(user, t)["search_events"]
  defp listing(user), do: person_get(user, "") |> ok!()
  defp bell(user), do: user |> signed_in() |> get(@api <> "/bell") |> json_response(200)

  defp say(user, t, text),
    do: person_post(user, "/threads/#{t}/messages", %{"text" => text}) |> ok!() |> Map.fetch!("message")

  defp doc!(title, questions) do
    agent_post("/docs", %{
      "title" => title,
      "body" => "Words about #{title}.",
      "why" => "A start.",
      "questions" => questions
    })
    |> ok!()
  end

  # By its full address: the case reads "/papi/workshop/agent..." as an agent's door.
  defp one(user, id),
    do:
      Phoenix.ConnTest.dispatch(
        signed_in(user),
        AvelineWeb.Endpoint,
        :get,
        "/papi/workspaces/#{slug()}/agent-searches/#{id}",
        nil
      )

  defp rows, do: Repo.query!("SELECT count(*) FROM agent_searches").rows |> hd() |> hd()

  describe "recorded" do
    test "each of the three doors, with thread_id: the words, where, the count, who, after which message" do
      owner = account("owner")
      doc!("Zoom levels", ["How far does zoom go?"])
      t = thread(token(), "Zoom on a phone")
      %{"id" => last} = say(owner, t, "How far can it zoom?")

      %{"threads" => found} = agent_get("/threads?q=zoom&archived=all&thread_id=#{t}") |> ok!()
      %{"docs" => [_]} = agent_get("/docs?q=zoom&thread_id=#{t}") |> ok!()
      %{"questions" => qs} = agent_get("/doc-questions?q=zoom&thread_id=#{t}") |> ok!()
      %{"docs" => []} = agent_get("/docs?q=nothingsuch&thread_id=#{t}") |> ok!()

      assert [a, b, c, d] = lines(owner, t)

      assert [{a["in"], a["q"], a["found"]}, {b["in"], b["q"], b["found"]}, {c["in"], c["q"], c["found"]}] ==
               [{"threads", "zoom", length(found)}, {"docs", "zoom", 1}, {"questions", "zoom", length(qs)}]

      assert length(found) == 1 and length(qs) >= 1
      assert {d["in"], d["q"], d["found"]} == {"docs", "nothingsuch", 0}

      for line <- [a, b, c, d] do
        assert line["thread_id"] == t
        assert line["after_id"] == last
        assert line["by"]["kind"] == "deployer"
        assert line["by"]["name"] == "The agent"
        assert is_integer(line["at_ms"])
      end

      assert Enum.map([a, b, c, d], & &1["id"]) == Enum.sort(Enum.map([a, b, c, d], & &1["id"]))

      # One of them, by its id (the Search Desk's banner).
      assert (one(owner, b["id"]) |> ok!())["search"] == b
      assert one(owner, 999_999_999).status == 404
      assert one(owner, "abc").status == 404
    end

    test "the answer is the door's own, byte for byte, with thread_id or without" do
      doc!("Zoom levels", ["How far does zoom go?"])
      t = thread()

      for door <- ["/threads?q=starting&archived=all", "/docs?q=zoom", "/doc-questions?q=zoom"] do
        plain = agent_get(door)
        with_thread = agent_get(door <> "&thread_id=#{t}")
        assert plain.status == 200
        strip = &Regex.replace(~r/"(ago|at|last_message_at|now)[a-z_]*":\s*("[^"]*"|\d+)/, &1, "")
        assert strip.(with_thread.resp_body) == strip.(plain.resp_body), door
      end
    end

    test "the words are cut as the search cuts them" do
      owner = account("owner")
      t = thread()
      long = Enum.map_join(1..20, " ", &"word#{&1}")
      agent_get("/docs?q=#{URI.encode_www_form("  " <> long <> " ")}&thread_id=#{t}") |> ok!()

      assert [%{"q" => q}] = lines(owner, t)
      assert q == Enum.map_join(1..16, " ", &"word#{&1}")
    end

    test "said on the thread's channel alone: no lobby activity, no inbox wake-up" do
      owner = account("owner")
      t = thread()
      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(t))
      Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
      WStore.subscribe_inbox()

      agent_get("/docs?q=zoom&thread_id=#{t}") |> ok!()

      assert_receive %Phoenix.Socket.Broadcast{event: "search_event", payload: payload}
      assert [line] = lines(owner, t)
      assert payload == line
      refute_receive %Phoenix.Socket.Broadcast{event: "activity"}, 50
      refute_receive :aveline_inbox, 10
    end
  end

  describe "not recorded" do
    test "a search without thread_id; a list that is no search; a search the door refuses" do
      owner = account("owner")
      t = thread()

      agent_get("/threads?q=starting") |> ok!()
      agent_get("/docs?q=zoom") |> ok!()
      agent_get("/doc-questions?q=zoom") |> ok!()
      # With the thread, but no search.
      agent_get("/threads?thread_id=#{t}") |> ok!()
      agent_get("/docs?thread_id=#{t}") |> ok!()
      agent_get("/doc-questions?thread_id=#{t}") |> ok!()
      agent_get("/docs?q=%20%20&thread_id=#{t}") |> ok!()
      # A search refused by its door.
      assert agent_get("/docs?q=#{String.duplicate("a", 201)}&thread_id=#{t}").status == 422
      assert agent_get("/threads?q=#{String.duplicate("a", 201)}&thread_id=#{t}").status == 422

      assert rows() == 0
      assert lines(owner, t) == []
    end

    test "a person's search with thread_id is the door alone" do
      owner = account("owner")
      t = thread()
      person_get(owner, "/docs?q=zoom&thread_id=#{t}") |> ok!()
      person_get(owner, "/doc-questions?q=zoom&thread_id=#{t}") |> ok!()
      person_get(owner, "/docs?q=zoom&thread_id=nonsense") |> ok!()
      assert rows() == 0
    end

    test "a thread that is no thread, or no id: refused before the search, nothing recorded" do
      for door <- ["/threads?q=starting", "/docs?q=zoom", "/doc-questions?q=zoom"] do
        assert agent_get(door <> "&thread_id=999999999").status == 404, door
        assert {422, "validation_failed"} = agent_get(door <> "&thread_id=abc") |> refused()
        assert {422, "validation_failed"} = agent_get(door <> "&thread_id=") |> refused()
        assert {422, "validation_failed"} = agent_get(door <> "&thread_id=0") |> refused()
        assert {422, "validation_failed"} = agent_get(door <> "&thread_id[]=1") |> refused()
      end

      assert rows() == 0
    end

    test "the rule send has: a builder only in its own thread; the deployer in any" do
      owner = account("owner")
      member = account("member")
      Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
      {:ok, %{token: key}} = mint_builder_compat("Bo", true)
      deployers = thread()
      mine = thread(key, "Mine")

      # A thread it only reads: the search answers, and says no line was left.
      for door <- ["/threads?q=starting", "/docs?q=zoom", "/doc-questions?q=zoom"] do
        plain = agent_get(door, key) |> ok!()
        answer = agent_get(door <> "&thread_id=#{deployers}", key) |> ok!()
        assert answer["recorded"] == false, door
        assert Map.delete(answer, "recorded") |> Map.keys() == Map.keys(plain), door
        assert Map.has_key?(answer, "matched"), door
        refute Map.has_key?(plain, "recorded")
      end

      # Not a search: nothing is said of a line.
      refute Map.has_key?(agent_get("/docs?thread_id=#{deployers}", key) |> ok!(), "recorded")

      assert rows() == 0
      assert lines(owner, deployers) == []

      agent_get("/docs?q=zoom&thread_id=#{mine}", key) |> ok!()
      assert [%{"by" => %{"kind" => "builder", "name" => "Bo's agent"}}] = lines(owner, mine)

      # The deployer, in the builder's thread.
      agent_get("/docs?q=crop&thread_id=#{mine}") |> ok!()
      assert [_, %{"by" => %{"kind" => "deployer"}, "q" => "crop"}] = lines(owner, mine)
    end
  end

  describe "recording never breaks the search" do
    test "a record that fails: the search answers all the same, says so, and nothing is said on the channel" do
      import ExUnit.CaptureLog
      owner = account("owner")
      doc!("Zoom levels", ["How far does zoom go?"])
      t = thread()
      # No row can be written (rolled back with the test).
      Repo.query!("ALTER TABLE agent_searches ADD CONSTRAINT never CHECK (found < 0) NOT VALID")
      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(t))

      log =
        capture_log(fn ->
          for door <- ["/threads?q=starting&archived=all", "/docs?q=zoom", "/doc-questions?q=zoom"] do
            plain = agent_get(door) |> ok!()
            answer = agent_get(door <> "&thread_id=#{t}") |> ok!()
            assert answer["recorded"] == false, door
            assert answer[String.split(door, ["/", "?"]) |> Enum.at(1) |> String.replace("doc-", "")] != nil
            assert length(Map.keys(answer)) == length(Map.keys(plain)) + 1
          end
        end)

      assert log =~ "an agent's search was not recorded"
      refute_receive %Phoenix.Socket.Broadcast{event: "search_event"}, 50
      assert lines(owner, t) == []
    end

    test "words within the door's 200 characters but over 200 code points are cut to fit, between characters" do
      owner = account("owner")
      t = thread()

      for q <- [
            String.duplicate("e\u0301", 150),
            String.duplicate("\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}", 40),
            String.duplicate("\u0915\u094D\u0937\u093F ", 99)
          ] do
        assert String.length(String.trim(q)) <= 200
        assert length(String.codepoints(q)) > 200
        plain = agent_get("/docs?q=#{URI.encode_www_form(q)}")
        assert plain.status == 200
        assert agent_get("/docs?q=#{URI.encode_www_form(q)}&thread_id=#{t}").status == 200
        refute Map.has_key?(agent_get("/doc-questions?q=#{URI.encode_www_form(q)}&thread_id=#{t}") |> ok!(), "recorded")
      end

      kept = Enum.map(lines(owner, t), & &1["q"])
      assert length(kept) == 6

      for q <- kept do
        assert length(String.codepoints(q)) <= 200
        assert String.valid?(q)
      end

      # One character longer than the table holds: nothing to keep, and the answer says so.
      huge = "a" <> String.duplicate("\u0301", 250)
      assert String.length(huge) == 1
      answer = agent_get("/docs?q=#{URI.encode_www_form(huge)}&thread_id=#{t}") |> ok!()
      assert answer["recorded"] == false
      assert length(lines(owner, t)) == 6

      # Whole characters: a hundred accented letters, twenty-eight families.
      assert hd(kept) == String.duplicate("e\u0301", 100)
      assert Enum.at(kept, 2) == String.duplicate("\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}", 28)
    end
  end

  describe "one search read a page at a time" do
    test "the same agent, words and place again within a minute is the same line, with the most it found" do
      owner = account("owner")
      t = thread()
      agent = deployer_agent()
      first = SearchLines.record(scope(), t, agent, :docs, "crop", 7)
      # The next page finds fewer (a docs search past its page finds none): the biggest page stands.
      again = SearchLines.record(scope(), t, agent, :docs, "crop", 0, true)
      assert again.id == first.id
      assert again.found == 7
      assert SearchLines.record(scope(), t, agent, :docs, "crop", 9, true).found == 9
      # Asked again whole: what it found this time, more or fewer.
      assert SearchLines.record(scope(), t, agent, :docs, "crop", 4).found == 4
      assert SearchLines.record(scope(), t, agent, :docs, "crop", 9).id == first.id
      assert [%{"q" => "crop", "found" => 9}] = lines(owner, t)

      # Another place, other words, another agent's, a message between, or a minute on: a line of its own.
      SearchLines.record(scope(), t, agent, :questions, "crop", 1)
      SearchLines.record(scope(), t, agent, :docs, "crop", 1)
      SearchLines.record(scope(), t, agent, :docs, "crops", 1)
      text(t, owner.id, "And?")
      SearchLines.record(scope(), t, agent, :docs, "crops", 1)
      Repo.query!("UPDATE agent_searches SET inserted_at = inserted_at - interval '61 seconds'")
      SearchLines.record(scope(), t, agent, :docs, "crops", 1)
      assert length(lines(owner, t)) == 6
    end

    test "through the door: two pages of one search are one line" do
      owner = account("owner")
      doc!("Zoom levels", ["How far does zoom go?"])
      t = thread()
      agent_get("/doc-questions?q=zoom&thread_id=#{t}") |> ok!()
      agent_get("/doc-questions?q=zoom&offset=20&thread_id=#{t}") |> ok!()
      agent_get("/docs?q=zoom&thread_id=#{t}") |> ok!()
      agent_get("/docs?q=zoom&before=5_7&thread_id=#{t}") |> ok!()
      assert [%{"in" => "questions"}, %{"in" => "docs", "found" => 1}] = lines(owner, t)
    end
  end

  describe "not a message" do
    test "unread, the bell, the list's preview and order, the agents' reads: none of them move" do
      owner = account("owner")
      first = thread(token(), "First")
      second = thread(token(), "Second")
      say(owner, first, "A word.")
      agent_post("/messages", %{"thread_id" => first, "text" => "The agent's answer."}) |> ok!()
      agent_post("/messages", %{"thread_id" => second, "text" => "Newest."}) |> ok!()

      cursor = WStore.latest_id()
      before_list = listing(owner)
      before_bell = bell(owner)
      before_page = read(owner, first) |> Map.delete("search_events")
      before_agent = agent_get("/threads/#{first}") |> ok!()
      before_inbox = agent_get("/inbox?after=0&wait=0") |> ok!()
      assert Enum.map(before_list["threads"], & &1["id"]) |> Enum.take(2) == [second, first]
      assert Enum.find(before_list["threads"], &(&1["id"] == first))["unread"] >= 1

      for q <- ["zoom", "crop", "starting"] do
        agent_get("/docs?q=#{q}&thread_id=#{first}") |> ok!()
        agent_get("/threads?q=#{q}&thread_id=#{first}") |> ok!()
        agent_get("/doc-questions?q=#{q}&thread_id=#{first}") |> ok!()
      end

      assert length(lines(owner, first)) == 9

      strip = fn list ->
        update_in(list["threads"], fn rows -> Enum.map(rows, &Map.drop(&1, ["ago", "now_ms"])) end)
        |> Map.drop(["now_ms"])
      end

      assert WStore.latest_id() == cursor
      assert strip.(listing(owner)) == strip.(before_list)
      assert bell(owner) == before_bell
      assert read(owner, first) |> Map.delete("search_events") == before_page
      assert agent_get("/threads/#{first}") |> ok!() == before_agent
      assert agent_get("/inbox?after=0&wait=0") |> ok!() == before_inbox
      refute inspect(before_agent) =~ "search_events"
    end

    test "an archive card stays ready and its record as written: a search is no change to the thread" do
      owner = account("owner")
      t = thread()
      person_post(owner, "/threads/#{t}/archive-card", %{}) |> ok!()

      agent_post("/archive-cards", %{"thread_id" => t, "summary" => "What it did.", "questions" => ["What did it do?"]})
      |> ok!()

      card = fn -> read(owner, t)["messages"] |> Enum.map(& &1["archive"]) |> Enum.reject(&is_nil/1) |> List.last() end
      ready = card.()
      assert ready["state"] == "ready"

      agent_get("/docs?q=zoom&thread_id=#{t}") |> ok!()
      agent_get("/threads?q=starting&archived=all&thread_id=#{t}") |> ok!()

      assert card.() == ready

      # The tap with the card as it was read before the searches: not `changed`.
      person_post(owner, "/threads/#{t}/archive-cards/#{ready["id"]}/answer", %{
        "answer" => "archive",
        "at" => ready["at"]
      })
      |> ok!()

      page = read(owner, t)
      assert page["thread"]["archived"]
      assert %{"summary" => "What it did.", "questions" => ["What did it do?"]} = page["record"]
      assert length(page["search_events"]) == 2
    end
  end

  describe "bounds and pages" do
    test "a thread keeps a hundred: the oldest are dropped, another thread's are left alone" do
      t = thread()
      other = thread(token(), "Other")
      agent = deployer_agent()
      kept = SearchLines.record(scope(), other, agent, :docs, "kept", 1)

      for n <- 1..(Rules.keep() + 5), do: SearchLines.record(scope(), t, agent, :docs, "q#{n}", n)

      held = SearchLines.lines(scope(), t, nil, nil)
      assert length(held) == Rules.keep()
      assert hd(held).q == "q6"
      assert List.last(held).q == "q#{Rules.keep() + 5}"
      assert [%{id: id}] = SearchLines.lines(scope(), other, nil, nil)
      assert id == kept.id
      assert rows() == Rules.keep() + 1
    end

    test "a thread that is gone records nothing" do
      assert SearchLines.record(scope(), 999_999_999, deployer_agent(), :docs, "q", 1) == nil
      assert rows() == 0
    end

    test "every search stands on exactly one page of its thread" do
      owner = account("owner")
      t = thread()
      agent = deployer_agent()
      size = Aveline.Chat.People.page_size()
      SearchLines.record(scope(), t, agent, :docs, "before any person spoke", 1)

      for n <- 1..(size + 10) do
        text(t, owner.id, "Message #{n}.")
        if rem(n, 7) == 0, do: SearchLines.record(scope(), t, agent, :docs, "after #{n}", n)
      end

      SearchLines.record(scope(), t, agent, :threads, "the last", 0)

      newest = read(owner, t)
      assert newest["more"]
      older = person_get(owner, "/threads/#{t}?before=#{hd(newest["messages"])["id"]}") |> ok!()
      refute older["more"]

      on = fn page -> Enum.map(page["search_events"], & &1["q"]) end
      all = Enum.map(SearchLines.lines(scope(), t, nil, nil), & &1.q)
      assert on.(older) ++ on.(newest) == all
      assert hd(on.(older)) == "before any person spoke"
      assert List.last(on.(newest)) == "the last"
      assert on.(older) -- on.(newest) == on.(older)

      # Each stands after a message of its own page (or before the first).
      for {page, floor} <- [{older, 0}, {newest, hd(newest["messages"])["id"]}], line <- page["search_events"] do
        assert line["after_id"] >= floor
        assert line["after_id"] <= List.last(page["messages"])["id"]
      end
    end
  end
end
