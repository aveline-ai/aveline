defmodule Aveline.SearchHintTest do
  use ExUnit.Case, async: true

  alias Aveline.Search.Hint

  describe "text/2" do
    test "a good answer has no hint, wherever it searched" do
      for place <- [:threads, :docs, :questions, :skills], which <- [:open, :archived, :all] do
        assert Hint.text(place, %{matched: "all", found: 3, which: which}) == nil
      end

      assert Hint.text(:docs, %{matched: "all", found: 1}) == nil
    end

    test "results that hold only some of the words are leads" do
      for place <- [:threads, :docs, :questions, :skills] do
        hint = Hint.text(place, %{matched: "any", found: 2, which: :all})
        assert hint =~ "hold only some"
        assert hint =~ "leads"
        assert hint =~ "the words the doc or the code would use"
      end
    end

    test "the nearest words are leads too" do
      hint = Hint.text(:docs, %{matched: "near", found: 1})
      assert hint =~ "nearest words"
      assert hint =~ "leads"
    end

    test "nothing found says to try other words, whatever matched says" do
      for matched <- ["all", "any", "near"], place <- [:docs, :questions] do
        hint = Hint.text(place, %{matched: matched, found: 0})
        assert hint =~ "Nothing matched."
        assert hint =~ "the words the doc or the code would use"
        refute hint =~ "archived"
      end
    end

    test "nothing found among the skills says to check the spelling first: no nearest words are read there" do
      for matched <- ["all", "any", "near"] do
        assert Hint.text(:skills, %{matched: matched, found: 0}) ==
                 "Nothing matched. A misspelt word finds nothing here: check the spelling, " <>
                   "then try the words the skill itself would use (its name, a command, a file name)."
      end
    end

    test "nothing in the open threads says the archived ones were not searched" do
      hint = Hint.text(:threads, %{matched: "all", found: 0, which: :open})
      assert hint =~ "archived threads were not searched"
      assert hint =~ "--all"
      assert hint =~ "the words the doc or the code would use"
    end

    test "nothing in all the threads, or in the archived, says nothing of --all" do
      for which <- [:all, :archived] do
        hint = Hint.text(:threads, %{matched: "all", found: 0, which: which})
        assert hint =~ "Nothing matched."
        refute hint =~ "--all"
      end
    end

    test "open threads that hold only some of the words: leads, and the archived were not searched" do
      hint = Hint.text(:threads, %{matched: "any", found: 1, which: :open})
      assert hint =~ "leads"
      assert hint =~ "Archived threads were not searched"
      assert hint =~ "--all"
      assert hint =~ "the words the doc or the code would use"
    end

    test "some of the words in all the threads, or in the archived, or in the docs: nothing of --all" do
      for which <- [:all, :archived] do
        hint = Hint.text(:threads, %{matched: "any", found: 1, which: which})
        assert hint =~ "leads"
        refute hint =~ "--all"
      end

      refute Hint.text(:docs, %{matched: "any", found: 1}) =~ "--all"
      refute Hint.text(:questions, %{matched: "any", found: 1}) =~ "--all"
    end

    test "a hint is one line, short, and plain words" do
      for place <- [:threads, :docs, :questions, :skills],
          matched <- ["all", "any", "near"],
          found <- [0, 2],
          which <- [:open, :archived, :all],
          hint = Hint.text(place, %{matched: matched, found: found, which: which}) do
        assert String.length(hint) <= 280
        refute hint =~ "\n"
        refute hint =~ ~r/[<>{}]/
      end
    end
  end

  describe "field/2" do
    test "a field when there is a hint, nothing when there is none" do
      assert [{"hint", hint}] = Hint.field(:questions, %{matched: "any", found: 1})
      assert is_binary(hint)
      assert Hint.field(:questions, %{matched: "all", found: 1}) == []
    end
  end
end
