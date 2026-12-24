defmodule Aveline.SearchRulesTest do
  @moduledoc """
  The one search's pure rules (`Aveline.Search.Rules`): what its
  parameters and typed forms ask, whose messages a name means, the
  loosened words, a mark put back on the text it was made beside, the
  words around a match, docs and threads in one order, and the nearest
  word to a mistyped one.
  """
  use ExUnit.Case, async: true

  alias Aveline.Search.Rules
  alias Aveline.Search.Rules.Asked

  @o <<0xE000::utf8>>
  @c <<0xE001::utf8>>

  describe "parse/1" do
    test "with nothing said: everything, open and archived, anyone's" do
      assert Rules.parse(%{"q" => "crop"}) ==
               {:ok, %Asked{q: "crop", kinds: :all, which: :all, from: nil, prefix: false}}
    end

    test "the parameters" do
      assert {:ok, %Asked{kinds: :docs, which: :open, from: "mara"}} =
               Rules.parse(%{"q" => "crop", "in" => "docs", "state" => "open", "from" => " mara "})

      assert {:ok, %Asked{kinds: :threads, which: :archived}} =
               Rules.parse(%{"q" => "crop", "in" => "threads", "state" => "archived"})

      # One it does not know is as none.
      assert {:ok, %Asked{kinds: :all, which: :all, from: nil}} =
               Rules.parse(%{"q" => "crop", "in" => "cards", "state" => "late", "from" => ""})
    end

    test "the typed forms are taken out of the words, any case, and win over a parameter" do
      assert {:ok, %Asked{q: "crop box", kinds: :docs, which: :open, from: "mara"}} =
               Rules.parse(%{"q" => "crop From:@mara IN:docs box is:open", "in" => "threads", "state" => "archived"})

      assert {:ok, %Asked{q: "crop", kinds: :threads}} = Rules.parse(%{"q" => "in:threads crop"})

      assert {:ok, %Asked{q: "crop", kinds: :all, which: :all}} =
               Rules.parse(%{"q" => "crop in:all is:all", "in" => "docs"})
    end

    test "tag: tags typed or as a parameter, and so docs alone" do
      assert {:ok, %Asked{q: "crop", tags: ["runbook"], kinds: :docs}} = Rules.parse(%{"q" => "crop tag:runbook"})

      # Each typed is one more; the parameter is the docs' list's own (`a,b`).
      assert {:ok, %Asked{q: "crop", tags: ["runbook", "status:todo"]}} =
               Rules.parse(%{"q" => "tag:runbook crop tag:status:todo tag:runbook"})

      assert {:ok, %Asked{tags: ["a", "status:done"], kinds: :docs}} =
               Rules.parse(%{"q" => "crop", "tag" => "a, status:done,a"})

      assert {:ok, %Asked{q: "crop", tags: ["status:todo"], kinds: :docs}} =
               Rules.parse(%{"q" => "TAG:Status:todo crop in:threads"})

      assert {:ok, %Asked{q: "crop", tags: ["runbook"], kinds: :docs}} =
               Rules.parse(%{"q" => "crop", "tag" => "runbook", "in" => "threads"})

      # The typed one wins; one that is no tag stays a word, or is no parameter.
      assert {:ok, %Asked{tags: ["a"]}} = Rules.parse(%{"q" => "crop tag:a", "tag" => "b"})
      assert {:ok, %Asked{q: "crop tag:Not_one", tags: [], kinds: :all}} = Rules.parse(%{"q" => "crop tag:Not_one"})
      assert {:ok, %Asked{tags: []}} = Rules.parse(%{"q" => "crop", "tag" => "a,Not_one"})
      assert {:ok, %Asked{tags: []}} = Rules.parse(%{"q" => "crop"})
    end

    test "a form with a value it does not know, or inside quotes, stays among the words" do
      assert {:ok, %Asked{q: "crop is:late in:cards", which: :all, kinds: :all}} =
               Rules.parse(%{"q" => "crop is:late in:cards"})

      assert {:ok, %Asked{q: ~s("say from:mara now" crop), from: nil}} =
               Rules.parse(%{"q" => ~s("say from:mara now" crop)})

      # A word with a colon that is no form.
      assert {:ok, %Asked{q: "connection: close"}} = Rules.parse(%{"q" => "connection: close"})
    end

    test "only forms, or nothing: no search" do
      assert {:ok, %Asked{q: nil, from: "mara"}} = Rules.parse(%{"q" => "from:mara"})
      assert {:ok, %Asked{q: nil}} = Rules.parse(%{"q" => "  "})
      assert {:ok, %Asked{q: nil}} = Rules.parse(%{})
    end

    test "the last word as a prefix: asked for, typed last, no space after it, and a word" do
      assert {:ok, %Asked{prefix: true}} = Rules.parse(%{"q" => "crop bo", "prefix" => "1"})
      assert {:ok, %Asked{prefix: false}} = Rules.parse(%{"q" => "crop bo ", "prefix" => "1"})
      assert {:ok, %Asked{prefix: false}} = Rules.parse(%{"q" => "crop bo"})
      # A form typed last is not an unfinished word.
      assert {:ok, %Asked{q: "crop", from: "ma", prefix: false}} =
               Rules.parse(%{"q" => "crop from:ma", "prefix" => "1"})
    end

    test "refused as the docs search refuses" do
      assert Rules.parse(%{"q" => String.duplicate("a", 201)}) == {:error, {:search, :too_long}}
      assert Rules.parse(%{"q" => ["a"]}) == {:error, {:search, :not_text}}
      assert Rules.parse(%{"q" => "a" <> <<0>>}) == {:error, {:search, :nul}}
    end
  end

  describe "whose/2 and named/2" do
    @people [{"u1", "Mara"}, {"u2", "bodhi"}, {"u3", "agent"}]

    test "a person by username in any case, before the agents' words; else the agents; else nobody" do
      assert Rules.whose(nil, @people) == nil
      assert Rules.whose("mara", @people) == {:user, "u1"}
      assert Rules.whose("BODHI", @people) == {:user, "u2"}
      assert Rules.whose("agent", @people) == {:user, "u3"}
      assert Rules.whose("agents", @people) == {:agent, :any}
      assert Rules.whose("agent", [{"u1", "Mara"}]) == {:agent, :any}
      assert Rules.whose("Deployer", @people) == {:agent, :deployer}
      assert Rules.whose("ma", @people) == :nobody
    end

    test "a person named among other words: the person and the words left" do
      assert Rules.named("mara crop box", @people) == {"u1", "crop box"}
      assert Rules.named("crop @Bodhi", @people) == {"u2", "crop"}
    end

    test "not a name alone, a negated one, one in quotes, or with nothing but a negation left" do
      assert Rules.named("mara", @people) == nil
      assert Rules.named("-mara crop", @people) == nil
      assert Rules.named(~s("mara crop"), @people) == nil
      assert Rules.named("mara -crop", @people) == nil
      assert Rules.named("maranatha crop", @people) == nil
    end
  end

  test "version/1: a word that names a release, alone or among others" do
    assert Rules.version("v28") == "v28"
    assert Rules.version(" V2.1 ") == "v2.1"
    assert Rules.version("v28 card") == "v28"
    assert Rules.version("what shipped in v30?") == "v30"
    assert Rules.version("the v8 engine and v30") == "v8"
    assert Rules.version("vv30 30 v-30") == nil
    assert Rules.version("v") == nil
    assert Rules.version("version") == nil
  end

  describe "loose/1" do
    test "a token the characters part becomes a phrase of its parts" do
      assert Rules.loose("mock.css") == ~s("mock css")
      assert Rules.loose("lib/aveline/docs/search.ex crop") == ~s("lib aveline docs search ex" crop)
      assert Rules.loose("search_rules") == ~s("search rules")
      assert Rules.loose("a@b.com") == ~s("a b com")
      assert Rules.loose("<div>") == "div"
      assert Rules.loose("connection: close") == "connection close"
    end

    test "a minus stays before it; inside quotes each is a space; plain words are as they were" do
      assert Rules.loose("-bin/check crop") == ~s(-"bin check" crop)
      assert Rules.loose(~s("connection: close" -phone)) == ~s("connection  close" -phone)
      assert Rules.loose("v2-thread-search") == "v2-thread-search"
      assert Rules.loose("crop box") == "crop box"
    end

    test "a token of nothing else is nothing" do
      assert Rules.loose("... crop ./") == "crop"
      assert Rules.loose("") == ""
    end
  end

  describe "restore/2" do
    test "a mark made in the loosened text sits at the same place in the text" do
      text = "See lib/aveline/docs/search.ex and mock.css"
      marked = "See lib aveline docs #{@o}search#{@c} #{@o}ex#{@c} and mock css"
      assert Rules.restore(text, marked) == ["See lib/aveline/docs/", "search", ".", "ex", " and mock.css"]
    end

    test "whitespace, other scripts and no mark at all" do
      assert Rules.restore("a  b\n\tcröp ü", "a  b\n\t#{@o}cröp#{@c} ü") == ["a  b\n\t", "cröp", " ü"]
      assert Rules.restore("plain words", "plain words") == ["plain words"]
      assert Rules.restore("", "") == [""]
    end

    test "texts that do not line up: the loosened copy's own parts, never a wrong place" do
      assert Rules.restore("mock.css here", "#{@o}mock#{@c} css") == ["", "mock", " css"]
      assert Rules.restore("abc", "a#{@o}x#{@c}c") == ["a", "x", "c"]
      # A mark left open: the copy's parts, as the docs' search reads them.
      assert Rules.restore("abc", "a#{@o}bc") == ["a", "bc", ""]
    end
  end

  describe "snippet/2" do
    test "a short text whole; a match far in starts near it, at a word; a long tail is cut at a word" do
      assert Rules.snippet(["Drag the ", "crop", " box."]) == ["Drag the ", "crop", " box."]

      before = String.duplicate("word ", 30)
      [lead, "crop", tail] = Rules.snippet([before, "crop", " " <> String.duplicate("tail ", 80)], 120)
      assert String.starts_with?(lead, "… word")
      assert String.length(lead) <= 50
      assert String.ends_with?(tail, " …")
      refute tail =~ "tai …"
      assert String.length(lead <> "crop" <> tail) <= 124
    end

    test "whitespace runs are one space; no match is the beginning" do
      assert Rules.snippet(["a\n\n b  ", "c", "\td"]) == ["a b ", "c", " d"]
      assert Rules.snippet(["  " <> String.duplicate("word ", 100)], 22) == ["word word word word …"]
    end

    test "parts always start plain and end plain, a marked word is never cut" do
      # No room left: the next marked word is left out whole.
      assert Rules.snippet(["a ", "crop", " b ", "cropped", " c"], 9) == ["a ", "crop", " b …"]
      # Room for a part of it: it is kept whole, and the rest is left out.
      assert Rules.snippet(["a ", "crop", " b ", "cropped", " c"], 10) == ["a ", "crop", " b ", "cropped", " …"]

      for max <- 1..20 do
        parts = Rules.snippet(["a ", "crop", " b ", "cropped", " c"], max)
        assert rem(length(parts), 2) == 1, inspect(parts)
      end
    end
  end

  test "marked_words/1: lowercase, each once" do
    assert Rules.marked_words(["a ", "Crop", " b ", "cropped", " ", "crop", ""]) == ["crop", "cropped"]
    assert Rules.marked_words(["plain"]) == []
  end

  test "parse/1: offset is a whole number from 0, a thousand at most" do
    offset = fn v -> Rules.parse(%{"q" => "crop", "offset" => v}) |> elem(1) |> Map.fetch!(:offset) end
    assert Enum.map(["20", 40, "0", "-1", "x", "2.5", nil, "99999"], offset) == [20, 40, 0, 0, 0, 0, 0, 1000]
  end

  describe "alternates/1" do
    defp alts(q), do: Rules.alternates(q) |> Enum.map(&elem(&1, 0))

    test "two neighbours as one word" do
      assert alts("time zone") == ["timezone"]

      assert alts("the visual viewport bug") == [
               "thevisual viewport bug",
               "the visualviewport bug",
               "the visual viewportbug"
             ]

      assert Rules.alternates("25 mb") == [{"25mb", ["25mb"]}]
    end

    test "a word of two glued: camelCase, a number and its unit, a number's digit groups" do
      assert Rules.alternates("visualViewport") == [{~s("visual Viewport"), ["visual", "viewport"]}]
      # A digit glued to letters is itself: parted, the lone digit would be a word.
      assert alts("25mb limit") == ["25mblimit"]
      assert alts("2fa") == [] and alts("3am") == [] and alts("10x") == [] and alts("4k") == []
      # A number's groups are the phrase alone, no word of their own.
      assert Rules.alternates("50000") == [{~s("50 000"), []}]
      assert alts("1234567") == [~s("1 234 567")]
      assert alts("50,000") == ["50000"]
      # A version, a plain word and a short number are themselves.
      assert alts("v30") == [] and alts("crop") == [] and alts("404") == []
      # Two numbers are not one.
      assert alts("404 500") == []
    end

    test "none for a phrase or a word left out; six at most" do
      assert alts(~s("time zone")) == []
      assert alts("time -zone") == []
      assert length(alts("a b c d e f g h i j")) == 6
    end
  end

  test "in_order/2 and plain/1: the words as one line, as typed" do
    assert Rules.in_order("Is production down?") == " is production down "
    assert Rules.in_order("is production do", true) == " is production do"
    assert Rules.in_order("workspace-logo") == " workspace logo "
    assert Rules.in_order("crop") == nil
    assert Rules.in_order(~s("crop box")) == nil
    assert Rules.in_order("crop -box") == nil
    assert Rules.plain("The Product-docs, went DOWN.") == " the product docs went down "
    assert String.contains?(Rules.plain("Is production down? Nothing loads."), Rules.in_order("is production down"))
    refute String.contains?(Rules.plain("The product docs went down."), Rules.in_order("is production down"))
  end

  describe "merge/4" do
    defp side(matched, items), do: %{matched: matched, count: length(items), found: items}
    defp item(name, titled, matches, at_ms), do: %{name: name, titled: titled, matches: matches, at_ms: at_ms}
    defp names(merged), do: Enum.map(merged.found, fn {kind, i} -> {kind, i.name} end)

    test "a skill is counted by its name, then by what it is for, never by its prose" do
      m = &Aveline.Skills.Search.matches/3
      # Named for the words: as a title, at least 1.
      assert m.(true, 2, 40) == 2
      assert m.(true, 0, 40) == 1
      # In what it is for: under 1, over any text alone.
      assert m.(false, 1, 0) == 0.51
      assert m.(false, 90, 0) == 0.99
      # In its text alone: under 0.5, however often.
      assert m.(false, 0, 3) == 0.03
      assert m.(false, 0, 400) == 0.49
      assert m.(false, 0, 400) < m.(false, 1, 0)
      assert m.(false, 9, 0) < 1
      # Two words or more, whole in its name and what it is for: 1.
      m4 = &Aveline.Skills.Search.matches/4
      assert m4.(false, true, 2, 0) == 1
      assert m4.(false, false, 2, 0) == 0.52
      assert m4.(true, true, 3, 0) == 3
    end

    test "a skill's long text does not make a search one of every word" do
      doc = %{titled: false, matches: 2, at_ms: 5, slug: "d"}
      thread = %{titled: false, matches: 1, at_ms: 9, id: 1, whole: true}
      body = %{titled: false, matches: 0.2, at_ms: 7, name: "long"}
      other = %{titled: false, matches: 0.6, at_ms: 7, name: "described"}
      loose = %{matched: "any", count: 2, found: [other, body]}
      weak = %{matched: "all", count: 1, found: [body], strong: false, loose: loose}

      # A doc and a thread hold some of the words: they stay, the skills beside them.
      merged = Rules.merge(side("any", [doc]), side("any", [thread]), weak, :all)
      assert merged.matched == "any"
      assert merged.counts == %{docs: 1, threads: 1, skills: 2}
      assert Enum.map(merged.found, &elem(&1, 0)) == [:doc, :thread, :skill, :skill]

      # A thread holds every word: the search is of every word, and the
      # skill that holds them in its text is still one of its results.
      merged = Rules.merge(side("any", [doc]), side("all", [thread]), weak, :all)
      assert merged.matched == "all"
      assert merged.counts == %{docs: 0, threads: 1, skills: 1}

      # Nothing else holds any word: the skill is the answer, every word.
      merged = Rules.merge(none(), none(), weak, :all)
      assert merged.matched == "all"
      assert merged.counts == %{docs: 0, threads: 0, skills: 1}

      # A skill that holds them in its name and what it is for: as before.
      merged = Rules.merge(side("any", [doc]), side("any", [thread]), %{weak | strong: true, loose: nil}, :all)
      assert merged.matched == "all"
      assert merged.counts == %{docs: 0, threads: 0, skills: 1}
    end

    defp none, do: side("any", [])

    test "skills are a third side: ranked as docs are, after a doc alike and before a thread; kept by in" do
      docs = side("all", [item("d", false, 2, 7)])
      threads = side("all", [item("t", false, 2, 7)])
      skills = side("all", [item("s-name", true, 1, 1), item("s", false, 2, 7)])
      merged = Rules.merge(docs, threads, skills, :all)
      assert names(merged) == [{:skill, "s-name"}, {:doc, "d"}, {:skill, "s"}, {:thread, "t"}]
      assert merged.count == 4 and merged.counts == %{docs: 1, threads: 1, skills: 2}

      only = Rules.merge(docs, threads, skills, :skills)
      assert names(only) == [{:skill, "s-name"}, {:skill, "s"}]
      assert only.count == 2 and only.counts == %{docs: 1, threads: 1, skills: 2}
      assert names(Rules.merge(docs, threads, skills, :docs)) == [{:doc, "d"}]

      # A skill that holds only some of the words is left out when another side holds all.
      some = Rules.merge(docs, threads, side("any", [item("s", false, 9, 9)]), :all)
      assert some.counts.skills == 0 and {:skill, "s"} not in names(some)
      # And a skill that holds every word leaves the others out.
      every = Rules.merge(side("any", [item("d", false, 2, 7)]), none(), skills, :all)
      assert every.matched == "all" and every.counts == %{docs: 0, threads: 0, skills: 2}
    end

    test "skills are read unless the search asks whose messages or which tags" do
      asked = fn params -> Rules.parse(params) |> elem(1) end
      assert Rules.skills_out(asked.(%{"q" => "crop"})) == nil
      assert Rules.skills_out(asked.(%{"q" => "crop is:archived"})) == nil
      assert Rules.skills_out(asked.(%{"q" => "crop from:mara"})) == :from
      assert Rules.skills_out(asked.(%{"q" => "crop", "tag" => "runbook"})) == :tag
      assert asked.(%{"q" => "in:skills crop"}).kinds == :skills
      assert asked.(%{"q" => "crop", "in" => "skill"}).kinds == :skills
      assert asked.(%{"q" => "in:skills tag:runbook crop"}).kinds == :docs
    end

    test "a title first, then the most matches, then the newest; of two alike, the doc" do
      docs = side("all", [item("d-title", true, 1, 5), item("d-body", false, 9, 5), item("d-tie", false, 2, 7)])
      threads = side("all", [item("t-title", true, 4, 1), item("t-new", false, 2, 9), item("t-tie", false, 2, 7)])
      merged = Rules.merge(docs, threads, none(), :all)

      assert names(merged) == [
               {:thread, "t-title"},
               {:doc, "d-title"},
               {:doc, "d-body"},
               {:thread, "t-new"},
               {:doc, "d-tie"},
               {:thread, "t-tie"}
             ]

      assert merged.matched == "all"
      assert merged.count == 6
      assert merged.counts == %{docs: 3, threads: 3, skills: 0}
    end

    test "one kind kept: the counts are still both sides'" do
      docs = side("all", [item("d", false, 1, 1)])
      threads = side("all", [item("t", false, 1, 1), item("t2", false, 1, 0)])
      assert %{count: 1, counts: %{docs: 1, threads: 2}} = merged = Rules.merge(docs, threads, none(), :docs)
      assert names(merged) == [{:doc, "d"}]
      assert %{count: 2} = merged = Rules.merge(docs, threads, none(), :threads)
      assert names(merged) == [{:thread, "t"}, {:thread, "t2"}]
    end

    test "a side that fell back to any word is left out, and counts nothing, when the other holds every word" do
      docs = side("any", [item("d", true, 9, 9)])
      threads = side("all", [item("t", false, 1, 1)])

      assert %{matched: "all", count: 1, counts: %{docs: 0, threads: 1}} =
               merged = Rules.merge(docs, threads, none(), :all)

      assert names(merged) == [{:thread, "t"}]
      assert %{matched: "any", count: 2} = Rules.merge(docs, side("any", [item("t", false, 1, 1)]), none(), :all)
    end

    test "at most the limit" do
      docs = side("all", for(n <- 1..15, do: item("d#{n}", false, n, 0)))
      threads = side("all", for(n <- 1..15, do: item("t#{n}", false, n, 0)))
      merged = Rules.merge(docs, threads, none(), :all)
      assert length(merged.found) == 20
      assert merged.count == 30
      assert hd(names(merged)) == {:doc, "d15"}
    end

    test "in order as typed first, then a title, then every word in one place, then the most matches" do
      order = fn items ->
        Rules.merge(side("all", []), side("all", items), none(), :all) |> names() |> Enum.map(&elem(&1, 1))
      end

      spread = Map.merge(item("spread", false, 90, 9), %{whole: false})
      whole = Map.merge(item("whole", false, 2, 1), %{whole: true})
      titled = Map.merge(item("titled", true, 1, 1), %{whole: true})
      said = Map.merge(item("said", false, 1, 1), %{whole: true, in_order: true})
      assert order.([spread, whole, titled, said]) == ["said", "titled", "whole", "spread"]
      # A doc says nothing of either: it holds every word in one place.
      merged = Rules.merge(side("all", [item("doc", false, 1, 1)]), side("all", [spread]), none(), :all)
      assert names(merged) == [{:doc, "doc"}, {:thread, "spread"}]
    end

    test "offset passes over the best; the count is still all of them" do
      docs = side("all", for(n <- 1..15, do: item("d#{n}", false, n, 1)))
      threads = side("all", for(n <- 1..15, do: item("t#{n}", false, n, 0)))
      first = Rules.merge(docs, threads, none(), :all, 20, 0)
      rest = Rules.merge(docs, threads, none(), :all, 20, 20)
      assert length(rest.found) == 10 and rest.count == 30
      assert names(first) ++ names(rest) == names(Rules.merge(docs, threads, none(), :all, 30, 0))
      assert Rules.merge(docs, threads, none(), :all, 20, 30).found == []
    end
  end

  test "written/2: a stem as the results show it" do
    assert Rules.written("handl", ["crop", "handles"]) == "handles"
    assert Rules.written("pictur", ["pictures", "picture"]) == "pictures"
    assert Rules.written("happi", ["happy"]) == "happy"
    assert Rules.written("crop", ["box"]) == "crop"
    assert Rules.written("ex", ["exit"]) == "exit"
    assert Rules.written("crop", []) == "crop"
  end

  describe "near/2" do
    @vocabulary [
      {"crop", 9},
      {"cross", 3},
      {"connect", 4},
      {"content", 8},
      {"pictur", 5},
      {"card", 7},
      {"cart", 1},
      {"phone", 6},
      {"profil", 2},
      {"upload", 4},
      {"handl", 1}
    ]

    test "a letter too many, missing or swapped: the same word" do
      assert Rules.near(["cropp"], @vocabulary) == "crop"
      assert Rules.near(["crpo"], @vocabulary) == "crop"
      assert Rules.near(["conect"], @vocabulary) == "connect"
      assert Rules.near(["uplaod"], @vocabulary) == "upload"
      assert Rules.near(["pohne", "pohn"], @vocabulary) == "phone"
    end

    test "the word as typed or its stem, whichever is nearer" do
      # The slip is before the ending the stem drops.
      assert Rules.near(["pictres", "pictr"], @vocabulary) == "pictur"
      assert Rules.near(["profle", "profl"], @vocabulary) == "profil"
      assert Rules.near(["handels", "handel"], @vocabulary) == "handl"
      assert Rules.near(["Cropp"], @vocabulary) == "crop"
    end

    test "a wrong letter only in a word of five or more; two slips only in one of eight or more" do
      assert Rules.near(["care"], @vocabulary) == nil
      assert Rules.near(["cirt"], @vocabulary) == nil
      assert Rules.near(["phane"], @vocabulary) == "phone"
      assert Rules.near(["conet"], @vocabulary) == nil
      assert Rules.near(["connnectt"], @vocabulary) == "connect"
    end

    test "a letter more or fewer only in a word of five or more: a short word spelled right is not its neighbour" do
      assert Rules.near(["plan"], [{"plain", 9}]) == nil
      assert Rules.near(["redis", "redi"], [{"red", 9}]) == nil
      assert Rules.near(["form"], [{"from", 9}]) == "from"
      assert Rules.near(["cropp"], [{"crop", 1}]) == "crop"
      assert Rules.near(["walruss"], [{"walrus", 1}]) == "walrus"
    end

    test "not a short word, not one the texts hold, not another first letter, not another word" do
      assert Rules.near(["cro"], @vocabulary) == nil
      assert Rules.near(["card"], @vocabulary) == nil
      assert Rules.near(["cards", "card"], @vocabulary) == nil
      assert Rules.near(["xrop"], @vocabulary) == nil
      assert Rules.near(["walrus"], @vocabulary) == nil
      assert Rules.near([], @vocabulary) == nil
    end

    test "of two as near, the one more texts hold" do
      assert Rules.near(["contect"], @vocabulary) == "content"
      assert Rules.near(["carts", "cartt"], [{"cart", 1}, {"carto", 5}]) == "carto"
    end
  end
end
