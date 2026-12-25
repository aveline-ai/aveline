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

  test "the words fit the table's 200 code points, cut between whole characters" do
    accented = String.duplicate("e\u0301", 150)
    assert String.length(accented) == 150
    assert Rules.words(accented) == String.duplicate("e\u0301", 100)
    family = "\u{1F468}\u200D\u{1F469}\u200D\u{1F467}\u200D\u{1F466}"
    assert Rules.words(String.duplicate(family, 40)) == String.duplicate(family, 28)
    # 199 letters, then a character of two code points: it is left out whole.
    assert Rules.words(String.duplicate("a", 199) <> "e\u0301") == String.duplicate("a", 199)
    # The cut leaves no space at the end.
    assert Rules.words(String.duplicate("a", 198) <> " " <> "e\u0301") == String.duplicate("a", 198)
    assert Rules.max_points() == 200
    assert Rules.words("a" <> String.duplicate("\u0301", 250)) == nil
  end

  test "a later page of a search: before or offset, not an empty one or the first" do
    assert Rules.paged?(%{"q" => "a", "before" => "5_7"})
    assert Rules.paged?(%{"q" => "a", "offset" => "20"})

    for first <- [%{"q" => "a"}, %{"q" => "a", "offset" => "0"}, %{"q" => "a", "before" => ""}],
        do: refute(Rules.paged?(first))
  end

  test "the count: the threads' own, else the rows; nothing for an answer that is no search's" do
    assert Rules.found(:threads, %{"matched" => "all", "count" => 41, "threads" => [1, 2]}) == 41
    assert Rules.found(:threads, %{"matched" => "all", "threads" => [1, 2]}) == 2
    assert Rules.found(:threads, %{"matched" => "all", "count" => "many", "threads" => [1]}) == 1
    # A docs list's `count` is of every doc it lists, not of the found.
    assert Rules.found(:docs, %{"matched" => "any", "count" => 90, "docs" => [1, 2, 3]}) == 3
    assert Rules.found(:questions, %{"matched" => "all", "questions" => []}) == 0
    assert Rules.found(:questions, %{"matched" => "all"}) == 0
    assert Rules.found(:skills, %{"matched" => "all", "skills" => [1, 2]}) == 2
    assert Rules.found(:skills, %{"matched" => "any", "skills" => []}) == 0
    # The deployer's read of what the instance holds (no `q`) is no search.
    assert Rules.found(:skills, %{"skills" => [1, 2], "caps" => %{}}) == nil

    assert Rules.found(:threads, %{"threads" => [1], "more" => nil}) == nil
    assert Rules.found(:docs, %{"docs" => [1]}) == nil
    assert Rules.found(:docs, [1]) == nil
  end

  describe "a write that found no connection" do
    import ExUnit.CaptureLog

    defp counted(answers) do
      {:ok, calls} = Agent.start_link(fn -> answers end)

      {fn ->
         case Agent.get_and_update(calls, fn [next | rest] -> {next, rest} end) do
           {:raise, error} -> raise error
           value -> value
         end
       end, fn -> length(Agent.get(calls, & &1)) end}
    end

    test "is tried once more after a pause, and its line is the answer" do
      busy = %DBConnection.ConnectionError{
        message: "connection not available and request was dropped from queue after 2000ms"
      }

      {write, left} = counted([{:raise, busy}, %{id: 1}, :never])

      log = capture_log(fn -> assert Aveline.Chat.SearchLines.retrying(write, 0) == %{id: 1} end)
      assert log =~ "is recorded again after"
      assert left.() == 1
    end

    test "that fails twice fails: the second is not tried again" do
      busy = %DBConnection.ConnectionError{message: "tcp recv: closed"}
      {write, left} = counted([{:raise, busy}, {:raise, busy}, :never])

      capture_log(fn ->
        assert_raise DBConnection.ConnectionError, fn -> Aveline.Chat.SearchLines.retrying(write, 0) end
      end)

      assert left.() == 1
    end

    test "a refusal, or any other failure, is not tried again; a write that works is run once" do
      {write, left} = counted([{:raise, %Postgrex.Error{message: "value too long"}}, :never])
      assert_raise Postgrex.Error, fn -> Aveline.Chat.SearchLines.retrying(write, 0) end
      assert left.() == 1

      {write, left} = counted([nil, :never])
      assert Aveline.Chat.SearchLines.retrying(write, 0) == nil
      assert left.() == 1
    end
  end

  test "a thread keeps a hundred" do
    assert Rules.keep() == 100
  end
end
