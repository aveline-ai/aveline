defmodule Aveline.ThreadSearchRulesTest do
  use ExUnit.Case, async: true

  alias Aveline.Chat.ThreadSearch.Rules
  alias Aveline.Chat.ThreadSearch.Rules.{Asked, Found}

  @o <<0xE000::utf8>>
  @c <<0xE001::utf8>>

  test "which threads archived= names: none the open, 1 the archived, all both; anything else the open" do
    assert Rules.which(nil) == :open
    assert Rules.which("1") == :archived
    assert Rules.which("all") == :all
    assert Rules.which("0") == :open
    assert Rules.which("ALL") == :open
    assert Rules.which(["all"]) == :open
    assert Rules.which(%{"a" => 1}) == :open
  end

  test "parse: no words is no search; the words trimmed; the prefix only as the box types" do
    assert Rules.parse(%{}) == {:ok, %Asked{q: nil, which: :open, prefix: false}}
    assert Rules.parse(%{"q" => "   ", "archived" => "1"}) == {:ok, %Asked{q: nil, which: :archived, prefix: false}}

    assert Rules.parse(%{"q" => " pin a doc ", "archived" => "all"}) ==
             {:ok, %Asked{q: "pin a doc", which: :all, prefix: false}}

    assert {:ok, %Asked{q: "pi", prefix: true}} = Rules.parse(%{"q" => "pi", "prefix" => "1"})
    assert {:ok, %Asked{q: "pin", prefix: false}} = Rules.parse(%{"q" => "pin ", "prefix" => "1"})
    assert {:ok, %Asked{prefix: false}} = Rules.parse(%{"q" => "pi", "prefix" => "yes"})
    assert {:ok, %Asked{q: nil, prefix: false}} = Rules.parse(%{"prefix" => "1"})
  end

  test "parse refuses a search too long, not text, or with a NUL: the docs search's bounds" do
    assert Rules.parse(%{"q" => String.duplicate("a", 200)}) |> elem(0) == :ok
    assert Rules.parse(%{"q" => String.duplicate("a", 201)}) == {:error, {:search, :too_long}}
    assert Rules.parse(%{"q" => ["a"]}) == {:error, {:search, :not_text}}
    assert Rules.parse(%{"q" => %{"a" => "b"}}) == {:error, {:search, :not_text}}
    assert Rules.parse(%{"q" => "a" <> <<0>> <> "b"}) == {:error, {:search, :nul}}
    assert Rules.per_minute() == Aveline.Docs.SearchRules.per_minute()
  end

  defp marked(over \\ %{}) do
    Map.merge(
      %{
        thread_id: 7,
        in_question: false,
        in_title: true,
        in_summary: false,
        title: "hover-#{@o}card#{@c}-on-phones",
        summary: nil,
        snippet: nil,
        questions: []
      },
      over
    )
  end

  test "found: where it matched in the order a row shows it, the title as parts" do
    assert Rules.found(marked()) == %Found{
             thread_id: 7,
             matched_in: ["title"],
             title: ["hover-", "card", "-on-phones"],
             summary: nil,
             questions: []
           }

    f =
      Rules.found(
        marked(%{
          in_question: true,
          in_summary: true,
          summary: "A person's card opens above.",
          snippet: "A person's #{@o}card#{@c} opens above.",
          questions: ["What does a #{@o}card#{@c} show?"]
        })
      )

    assert f.matched_in == ["question", "title", "summary"]
    assert f.questions == [["What does a ", "card", " show?"]]
    assert f.summary == ["A person's ", "card", " opens above."]
  end

  test "a summary with no match in it shows its beginning, plain, cut as a snippet is" do
    assert Rules.summary_parts(nil, nil) == nil
    assert Rules.summary_parts(nil, "x") == nil
    assert Rules.summary_parts("Pins lead the list.", nil) == ["Pins lead the list."]

    long = String.duplicate("word ", 100)
    assert [one] = Rules.summary_parts(long, nil)
    assert String.length(one) == 241
    assert String.ends_with?(one, "…")

    # In found/1 a snippet is only read when the summary matched.
    assert Rules.found(marked(%{summary: "Pins lead.", snippet: "#{@o}Pins#{@c} lead."})).summary == ["Pins lead."]
  end

  test "a summary's snippet says where it was cut: an ellipsis before, after, both or neither" do
    whole = "One two three four five six seven eight nine ten."
    assert Rules.summary_parts(whole, "One #{@o}two#{@c} three") == ["One ", "two", " three …"]
    assert Rules.summary_parts(whole, "eight #{@o}nine#{@c} ten.") == ["… eight ", "nine", " ten."]
    assert Rules.summary_parts(whole, "four #{@o}five#{@c} six") == ["… four ", "five", " six …"]

    assert Rules.summary_parts(whole, "One two three four #{@o}five#{@c} six seven eight nine ten.") ==
             ["One two three four ", "five", " six seven eight nine ten."]

    # Line breaks in the summary are spaces in the snippet: still its beginning.
    assert Rules.summary_parts("One\ntwo  three", "One #{@o}two#{@c} three") == ["One ", "two", " three"]
    # A snippet that ends on a marked word.
    assert Rules.summary_parts(whole, "three #{@o}four#{@c}") == ["… three ", "four", " …"]
    # The database leaves a closing full stop off a fragment: no words follow, no ellipsis.
    assert Rules.summary_parts(whole, "eight #{@o}nine#{@c} ten") == ["… eight ", "nine", " ten"]
    assert Rules.summary_parts("(One) two three.", "One #{@o}two#{@c} three") == ["One ", "two", " three"]
    # Words the summary does not hold as shown (it never should): no ellipsis is claimed.
    assert Rules.summary_parts(whole, "other #{@o}words#{@c}") == ["other ", "words", ""]
  end

  test "a summary cannot forge a mark: its own private characters are taken out" do
    assert Rules.summary_parts("a #{@o}b#{@c} c", nil) == ["a b c"]
  end

  test "a thread's reference is #N, as a message names a thread" do
    assert Rules.ref(12) == "#12"
  end

  defp q(name, rank), do: %{question: name, rank: rank}

  test "merge: best first by rank; of two alike the doc's first; each side keeps its order" do
    docs = %{matched: "all", questions: [q("d1", 0.5), q("d2", 0.2)]}
    threads = %{matched: "all", questions: [q("t1", 0.5), q("t2", 0.3)]}
    assert %{matched: "all", questions: qs} = Rules.merge(docs, threads)
    assert Enum.map(qs, & &1.question) == ["d1", "t1", "t2", "d2"]

    same = %{matched: "all", questions: [q("a", 0.1), q("b", 0.1), q("c", 0.1)]}
    assert Rules.merge(same, %{matched: "all", questions: []}).questions |> Enum.map(& &1.question) == ["a", "b", "c"]
  end

  test "merge: a side that fell back to any word is left out when the other holds every word" do
    any = %{matched: "any", questions: [q("loose", 0.9)]}
    all = %{matched: "all", questions: [q("exact", 0.1)]}
    none = %{matched: "all", questions: []}

    assert Rules.merge(any, all) == %{matched: "all", questions: [q("exact", 0.1)]}
    assert Rules.merge(all, any) == %{matched: "all", questions: [q("exact", 0.1)]}

    assert Rules.merge(any, %{matched: "any", questions: [q("t", 1.0)]}).questions |> Enum.map(& &1.question) == [
             "t",
             "loose"
           ]

    assert Rules.merge(any, %{matched: "any", questions: []}) == %{matched: "any", questions: [q("loose", 0.9)]}
    assert Rules.merge(none, none) == %{matched: "all", questions: []}
  end

  test "merge: twenty at most, docs' and threads' together" do
    docs = %{matched: "all", questions: for(i <- 1..20, do: q("d#{i}", 1.0 - i / 100))}
    threads = %{matched: "all", questions: for(i <- 1..20, do: q("t#{i}", 1.0 - i / 100))}
    qs = Rules.merge(docs, threads).questions
    assert length(qs) == Rules.questions()
    assert Enum.map(Enum.take(qs, 4), & &1.question) == ["d1", "t1", "d2", "t2"]
    assert length(Rules.merge(docs, threads, 3).questions) == 3
  end

  describe "the words a search sends (the docs' rule, which the threads' search shares)" do
    alias Aveline.Docs.SearchRules

    test "plain words go as typed" do
      assert SearchRules.words("how do I pin") == %{
               all: "how do I pin",
               any: "how or do or i or pin",
               head: nil,
               last: nil
             }

      assert SearchRules.words("\"gate notes\" -draft").all == "\"gate notes\" -draft"
    end

    test "a minus narrows a search that has a word to find" do
      assert SearchRules.words("notes -walrus") == %{all: "notes -walrus", any: "notes", head: nil, last: nil}
    end

    test "a search of only minuses is read as its words" do
      assert SearchRules.words("-walrus") == %{all: "walrus", any: "walrus", head: nil, last: nil}
      assert SearchRules.words("-walrus -notes") == %{all: "walrus notes", any: "walrus or notes", head: nil, last: nil}
      assert SearchRules.words("-wal", prefix: true) == %{all: "wal", any: "wal", head: "", last: "wal"}
    end

    test "a search whose every term is negated is its words, phrases included; empty quotes before a term are nothing" do
      assert SearchRules.words("-\"a phrase\"").all == "\"a phrase\""
      assert SearchRules.words("-\"a phrase\" -walrus").all == "\"a phrase\" walrus"
      assert SearchRules.words("-\"a - phrase\"").all == "\"a phrase\""
      # A phrase to find, a word left out: the minus stays; and a minus inside a phrase is not a term's.
      assert SearchRules.words("\"a phrase\" -walrus").all == "\"a phrase\" -walrus"
      assert SearchRules.words("-\"a -phrase\" walrus").all == "-\"a -phrase\" walrus"
      assert SearchRules.words("\"\"-walrus").all == "walrus"
      assert SearchRules.words("-\"\"walrus").all == "walrus"
      assert SearchRules.words("\"\"" <> String.duplicate("-", 60) <> "walrus").all == "walrus"
      assert SearchRules.words("notes \"\"" <> String.duplicate("-", 60) <> "walrus").all == "notes -walrus"
      assert SearchRules.words("\"\" \"\"").all == ""
    end

    test "several minuses before a word are one, and a token with no letter, digit or quote is no word" do
      assert SearchRules.words("notes " <> String.duplicate("-", 60) <> "walrus").all == "notes -walrus"
      assert SearchRules.words(String.duplicate("-", 60)) == %{all: "", any: "", head: nil, last: nil}
      assert SearchRules.words(String.duplicate("- ", 40) <> "walrus").all == "walrus"
      assert SearchRules.words("& | ! walrus ( )").all == "walrus"
      # Never more minuses in a row than words: sixteen at most.
      deep = SearchRules.words(Enum.map_join(1..40, " ", fn i -> "---w#{i}" end)).all
      assert length(String.split(deep)) == SearchRules.max_words()
      refute deep =~ "--"
    end

    test "what the database raises on a search's words, and what it raises on ours" do
      pg = fn code, message -> %Postgrex.Error{postgres: %{code: code, message: message}} end
      assert Aveline.Docs.Search.unreadable?(pg.(:internal_error, "tsquery stack too small"))
      assert Aveline.Docs.Search.unreadable?(pg.(:syntax_error, "syntax error in tsquery: \"a b\""))
      assert Aveline.Docs.Search.unreadable?(pg.(:program_limit_exceeded, "word is too long"))
      assert Aveline.Docs.Search.unreadable?(pg.(:statement_too_complex, "stack depth limit exceeded"))
      refute Aveline.Docs.Search.unreadable?(pg.(:internal_error, "something else"))
      refute Aveline.Docs.Search.unreadable?(pg.(:undefined_column, "column s.nope does not exist"))
      refute Aveline.Docs.Search.unreadable?(pg.(:query_canceled, "canceling statement due to statement timeout"))
      refute Aveline.Docs.Search.unreadable?(%RuntimeError{message: "tsquery stack too small"})
    end
  end
end
