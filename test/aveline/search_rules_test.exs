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

  test "version/1: one word that names a release" do
    assert Rules.version("v28") == "v28"
    assert Rules.version(" V2.1 ") == "v2.1"
    assert Rules.version("v28 card") == nil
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

  describe "merge/4" do
    defp side(matched, items), do: %{matched: matched, count: length(items), found: items}
    defp item(name, titled, matches, at_ms), do: %{name: name, titled: titled, matches: matches, at_ms: at_ms}
    defp names(merged), do: Enum.map(merged.found, fn {kind, i} -> {kind, i.name} end)

    test "a title first, then the most matches, then the newest; of two alike, the doc" do
      docs = side("all", [item("d-title", true, 1, 5), item("d-body", false, 9, 5), item("d-tie", false, 2, 7)])
      threads = side("all", [item("t-title", true, 4, 1), item("t-new", false, 2, 9), item("t-tie", false, 2, 7)])
      merged = Rules.merge(docs, threads, :all)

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
      assert merged.counts == %{docs: 3, threads: 3}
    end

    test "one kind kept: the counts are still both sides'" do
      docs = side("all", [item("d", false, 1, 1)])
      threads = side("all", [item("t", false, 1, 1), item("t2", false, 1, 0)])
      assert %{count: 1, counts: %{docs: 1, threads: 2}} = merged = Rules.merge(docs, threads, :docs)
      assert names(merged) == [{:doc, "d"}]
      assert %{count: 2} = merged = Rules.merge(docs, threads, :threads)
      assert names(merged) == [{:thread, "t"}, {:thread, "t2"}]
    end

    test "a side that fell back to any word is left out, and counts nothing, when the other holds every word" do
      docs = side("any", [item("d", true, 9, 9)])
      threads = side("all", [item("t", false, 1, 1)])
      assert %{matched: "all", count: 1, counts: %{docs: 0, threads: 1}} = merged = Rules.merge(docs, threads, :all)
      assert names(merged) == [{:thread, "t"}]
      assert %{matched: "any", count: 2} = Rules.merge(docs, side("any", [item("t", false, 1, 1)]), :all)
    end

    test "at most the limit" do
      docs = side("all", for(n <- 1..15, do: item("d#{n}", false, n, 0)))
      threads = side("all", for(n <- 1..15, do: item("t#{n}", false, n, 0)))
      merged = Rules.merge(docs, threads, :all)
      assert length(merged.found) == 20
      assert merged.count == 30
      assert hd(names(merged)) == {:doc, "d15"}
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
