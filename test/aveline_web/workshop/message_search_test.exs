defmodule AvelineWeb.Workshop.MessageSearchTest do
  @moduledoc """
  Searching everything (docs/api.md, "Searching everything"): a
  message's stored words and every write that changes them; the one
  search over docs, threads and messages, its order, its filters and
  its typed forms; who is never given an aside (found, counted or
  quoted); the agent's `threads?q=` finding threads by their messages;
  a thread opened at a message, and its matching messages in order.
  The searches a person really makes are
  `AvelineWeb.Workshop.SearchQualityTest`.
  """
  use AvelineWeb.WorkshopCase, async: false

  defp search(user, q, extra \\ ""), do: person_get(user, "/search?q=" <> URI.encode_www_form(q) <> extra)
  defp found(user, q, extra \\ ""), do: search(user, q, extra) |> ok!()

  defp agent_found(q, key \\ token()),
    do: agent_get("/threads?q=" <> URI.encode_www_form(q) <> "&archived=all", key) |> ok!()

  defp say(user, thread, text),
    do: person_post(user, "/threads/#{thread}/messages", %{"text" => text}) |> ok!() |> get_in(["message", "id"])

  defp agent_say(thread, text, key \\ token()),
    do: agent_post("/messages", %{"thread_id" => thread, "text" => text}, key) |> ok!() |> get_in(["message", "id"])

  defp doc(title, body),
    do: agent_post("/docs", %{"title" => title, "body" => body, "why" => "A start."}) |> ok!()

  defp threads(answer), do: for(%{"kind" => "thread"} = r <- answer["results"], do: r["id"])
  defp kinds(answer), do: Enum.map(answer["results"], &{&1["kind"], &1["id"] || &1["slug"]})
  defp row(answer, thread), do: Enum.find(answer["results"] || answer["threads"], &(&1["id"] == thread))
  defp message_ids(row), do: Enum.map(row["found_messages"], & &1["id"])

  defp marked(parts) do
    parts
    |> Enum.with_index()
    |> Enum.map_join(fn {p, i} -> if rem(i, 2) == 1, do: "[" <> p <> "]", else: p end)
  end

  defp stored(message_id) do
    Repo.query!(
      "SELECT words::text, aside, thread_id FROM message_search WHERE workspace_id = $1::text::uuid AND message_id = $2",
      [workspace_id(), message_id]
    ).rows
  end

  describe "the stored words (message_search)" do
    test "a message's text, at once, with its thread and its aside flag" do
      owner = named("owner", "Stora")
      _member = named("member", "Storb")
      t = thread(token(), "notes")

      plain = say(owner, t, "The walrus plan, in lib/aveline/docs/search.ex.")
      assert [[words, false, ^t]] = stored(plain)
      # Loosened: a path's parts are words of their own.
      for word <- ~w(walrus plan lib avelin doc search ex), do: assert(words =~ "'#{word}'", word)

      aside = say(owner, t, "@storb the narwhal secret")
      assert [[words, true, ^t]] = stored(aside)
      assert words =~ "'narwhal'"

      agent = agent_say(t, "An ocelot answer.")
      assert [[words, false, ^t]] = stored(agent)
      assert words =~ "'ocelot'"
    end

    test "a card: its title and its body" do
      _owner = account("owner")
      t = thread(token(), "notes")

      %{"message" => %{"id" => id}} =
        agent_post("/approvals", %{
          "thread_id" => t,
          "title" => "Ship v28: the quokka card",
          "body" => "The gate is green for the axolotl.",
          "ref" => "ref-1"
        })
        |> ok!()

      assert [[words, false, ^t]] = stored(id)
      for word <- ~w(ship v28 quokka card gate green axolotl), do: assert(words =~ "'#{word}'", word)
    end

    test "a grid: its text and the names of its looks and pages, written with the grid" do
      owner = account("owner")
      t = thread(token(), "notes")

      grid = %{
        "variants" => ["Calm", "Bold"],
        "pages" => ["Home", "Settings"],
        "cells" => [
          %{"variant" => "Calm", "page" => "Home", "image" => 0},
          %{"variant" => "Bold", "page" => "Home", "image" => 1},
          %{"variant" => "Calm", "page" => "Settings", "image" => 2},
          %{"variant" => "Bold", "page" => "Settings", "image" => 3}
        ]
      }

      %{"message" => %{"id" => id}} =
        agent_post("/messages", %{
          "thread_id" => to_string(t),
          "text" => "Two looks, two pages.",
          "images" => for(_ <- 1..4, do: png_upload()),
          "grid" => Jason.encode!(grid)
        })
        |> ok!()

      assert [[words, false, ^t]] = stored(id)
      for word <- ~w(two look page calm bold home set), do: assert(words =~ "'#{word}'", word)

      answer = found(owner, "bold settings")
      assert threads(answer) == [t]
      assert [%{"id" => ^id, "parts" => parts}] = row(answer, t)["found_messages"]
      assert marked(parts) == "Two looks, two pages. Calm [Bold] Home [Settings]"

      # A review of it is a message whose text holds its words.
      [[cells]] = Repo.query!("SELECT cells FROM grids WHERE message_id = $1", [id]).rows
      file = Enum.find(cells, &(&1["variant"] == 1 and &1["page"] == 1))["file_id"]

      person_post(owner, "/threads/#{t}/grids/#{id}/review", %{
        "items" => [%{"image_id" => file, "note" => "The pangolin is too loud"}],
        "comment" => "Quieter please."
      })
      |> ok!()

      assert [review] = found(owner, "pangolin loud") |> row(t) |> Map.fetch!("found_messages")
      assert review["id"] > id
      assert marked(review["parts"]) =~ ~s(note: "The [pangolin] is too [loud]")
    end

    test "an archive card's message is not stored: its words are the thread's own record" do
      owner = account("owner")
      t = thread(token(), "tapir-work")
      person_post(owner, "/threads/#{t}/archive-card", %{}) |> ok!()

      agent_post("/archive-cards", %{"thread_id" => t, "summary" => "The quokka summary.", "questions" => []})
      |> ok!()

      card =
        (person_get(owner, "/threads/#{t}") |> ok!())["messages"]
        |> Enum.map(& &1["archive"])
        |> Enum.reject(&is_nil/1)
        |> List.last()

      person_post(owner, "/threads/#{t}/archive-cards/#{card["id"]}/answer", %{
        "answer" => "archive",
        "at" => card["at"]
      })
      |> ok!()

      [[card_message]] =
        Repo.query!("SELECT message_id FROM archive_cards WHERE workspace_id = $1::text::uuid AND thread_id = $2", [
          workspace_id(),
          t
        ]).rows

      assert stored(card_message) == []
      # Found once, by the thread's record, with no message to show.
      row = found(owner, "quokka") |> row(t)
      assert row["matched_in"] == ["summary"]
      assert row["message_count"] == 0
      assert row["found_messages"] == []
    end

    test "gone with its message: a thread deleted takes its rows" do
      owner = account("owner")
      t = thread(token(), "notes")
      id = say(owner, t, "walrus")
      assert [_] = stored(id)
      Repo.query!("DELETE FROM threads WHERE workspace_id = $1::text::uuid AND id = $2", [workspace_id(), t])
      assert stored(id) == []
    end

    test "a message's words rewritten (no door does; a repair might) are stored again" do
      owner = account("owner")
      t = thread(token(), "notes")
      id = say(owner, t, "walrus")
      Repo.query!("UPDATE messages SET body = 'ocelot' WHERE id = $1", [id])
      assert [[words, false, ^t]] = stored(id)
      assert words == "'ocelot':1"
    end

    test "the backfill writes what is missing, in batches, skips an archive card's message, and leaves a row alone" do
      owner = account("owner")
      t = thread(token(), "notes")
      a = say(owner, t, "walrus one")
      b = say(owner, t, "walrus two")
      person_post(owner, "/threads/#{t}/archive-card", %{}) |> ok!()
      agent_post("/archive-cards", %{"thread_id" => t, "summary" => "S.", "questions" => []}) |> ok!()

      Repo.query!("DELETE FROM message_search WHERE workspace_id = $1::text::uuid", [workspace_id()])
      assert found(owner, "walrus")["count"] == 0
      c = say(owner, t, "walrus three")
      [[before, _, _]] = stored(c)

      source = File.read!("priv/repo/migrations/20261227000001_message_search_backfill.exs")
      [_, sql] = Regex.run(~r/repo\(\)\.query!\(\s*"""\n(.*?)"""/s, source)
      sql = String.replace(sql, ~S(#{@batch}), "2")

      fill = fn fill, after_id, statements ->
        case Repo.query!(sql, [after_id]).rows do
          [[nil]] -> statements
          [[last]] -> fill.(fill, last, statements + 1)
        end
      end

      [[messages]] = Repo.query!("SELECT count(*) FROM messages").rows
      statements = fill.(fill, 0, 0)
      assert statements == ceil(messages / 2)
      assert [[^before, _, _]] = stored(c)
      assert [_] = stored(a)
      assert [_] = stored(b)

      [[rows]] = Repo.query!("SELECT count(*) FROM message_search").rows
      [[cards]] = Repo.query!("SELECT count(*) FROM archive_cards").rows
      assert cards == 1
      assert rows == messages - cards

      assert fill.(fill, 0, 0) == statements
      assert Repo.query!("SELECT count(*) FROM message_search").rows == [[rows]]
      assert found(owner, "walrus") |> row(t) |> Map.fetch!("message_count") == 3
    end

    test "the index is there, valid, and written straight into (no pending list)" do
      assert Repo.query!("""
             SELECT i.indisvalid, c.reloptions FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
             WHERE c.relname = 'message_search_words_index'
             """).rows == [[true, ["fastupdate=off"]]]
    end
  end

  describe "the one search" do
    test "docs, threads and messages together: a title first, then the most matches, then the newest" do
      owner = named("owner", "Orda")
      titled = thread(token(), "walrus-notes")
      many = thread(token(), "quiet-one")
      for n <- 1..3, do: say(owner, many, "walrus walrus #{n}")
      one = thread(token(), "quiet-two")
      say(owner, one, "a walrus")
      newer = thread(token(), "quiet-three")
      say(owner, newer, "the walrus")
      doc("Walrus care", "Feed it.")
      doc("Zoo", "A walrus is here. The walrus eats.")

      answer = found(owner, "walrus")

      assert kinds(answer) == [
               {"doc", "walrus-care"},
               {"thread", titled},
               {"thread", many},
               {"doc", "zoo"},
               {"thread", newer},
               {"thread", one}
             ]

      assert answer["matched"] == "all"
      assert answer["count"] == 6
      assert answer["counts"] == %{"docs" => 2, "threads" => 4, "skills" => 0}

      assert answer["read"] == %{
               "q" => "walrus",
               "near" => nil,
               "maybe" => nil,
               "in" => "all",
               "state" => "all",
               "tags" => [],
               "tags_unknown" => [],
               "skills_out" => nil,
               "from" => nil
             }
    end

    test "the twenty are the best twenty: a title is not crowded out by threads that say the word more" do
      owner = account("owner")
      titled = thread(token(), "walrus-notes")
      for n <- 1..22, do: text(thread(token(), "quiet-#{n}"), owner.id, "walrus walrus walrus")

      answer = found(owner, "walrus", "&in=threads")
      assert answer["count"] == 23
      assert length(answer["results"]) == 20
      assert hd(threads(answer)) == titled
    end

    test "a thread: its list row, what matched, its best two messages and the count of all that match" do
      owner = named("owner", "Rowa")
      t = thread(token(), "quiet-title")
      first = say(owner, t, "walrus")
      best = say(owner, t, "walrus walrus walrus, the plan")
      last = agent_say(t, "The walrus is fed.")

      row = found(owner, "walrus") |> row(t)
      assert %{"kind" => "thread", "title" => "quiet-title", "archived" => false, "matched_in" => ["message"]} = row
      assert row["title_parts"] == ["quiet-title"]
      assert row["message_count"] == 3
      assert message_ids(row) == [best, last]
      refute first in message_ids(row)

      assert [mine, agents] = row["found_messages"]
      assert mine["author"]["name"] == "Rowa"
      assert mine["aside"] == false
      assert mine["kind"] == "text"
      assert is_integer(mine["at_ms"])
      assert mine["parts"] == ["", "walrus", " ", "walrus", " ", "walrus", ", the plan"]
      assert mine["text"] == "walrus walrus walrus, the plan"
      assert agents["author"]["kind"] == "agent"
      assert marked(agents["parts"]) == "The [walrus] is fed."
    end

    test "a doc is what the docs search answers, with its kind" do
      owner = account("owner")
      doc("Walrus care", "Feed the walrus twice a day.")
      docs = person_get(owner, "/docs?q=walrus") |> ok!()
      assert [alone] = docs["docs"]
      assert [together] = found(owner, "walrus")["results"]
      assert together == Map.put(alone, "kind", "doc")
    end

    test "the words around a match in a long message, with marks as parts and never HTML" do
      owner = account("owner")
      t = thread(token(), "notes")

      say(
        owner,
        t,
        String.duplicate("filler words ", 60) <> "then <b>walrus</b> & co " <> String.duplicate("more tail ", 60)
      )

      [m] = found(owner, "walrus") |> row(t) |> Map.fetch!("found_messages")
      assert [lead, "walrus", tail] = m["parts"]
      assert String.starts_with?(lead, "… ")
      assert String.ends_with?(lead, "then <b>")
      assert String.starts_with?(tail, "</b> & co more tail")
      assert String.ends_with?(tail, " …")
      assert String.length(m["text"]) <= 250
    end

    test "every word first; any word when nothing holds them all, and then a side that holds all wins" do
      owner = account("owner")
      both = thread(token(), "quiet-one")
      say(owner, both, "walrus and narwhal")
      one = thread(token(), "quiet-two")
      say(owner, one, "walrus alone")
      doc("Zoo", "A narwhal only.")

      answer = found(owner, "walrus narwhal")
      assert answer["matched"] == "all"
      assert kinds(answer) == [{"thread", both}]
      assert answer["counts"] == %{"docs" => 0, "threads" => 1, "skills" => 0}

      answer = found(owner, "walrus ocelot narwhal")
      assert answer["matched"] == "any"
      assert Enum.sort(kinds(answer)) == Enum.sort([{"thread", both}, {"thread", one}, {"doc", "zoo"}])
      assert hd(kinds(answer)) == {"thread", both}
    end

    test "every word, in one message or between a thread's messages and its title" do
      owner = account("owner")
      apart = thread(token(), "quiet-one")
      a = say(owner, apart, "walrus")
      b = say(owner, apart, "narwhal")
      say(owner, apart, "neither")
      together = thread(token(), "quiet-two")
      both = say(owner, together, "narwhal walrus")
      say(owner, together, "a walrus alone")
      titled = thread(token(), "walrus-notes")
      said = say(owner, titled, "the narwhal is said here")
      thread(token(), "narwhal-only")

      answer = found(owner, "walrus narwhal")
      assert answer["matched"] == "all"
      assert Enum.sort(threads(answer)) == [apart, together, titled]

      # In one message: that message alone is its match.
      assert %{"message_count" => 1} = row = row(answer, together)
      assert message_ids(row) == [both]
      # Apart: each message that holds one of them.
      assert %{"message_count" => 2} = row = row(answer, apart)
      assert Enum.sort(message_ids(row)) == [a, b]
      # One in the title, one said: the message that says what the title does not.
      assert %{"message_count" => 1, "matched_in" => ["title", "message"]} = row = row(answer, titled)
      assert message_ids(row) == [said]

      # The stepper is given the same messages.
      for {t, ids} <- [{together, [both]}, {apart, [a, b]}, {titled, [said]}] do
        assert (person_get(owner, "/threads/#{t}/matches?q=walrus+narwhal") |> ok!())["ids"] == ids
      end

      # While the last word is typed, too.
      assert found(owner, "walrus narw", "&prefix=1") |> threads() |> Enum.sort() == [apart, together, titled]
      # Not with a phrase or a word left out: those are read of one text.
      assert found(owner, ~s("walrus narwhal"))["matched"] == "any"
      assert found(owner, ~s("narwhal walrus")) |> threads() == [together]
    end

    test "between a thread's texts, an agent's every word never rests on an aside" do
      owner = named("owner", "Sprea")
      _member = named("member", "Spreb")
      t = thread(token(), "quiet-one")
      say(owner, t, "walrus")
      say(owner, t, "@spreb narwhal")

      assert found(owner, "walrus narwhal") |> threads() == [t]
      assert found(owner, "walrus narwhal")["matched"] == "all"
      answer = agent_get("/threads?q=walrus+narwhal&archived=all") |> ok!()
      # Any word, as when nothing holds them all: the aside's word is not there for it.
      assert answer["matched"] == "any"
      assert [%{"message_count" => 1}] = answer["threads"]
      refute Jason.encode!(answer) =~ "spreb"
    end

    test "the last word as a prefix while it is typed" do
      owner = account("owner")
      t = thread(token(), "notes")
      say(owner, t, "the walrus plan")
      assert found(owner, "wal") |> threads() == []
      assert found(owner, "wal", "&prefix=1") |> threads() == [t]
      assert found(owner, "plan wal", "&prefix=1") |> threads() == [t]
    end

    test "a phrase, and a word left out" do
      owner = account("owner")
      t = thread(token(), "quiet-one")
      phrase = say(owner, t, "ship the walrus plan")
      say(owner, t, "the plan to ship a walrus")
      other = thread(token(), "quiet-two")
      say(owner, other, "walrus narwhal")

      row = found(owner, ~s("walrus plan")) |> row(t)
      assert message_ids(row) == [phrase]
      assert row["message_count"] == 1
      assert found(owner, "walrus -narwhal") |> threads() == [t]
    end

    test "a mistyped word no text holds is read as the nearest one, and the answer says so" do
      owner = account("owner")
      t = thread(token(), "notes")
      say(owner, t, "the walrus plan")

      answer = found(owner, "walruss")
      assert answer["matched"] == "near"
      assert answer["read"]["q"] == "walrus"
      assert threads(answer) == [t]

      # As typed, when asked: nothing, and no other reading.
      answer = found(owner, "walruss", "&exact=1")
      assert answer["count"] == 0
      assert %{"q" => "walruss", "near" => nil, "maybe" => nil} = answer["read"]

      # Beside a word that is right: what the words as typed find is
      # the answer, and the other reading is offered.
      answer = found(owner, "plan walrsu")
      assert answer["matched"] == "any"
      assert answer["read"]["q"] == "plan walrsu"
      assert answer["read"]["near"] == nil
      assert answer["read"]["maybe"] == "plan walrus"
      assert threads(answer) == [t]

      # Both mistyped: nothing as typed, so the nearest reading.
      answer = found(owner, "paln walrsu")
      assert answer["matched"] == "near"
      assert answer["read"]["q"] == "plan walrus"
      assert answer["read"]["near"] == "plan walrus"
      assert threads(answer) == [t]

      # A word that is no near miss of anything finds nothing, as itself.
      answer = found(owner, "zebra")
      assert answer["count"] == 0
      assert answer["read"]["q"] == "zebra"
      refute answer["matched"] == "near"
    end
  end

  describe "filters" do
    setup do
      owner = named("owner", "Filta")
      member = named("member", "Filtb")
      open = thread(token(), "quiet-open")
      say(owner, open, "walrus from the owner")
      say(member, open, "walrus from the member")
      closed = thread(token(), "quiet-closed")
      agent_say(closed, "walrus from the agent")
      person_post(owner, "/threads/#{closed}/archive", %{}) |> ok!()
      doc("Zoo", "A walrus.")
      %{owner: owner, member: member, open: open, closed: closed}
    end

    test "in: all, threads, docs; the counts are both kinds' whichever is shown", c do
      assert found(c.owner, "walrus")["count"] == 3
      answer = found(c.owner, "walrus", "&in=threads")
      assert Enum.sort(threads(answer)) == [c.open, c.closed]
      assert answer["count"] == 2
      assert answer["counts"] == %{"docs" => 1, "threads" => 2, "skills" => 0}
      answer = found(c.owner, "walrus", "&in=docs")
      assert kinds(answer) == [{"doc", "zoo"}]
      assert answer["counts"] == %{"docs" => 1, "threads" => 2, "skills" => 0}
    end

    test "state: open, archived, all (docs are neither)", c do
      assert found(c.owner, "walrus", "&state=open") |> threads() == [c.open]
      assert found(c.owner, "walrus", "&state=archived") |> threads() == [c.closed]
      assert found(c.owner, "walrus", "&state=all") |> threads() |> Enum.sort() == [c.open, c.closed]
      assert {"doc", "zoo"} in (found(c.owner, "walrus", "&state=archived") |> kinds())
    end

    test "from a person: only messages that person wrote, no thread by its own words, no doc", c do
      answer = found(c.owner, "walrus", "&from=filtb")
      assert kinds(answer) == [{"thread", c.open}]
      row = row(answer, c.open)
      assert row["message_count"] == 1
      assert [%{"author" => %{"name" => "Filtb"}}] = row["found_messages"]
      assert answer["counts"] == %{"docs" => 0, "threads" => 1, "skills" => 0}
      assert %{"kind" => "user", "name" => "Filtb", "written" => "filtb", "id" => id} = answer["read"]["from"]
      assert id == c.member.id

      # The thread's title holds "quiet"; no message of the member's does.
      assert found(c.owner, "quiet", "&from=filtb")["count"] == 0
    end

    test "from the agent; from a name no one here has", c do
      answer = found(c.owner, "walrus", "&from=agent")
      assert threads(answer) == [c.closed]
      assert answer["read"]["from"] == %{"kind" => "agent", "name" => "any", "written" => "agent", "id" => nil}

      answer = found(c.owner, "walrus", "&from=nobody")
      assert answer["count"] == 0
      assert answer["results"] == []
      assert answer["read"]["from"] == %{"kind" => nil, "name" => nil, "written" => "nobody", "id" => nil}
    end

    test "the typed forms say the same, and win over a parameter", c do
      assert found(c.owner, "walrus in:docs") |> kinds() == [{"doc", "zoo"}]
      assert found(c.owner, "is:archived walrus in:threads") |> threads() == [c.closed]
      assert found(c.owner, "walrus from:@Filtb", "&from=filta") |> threads() == [c.open]
      answer = found(c.owner, "walrus is:open", "&state=archived")

      assert answer["read"] == %{
               "q" => "walrus",
               "near" => nil,
               "maybe" => nil,
               "in" => "all",
               "state" => "open",
               "tags" => [],
               "tags_unknown" => [],
               "skills_out" => nil,
               "from" => nil
             }
    end

    test "a name and a word: that person's messages with the word, the person's first", c do
      say(c.member, c.open, "an ocelot")
      say(c.owner, c.open, "@filtb the ocelot is yours")

      row = found(c.owner, "filtb ocelot") |> row(c.open)
      assert row["message_count"] == 2
      assert [%{"author" => %{"name" => "Filtb"}, "aside" => false}, %{"aside" => true}] = row["found_messages"]
    end
  end

  describe "who may search, and what is refused" do
    test "a member too; nobody without a role, signed out or not: the unknown answer" do
      _owner = account("owner")
      member = account("member")
      plain = account(nil)
      t = thread(token(), "walrus-notes")
      assert found(member, "walrus") |> threads() == [t]

      for conn <- [search(plain, "walrus"), get(guest(), "/papi/workshop/search?q=walrus")] do
        assert {conn.status, conn.resp_body} == unknown_bytes()
      end

      for conn <- [
            person_get(plain, "/threads/#{t}/matches?q=walrus"),
            get(guest(), "/papi/workshop/threads/#{t}/matches?q=walrus")
          ] do
        assert {conn.status, conn.resp_body} == unknown_bytes()
      end
    end

    test "no words, too many, not text: the worded 422s, byte for byte the threads' own" do
      owner = account("owner")
      t = thread(token(), "notes")

      for {path, list} <- [{"/search", "/threads"}, {"/threads/#{t}/matches", "/threads"}],
          query <- ["?q=", "?q=in:docs", "?q=" <> String.duplicate("a", 201), "?q[]=a"] do
        conn = person_get(owner, path <> query)
        assert conn.status == 422, path <> query

        if query != "?q=in:docs" and query != "?q=" do
          assert conn.resp_body == person_get(owner, list <> query).resp_body
        else
          assert conn.resp_body ==
                   ~s({"ok":false,"error":{"code":"validation_failed","message":"Say what to search for: q."}})
        end
      end
    end

    test "words the database cannot read are no 500" do
      owner = account("owner")
      thread(token(), "notes")

      for q <- [
            "'); DROP TABLE threads; --",
            "a:* & b | !c",
            "\"unclosed",
            "((((",
            "-",
            "<script>",
            "%_\\",
            "from:",
            "is:",
            ":",
            "./_"
          ] do
        assert search(owner, q).status in [200, 422], q
      end
    end

    test "tag: the docs that carry the tag, typed or as a parameter; no thread" do
      owner = account("owner")
      t = thread(token(), "walrus-notes")
      say(owner, t, "the walrus")

      agent_post("/doc-tags", %{"slug" => "runbook", "description" => "How to."}) |> ok!()

      agent_post("/docs", %{
        "title" => "Walrus care",
        "body" => "Feed the walrus.",
        "why" => "A start.",
        "tags" => ["runbook"]
      })
      |> ok!()

      doc("Zoo", "A walrus is here.")

      assert length(found(owner, "walrus")["results"]) == 3

      for conn <- [search(owner, "walrus tag:runbook"), person_get(owner, "/search?q=walrus&tag=runbook&in=threads")] do
        answer = ok!(conn)
        assert kinds(answer) == [{"doc", "walrus-care"}]
        assert answer["read"]["tags"] == ["runbook"] and answer["read"]["in"] == "docs"
        assert answer["read"]["tags_unknown"] == []
        assert answer["counts"] == %{"docs" => 1, "threads" => 0, "skills" => 0}
      end

      # A tag the workspace does not have: nothing, and the answer says which.
      none = found(owner, "walrus tag:nothing-has-it tag:runbook")
      assert none["count"] == 0

      assert none["read"]["tags"] == ["nothing-has-it", "runbook"] and
               none["read"]["tags_unknown"] == ["nothing-has-it"]

      assert found(owner, "walrus")["read"]["tags"] == []
    end

    test "a minute of its own, not the thread list's" do
      owner = account("owner")
      thread(token(), "walrus-notes")
      for _ <- 1..60, do: assert(person_get(owner, "/threads?q=walrus").status == 200)
      assert person_get(owner, "/threads?q=walrus").status == 429
      assert search(owner, "walrus").status == 200
    end

    test "the refusal says its own number, for the search and for a thread's matches" do
      owner = account("owner")
      t = thread(token(), "walrus-notes")
      per = Aveline.Search.Rules.per_minute()
      for _ <- 1..per, do: assert(search(owner, "walrus").status == 200)

      for conn <- [search(owner, "walrus"), person_get(owner, "/threads/#{t}/matches?q=walrus")] do
        assert conn.status == 429
        error = Jason.decode!(conn.resp_body)["error"]
        assert error["code"] == "search_limited"
        assert error["message"] == "#{per} searches a minute: wait a moment and search again."
      end
    end
  end

  describe "asides" do
    setup do
      owner = named("owner", "Asida")
      member = named("member", "Asidb")
      mixed = thread(token(), "quiet-mixed")
      plain = say(owner, mixed, "the walrus plan")
      aside = say(owner, mixed, "@asidb the walrus secret narwhal")

      %{"thread" => %{"id" => only}} =
        person_post(owner, "/threads", %{"text" => "@asidb a walrus between us"}) |> ok!()

      person_post(owner, "/threads/#{only}/title", %{"title" => "quiet-asides"}) |> ok!()
      {:ok, %{token: builder}} = mint_builder("Asidb")
      %{owner: owner, member: member, mixed: mixed, plain: plain, aside: aside, only: only, builder: builder}
    end

    test "people find them, see them counted and quoted, with their flag", c do
      for who <- [c.owner, c.member] do
        answer = found(who, "walrus")
        assert Enum.sort(threads(answer)) == [c.mixed, c.only]
        row = row(answer, c.mixed)
        assert row["message_count"] == 2
        assert Enum.sort(message_ids(row)) == [c.plain, c.aside]
        assert Enum.find(row["found_messages"], &(&1["id"] == c.aside))["aside"] == true
        assert found(who, "narwhal") |> threads() == [c.mixed]
        assert [%{"aside" => true}] = row(answer, c.only)["found_messages"]
      end
    end

    test "an agent is never given one: not found, not counted, not quoted", c do
      for key <- [token(), c.builder] do
        answer = agent_found("walrus", key)
        assert Enum.map(answer["threads"], & &1["id"]) == [c.mixed]
        assert answer["count"] == 1
        row = row(answer, c.mixed)
        assert row["message_count"] == 1
        assert message_ids(row) == [c.plain]
        refute Jason.encode!(answer) =~ "secret"

        # A word only an aside holds finds nothing, and no thread that is only asides appears.
        answer = agent_found("narwhal", key)
        assert answer["threads"] == []
        assert answer["count"] == 0
        answer = agent_found("between", key)
        assert answer["threads"] == []
        refute Jason.encode!(agent_found("secret narwhal walrus", key)) =~ "secret"
      end
    end

    test "nor through a mistyped word's nearest: the agent's search reads no vocabulary", c do
      assert agent_found("narwhall")["threads"] == []
      assert found(c.owner, "narwhall") |> threads() == [c.mixed]
    end

    test "the words a mistyped one is measured against: this workspace's, and for an agent's view no aside's", c do
      vocabulary = fn view -> Aveline.Chat.Store.MessageSearch.vocabulary(scope(), view, ["n", "w"]) |> Map.new() end
      assert %{"narwhal" => 1, "walrus" => 3} = vocabulary.(:people)

      for view <- [:deployer, :builder] do
        assert %{"walrus" => 1} = vocabulary.(view)
        refute Map.has_key?(vocabulary.(view), "narwhal")
      end

      other = Ecto.UUID.generate()

      Repo.query!(
        "INSERT INTO workspaces (id, slug, name, inserted_at, updated_at) VALUES ($1::text::uuid, $2, 'Other', now(), now())",
        [other, "other-" <> String.slice(other, 0, 8)]
      )

      Repo.query!(
        """
        WITH made AS (
          INSERT INTO threads (workspace_id, title, named, last_message_at, inserted_at)
          VALUES ($1::text::uuid, 'wombat title', true, now(), now()) RETURNING workspace_id, id)
        INSERT INTO messages (workspace_id, thread_id, author_kind, user_id, author_role, kind, body, inserted_at)
        SELECT workspace_id, id, 'user', $2::text::uuid, 'owner', 'text', 'a numbat and a walrus', now() FROM made
        """,
        [other, c.owner.id]
      )

      mine = vocabulary.(:people)
      refute Map.has_key?(mine, "numbat")
      refute Map.has_key?(mine, "wombat")
      assert mine["walrus"] == 3
    end

    test "the stepper's ids hold them for people", c do
      answer = person_get(c.owner, "/threads/#{c.mixed}/matches?q=walrus") |> ok!()
      assert answer["ids"] == [c.plain, c.aside]
    end
  end

  describe "the agent's threads?q=" do
    test "finds a thread by a message, with the message: who said it, when, the words around the match" do
      owner = named("owner", "Agena")
      t = thread(token(), "quiet-title")
      mine = say(owner, t, "The walrus plan is in lib/aveline/docs/search.ex.")
      theirs = agent_say(t, "Walrus fed.")

      answer = agent_found("walrus")
      assert [%{"id" => ^t, "matched_in" => ["message"], "message_count" => 2} = row] = answer["threads"]
      assert Enum.sort(message_ids(row)) == [mine, theirs]
      person = Enum.find(row["found_messages"], &(&1["id"] == mine))

      assert %{"agent" => false, "name" => "Agena", "text" => "The walrus plan is in lib/aveline/docs/search.ex."} =
               person

      assert marked(person["parts"]) == "The [walrus] plan is in lib/aveline/docs/search.ex."
      assert is_integer(person["at_ms"])
      assert %{"agent" => true} = Enum.find(row["found_messages"], &(&1["id"] == theirs))

      assert [%{"id" => ^t}] = agent_found("search.ex")["threads"]
      # An old CLI reads what it read: the row's fields are all still there.
      for field <- ~w(id title archived title_parts matched_in summary_parts matched_questions),
          do: assert(Map.has_key?(row, field), field)
    end

    test "a builder is not given a card's answer, which it does not read in the thread either" do
      owner = named("owner", "Agenb")
      {:ok, %{token: builder}} = mint_builder("Agenb")
      t = thread(token(), "quiet-title")
      card = card(t, "ref-9", "Ship the walrus")
      person_post(owner, "/messages/#{card.id}/answer", %{"answer" => "approve"}) |> ok!()

      [[answer_id, body]] =
        Repo.query!("SELECT id, body FROM messages WHERE kind = 'answer' AND thread_id = $1", [t]).rows

      assert body == "Ship it"
      # The card's title holds "ship" too: the thread is found either way, the answer only by the deployer.
      assert answer_id in (agent_found("ship it") |> row(t) |> message_ids())
      builders = agent_found("ship it", builder)
      assert [%{"id" => ^t, "message_count" => 1} = row] = builders["threads"]
      assert message_ids(row) == [card.id]
    end
  end

  describe "another workspace" do
    test "its messages are not found, not counted, not quoted, and are no one's vocabulary" do
      owner = account("owner")
      mine = thread(token(), "quiet-title")
      say(owner, mine, "one walrus")
      other = Ecto.UUID.generate()

      Repo.query!(
        "INSERT INTO workspaces (id, slug, name, inserted_at, updated_at) VALUES ($1::text::uuid, $2, 'Other', now(), now())",
        [other, "other-" <> String.slice(other, 0, 8)]
      )

      Repo.query!(
        """
        WITH made AS (
          INSERT INTO threads (workspace_id, title, named, last_message_at, inserted_at)
          SELECT $1::text::uuid, 'quiet ' || g, true, now(), now() FROM generate_series(1, 30) g
          RETURNING workspace_id, id)
        INSERT INTO messages (workspace_id, thread_id, author_kind, user_id, author_role, kind, body, inserted_at)
        SELECT workspace_id, id, 'user', $2::text::uuid, 'owner', 'text', 'walrus walrus walrus narwhal theirs', now() FROM made
        """,
        [other, owner.id]
      )

      assert Repo.query!("SELECT count(*) FROM message_search WHERE workspace_id = $1::text::uuid", [other]).rows == [
               [30]
             ]

      answer = found(owner, "walrus")
      assert threads(answer) == [mine]
      assert answer["count"] == 1
      refute Jason.encode!(answer) =~ "theirs"
      assert found(owner, "narwhal")["count"] == 0
      # Not a near word either: "narwhal" is theirs alone.
      assert found(owner, "narwhall")["count"] == 0
      assert agent_found("walrus")["count"] == 1

      [[theirs]] = Repo.query!("SELECT min(id) FROM threads WHERE workspace_id = $1::text::uuid", [other]).rows
      assert person_get(owner, "/threads/#{theirs}/matches?q=walrus").status == 404
      [[message]] = Repo.query!("SELECT min(id) FROM messages WHERE workspace_id = $1::text::uuid", [other]).rows
      assert person_get(owner, "/threads/#{mine}?around=#{message}").status == 404
    end
  end

  describe "a thread opened at a message" do
    setup do
      owner = account("owner")
      t = thread(token(), "long-thread")
      # Through the store: seventy in a minute is more than a person may say.
      ids = for n <- 1..70, do: text(t, owner.id, if(rem(n, 10) == 0, do: "walrus #{n}", else: "line #{n}")).id
      %{owner: owner, t: t, ids: ids}
    end

    defp page(owner, t, query), do: person_get(owner, "/threads/#{t}" <> query) |> ok!()
    defp page_ids(answer), do: Enum.map(answer["messages"], & &1["id"])

    test "around=: the 25 up to and with it and the 25 after, and whether older and newer are left", c do
      at = Enum.at(c.ids, 34)
      answer = page(c.owner, c.t, "?around=#{at}")
      assert page_ids(answer) == Enum.slice(c.ids, 10, 50)
      assert answer["more"] == true
      assert answer["newer"] == true

      # Near the start and near the end: what there is.
      answer = page(c.owner, c.t, "?around=#{Enum.at(c.ids, 2)}")
      assert List.last(page_ids(answer)) == Enum.at(c.ids, 27)
      assert length(page_ids(answer)) == 29
      assert answer["more"] == false
      assert answer["newer"] == true

      answer = page(c.owner, c.t, "?around=#{List.last(c.ids)}")
      assert page_ids(answer) == Enum.slice(c.ids, 45, 25)
      assert answer["more"] == true
      assert answer["newer"] == false
    end

    test "onward from it: before= as ever, after= the page after a message", c do
      at = Enum.at(c.ids, 30)
      around = page(c.owner, c.t, "?around=#{at}")
      assert page_ids(around) == Enum.slice(c.ids, 6, 50)

      later = page(c.owner, c.t, "?after=#{List.last(page_ids(around))}")
      assert page_ids(later) == Enum.slice(c.ids, 56, 14)
      assert later["newer"] == false
      assert later["more"] == true

      assert page(c.owner, c.t, "?after=#{List.last(c.ids)}")["messages"] == []

      # The thread's first message (the agent's) and the six before the page.
      older = page(c.owner, c.t, "?before=#{hd(page_ids(around))}")
      assert tl(page_ids(older)) == Enum.slice(c.ids, 0, 6)
      assert older["more"] == false
      assert older["newer"] == true
    end

    test "the newest page is as it was, and says no newer is left", c do
      answer = page(c.owner, c.t, "")
      assert page_ids(answer) == Enum.slice(c.ids, 20, 50)
      assert answer["more"] == true
      assert answer["newer"] == false
    end

    test "a message that is not this thread's, or no message: not there", c do
      other = thread(token(), "other")
      elsewhere = say(c.owner, other, "elsewhere")
      assert person_get(c.owner, "/threads/#{c.t}?around=#{elsewhere}").status == 404
      assert person_get(c.owner, "/threads/#{c.t}?around=999999999").status == 404
      # Not a number: as no around at all.
      assert page(c.owner, c.t, "?around=abc") |> page_ids() == Enum.slice(c.ids, 20, 50)
    end

    test "a doc's quiet line is on the page that covers it, once", c do
      agent_post("/docs", %{"title" => "Zoo", "body" => "b", "why" => "w", "thread" => c.t}) |> ok!()
      after_last = say(c.owner, c.t, "after the doc")

      newest = page(c.owner, c.t, "")
      assert [%{"after_id" => anchor}] = newest["doc_events"]
      assert anchor == List.last(c.ids)

      assert page(c.owner, c.t, "?around=#{Enum.at(c.ids, 10)}")["doc_events"] == []
      assert [_] = page(c.owner, c.t, "?around=#{anchor}")["doc_events"]
      assert [_] = page(c.owner, c.t, "?around=#{after_last}")["doc_events"]

      # Paging forward from a page that stopped before it meets it once.
      first = page(c.owner, c.t, "?around=#{Enum.at(c.ids, 30)}")
      assert first["doc_events"] == []
      assert [_] = page(c.owner, c.t, "?after=#{List.last(page_ids(first))}")["doc_events"]
    end

    test "matches: the ids of the thread's matching messages, oldest first, and the words to mark", c do
      answer = person_get(c.owner, "/threads/#{c.t}/matches?q=walrus") |> ok!()
      assert answer["ids"] == for(n <- [10, 20, 30, 40, 50, 60, 70], do: Enum.at(c.ids, n - 1))
      assert answer["matched"] == "all"
      assert answer["words"] == ["walrus"]
      assert answer["thread_id"] == c.t

      # Those that hold every word; when none does, those that hold any.
      assert (person_get(c.owner, "/threads/#{c.t}/matches?q=walrus+30") |> ok!())["ids"] == [Enum.at(c.ids, 29)]
      any = person_get(c.owner, "/threads/#{c.t}/matches?q=walrus+zebra") |> ok!()
      assert any["matched"] == "any"
      assert length(any["ids"]) == 7

      none = person_get(c.owner, "/threads/#{c.t}/matches?q=zebra") |> ok!()
      assert none["ids"] == []
      assert person_get(c.owner, "/threads/999999999/matches?q=walrus").status == 404
    end

    test "matches reads the typed forms as the search does", c do
      member = named("member", "Stepb")
      theirs = say(member, c.t, "a walrus of mine")
      assert (person_get(c.owner, "/threads/#{c.t}/matches?q=walrus+from:stepb+is:open") |> ok!())["ids"] == [theirs]
      assert (person_get(c.owner, "/threads/#{c.t}/matches?q=walrus&from=stepb") |> ok!())["ids"] == [theirs]
      assert (person_get(c.owner, "/threads/#{c.t}/matches?q=walrus&from=nobody") |> ok!())["ids"] == []
    end
  end
end
