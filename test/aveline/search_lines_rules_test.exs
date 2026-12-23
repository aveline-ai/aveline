defmodule Aveline.SearchLinesRulesTest do
  @moduledoc """
  An agent's search recorded against a thread, its pure half
  (`Aveline.Chat.SearchLines.Rules`): the thread a search names, the
  words kept, and the count read from a door's answer.
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.SearchLines.Rules

  test "the thread a search names: none, an id, or a refusal" do
    assert Rules.thread(nil) == {:ok, nil}
    assert Rules.thread("12") == {:ok, 12}

    for bad <- ["", "0", "-3", "abc", "1.5", "99999999999999999999999", ["1"], %{"a" => "1"}, 12] do
      assert Rules.thread(bad) == {:error, {:invalid, :search_thread, :format}}, inspect(bad)
    end
  end

  test "the words kept: trimmed as the door reads them, sixteen at most, nothing for no search" do
    assert Rules.words("  crop handles ") == "crop handles"
    assert Rules.words(~s(a "b  c" -d)) == ~s(a "b  c" -d)
    assert Rules.words(Enum.map_join(1..20, "  ", &"w#{&1}")) == Enum.map_join(1..16, " ", &"w#{&1}")

    for none <- [nil, "", "   ", String.duplicate("a", 201), "a" <> <<0>>, 7, ["a"]] do
      assert Rules.words(none) == nil, inspect(none)
    end

    assert String.length(Rules.words(String.duplicate("a", 200))) == 200
  end

  test "the count: the threads' own, else the rows; nothing for an answer that is no search's" do
    assert Rules.found(:threads, %{"matched" => "all", "count" => 41, "threads" => [1, 2]}) == 41
    assert Rules.found(:threads, %{"matched" => "all", "threads" => [1, 2]}) == 2
    assert Rules.found(:threads, %{"matched" => "all", "count" => "many", "threads" => [1]}) == 1
    # A docs list's `count` is of every doc it lists, not of the found.
    assert Rules.found(:docs, %{"matched" => "any", "count" => 90, "docs" => [1, 2, 3]}) == 3
    assert Rules.found(:questions, %{"matched" => "all", "questions" => []}) == 0
    assert Rules.found(:questions, %{"matched" => "all"}) == 0

    assert Rules.found(:threads, %{"threads" => [1], "more" => nil}) == nil
    assert Rules.found(:docs, %{"docs" => [1]}) == nil
    assert Rules.found(:docs, [1]) == nil
  end

  test "a thread keeps a hundred" do
    assert Rules.keep() == 100
  end
end
