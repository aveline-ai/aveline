defmodule AvelineWeb.SkillsSearchTest do
  @moduledoc """
  Skills in the one search (docs/api.md, "Searching everything";
  `Aveline.Skills.Search`): a third kind beside docs and threads, read
  by whoever reads the Skills page and by nobody else, with the docs'
  word forms, phrases, minus, near correction and `exact=1`; left out
  when a filter that cannot apply is set; and never a skill, or a word,
  that a sync has since taken away.
  """
  use AvelineWeb.ChatCase, async: false

  @commit String.duplicate("a", 40)
  @commit2 String.duplicate("b", 40)

  @archiving """
  ---
  name: archiving-threads
  description: Use when a person pressed Archive in a thread. Covers the check before saying ready and the summary.
  ---

  # Archiving a thread, with a record

  A finished thread is archived with a short record.

  ## The check, before saying ready

  No card pending, and nothing merged but not live.

  ```
  # not a heading: a walrus in a fence
  ```

  ---

  ## The tap

  The person taps the card and the thread is archived.
  """

  @using """
  ---
  name: using-aveline
  description: Use at the start of a session. Covers the listen loop and when to archive or hand over.
  ---

  # Using Aveline

  Run the listen loop and act on each wake as it comes.
  """

  @plain "# Review\n\nA second reader before merge, never the builder itself.\n"

  setup do
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "skills")
    member!(ws, member, "member")
    key = deployer(ws)
    other_owner = account("oth")
    other = workspace(other_owner, "other")

    sync(ws, key, [
      full("archiving-threads", @archiving),
      full("using-aveline", @using),
      full("independent-review", @plain)
    ])

    %{owner: owner, member: member, ws: ws, key: key, other: other, other_owner: other_owner}
  end

  defp digest(body), do: :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower)
  defp full(name, body), do: %{"name" => name, "sha256" => digest(body), "body" => body, "files" => []}

  defp sync(ws, key, skills, commit \\ @commit),
    do: agent_post(ws, key, "/skills/sync", %{"commit" => commit, "skills" => skills}) |> ok!()

  defp search(ws, user, query), do: person_get(ws, user, "/search?" <> URI.encode_query(query)) |> ok!()
  defp found(ws, user, q), do: search(ws, user, %{"q" => q})
  defp skills(answer), do: for(%{"kind" => "skill"} = r <- answer["results"], do: r["name"])

  defp marked(parts) do
    parts
    |> Enum.with_index()
    |> Enum.map_join(fn {p, i} -> if rem(i, 2) == 1, do: "[" <> p <> "]", else: p end)
  end

  describe "a skill is a result" do
    test "found by its name, ranked as a title is; the row says what it is", c do
      answer = found(c.ws, c.owner, "archiving threads")
      assert [%{"kind" => "skill", "name" => "archiving-threads"} = row | _] = answer["results"]
      assert row["commit"] == @commit
      assert row["description"] =~ "Use when a person pressed Archive"
      assert "name" in row["matched_in"]
      assert marked(row["name_parts"]) == "[archiving]-[threads]"
      assert answer["counts"]["skills"] >= 1
      assert answer["matched"] == "all"
      assert answer["read"]["skills_out"] == nil
    end

    test "found by what it is for alone: the description's words, marked, and no snippet", c do
      answer = found(c.ws, c.owner, "hand over")
      assert [%{"name" => "using-aveline"} = row] = answer["results"]
      assert row["matched_in"] == ["description"]
      assert row["name_parts"] == nil
      assert marked(row["description_parts"]) =~ "archive or [hand] over"
      # From its start while the match is near it; else from a little before the match.
      assert marked(row["description_parts"]) =~ ~r/^Use at the start/
      assert [far] = found(c.ws, c.owner, "summary")["results"]

      assert marked(far["description_parts"]) ==
               "… in a thread. Covers the check before saying ready and the [summary]."

      assert row["snippets"] == []
    end

    test "found by its text: a snippet under its heading, the words in their forms", c do
      answer = found(c.ws, c.owner, "taps")
      assert [%{"name" => "archiving-threads"} = row] = answer["results"]
      assert row["matched_in"] == ["body"]
      assert row["description_parts"] == nil
      assert [%{"heading" => "The tap", "parts" => parts}] = row["snippets"]
      assert marked(parts) =~ "person [taps] the card"
    end

    test "a heading in a fence is no heading; a rule after the frontmatter does not end it again", c do
      answer = found(c.ws, c.owner, "walrus")
      assert [%{"snippets" => [%{"heading" => "The check, before saying ready", "text" => text}]}] = answer["results"]
      # The fence's own lines are not quoted.
      refute text =~ "```"
    end

    test "the frontmatter's own lines are not its text: `description` finds no skill", c do
      assert skills(found(c.ws, c.owner, "description")) == []
      # One with no frontmatter is read whole.
      assert skills(found(c.ws, c.owner, "second reader")) == ["independent-review"]
    end

    test "a phrase, a word left out, a word unfinished", c do
      assert skills(found(c.ws, c.owner, ~s("nothing merged"))) == ["archiving-threads"]
      # The words the other way round are no phrase a skill holds: only some of the words.
      assert found(c.ws, c.owner, ~s("merged nothing"))["matched"] == "any"
      assert skills(found(c.ws, c.owner, "archive")) == ["archiving-threads", "using-aveline"]
      assert skills(found(c.ws, c.owner, "archive -listen")) == ["archiving-threads"]
      assert skills(search(c.ws, c.owner, %{"q" => "walr", "prefix" => "1"})) == ["archiving-threads"]
      assert skills(found(c.ws, c.owner, "walr")) == []
    end

    test "a mistyped word is read as the nearest one a skill holds; exact=1 keeps it as typed", c do
      answer = found(c.ws, c.owner, "walruss")
      assert answer["matched"] == "near"
      assert answer["read"]["near"] == "walrus"
      assert skills(answer) == ["archiving-threads"]
      assert search(c.ws, c.owner, %{"q" => "walruss", "exact" => "1"})["count"] == 0
    end

    test "every word first: a skill that holds only some is left out when another result holds all", c do
      key = c.key
      t = thread(c.ws, key, "walrus-loop")
      agent_post(c.ws, key, "/messages", %{"thread_id" => t, "text" => "The walrus runs the listen loop."}) |> ok!()
      answer = found(c.ws, c.owner, "walrus loop")
      assert answer["matched"] == "all"
      assert skills(answer) == []
      assert answer["counts"] == %{"docs" => 0, "threads" => 1, "skills" => 0}
    end
  end

  describe "in" do
    test "in=skills and in:skills typed keep the skills; all holds them; the counts are every kind's", c do
      t = thread(c.ws, c.key, "archive-card")
      agent_post(c.ws, c.key, "/messages", %{"thread_id" => t, "text" => "The archive card."}) |> ok!()

      all = found(c.ws, c.owner, "archive")
      assert all["counts"] == %{"docs" => 0, "threads" => 1, "skills" => 2}
      assert all["count"] == 3
      assert Enum.sort(Enum.map(all["results"], & &1["kind"])) == ["skill", "skill", "thread"]

      for answer <- [
            search(c.ws, c.owner, %{"q" => "archive", "in" => "skills"}),
            found(c.ws, c.owner, "in:skills archive")
          ] do
        assert answer["read"]["in"] == "skills"
        assert answer["read"]["q"] == "archive"
        assert answer["count"] == 2
        assert answer["counts"] == all["counts"]
        assert skills(answer) == ["archiving-threads", "using-aveline"]
        assert length(answer["results"]) == 2
      end

      assert skills(search(c.ws, c.owner, %{"q" => "archive", "in" => "threads"})) == []
      assert skills(search(c.ws, c.owner, %{"q" => "archive", "in" => "docs"})) == []
    end

    test "whose messages, or a tag: the skills are left out, and the answer says why", c do
      from = found(c.ws, c.owner, "archive from:agent")
      assert skills(from) == []
      assert from["counts"]["skills"] == 0
      assert from["read"]["skills_out"] == "from"

      tag = search(c.ws, c.owner, %{"q" => "archive", "tag" => "runbook"})
      assert skills(tag) == []
      assert tag["read"]["skills_out"] == "tag"
      assert tag["read"]["in"] == "docs"

      # Which threads says nothing about a skill, as it says nothing about a doc.
      state = found(c.ws, c.owner, "archive is:archived")
      assert skills(state) == ["archiving-threads", "using-aveline"]
      assert state["read"]["skills_out"] == nil

      assert search(c.ws, c.owner, %{"q" => "archive from:agent", "in" => "skills"})["count"] == 0
    end
  end

  describe "who reads" do
    test "any member, as the Skills page; nobody of another workspace, and nobody signed out", c do
      assert skills(found(c.ws, c.member, "walrus")) == ["archiving-threads"]

      # Another workspace's reader finds nothing of this one's in theirs,
      # and is not let into this one's search.
      assert found(c.other, c.other_owner, "walrus")["count"] == 0
      assert found(c.other, c.other_owner, "archiving threads")["counts"]["skills"] == 0
      assert unknown?(person_get(c.ws, c.other_owner, "/search?q=walrus"))

      assert Phoenix.ConnTest.dispatch(guest(), AvelineWeb.Endpoint, :get, papi(c.ws) <> "/search?q=walrus", nil).status in [
               401,
               404
             ]
    end
  end

  describe "a sync replaces the skills" do
    test "a removed skill is found no more; changed words are the new ones", c do
      assert skills(found(c.ws, c.owner, "walrus")) == ["archiving-threads"]

      sync(
        c.ws,
        c.key,
        [full("using-aveline", String.replace(@using, "each wake as it comes", "each ocelot"))],
        @commit2
      )

      assert found(c.ws, c.owner, "walrus")["count"] == 0
      refute "archiving-threads" in skills(found(c.ws, c.owner, "archiving threads"))
      assert [%{"name" => "using-aveline", "commit" => @commit2}] = found(c.ws, c.owner, "ocelot")["results"]
      assert found(c.ws, c.owner, "wake")["count"] == 0
      # A mistyped word is never read as one only a removed skill held.
      assert found(c.ws, c.owner, "walruss")["count"] == 0
    end
  end

  describe "the door's bounds" do
    test "the same as any search: too long is refused, empty is no search", c do
      assert {422, _} = refused(person_get(c.ws, c.owner, "/search?in=skills&q=" <> String.duplicate("a", 201)))
      assert {422, _} = refused(person_get(c.ws, c.owner, "/search?in=skills&q="))
    end
  end
end
