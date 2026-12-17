defmodule Aveline.OnlineRulesTest do
  @moduledoc """
  Who is online, with a clock that is given (`Aveline.Online.Rules`): looked
  at, left, idle, two tabs, two devices, gone and back, a server just begun;
  and what each workspace is told of it.
  """
  use ExUnit.Case, async: true

  alias Aveline.Online.Rules

  @minute 60_000
  @t 1_000_000

  # A server that has told the whole of it, long enough ago, with nobody there.
  defp settled(at \\ @t) do
    {%{whole?: true}, state} = Rules.tell(Rules.start(at - 10 * @minute), at)
    state
  end

  defp on(state, now), do: state |> Rules.everyone(now) |> Enum.sort()

  defp told(state, now) do
    {change, state} = Rules.tell(state, now)
    {change && {Enum.sort(change.on), Enum.sort(change.off), change.whole?}, state}
  end

  test "a page looked at counts for as long as it is" do
    state = settled() |> Rules.here(:a, "ann", :looking)
    for later <- [0, 11 * @minute, 100 * @minute], do: assert(on(state, @t + later) == ["ann"])
  end

  test "left but open, it counts for ten minutes more; never looked at, not at all" do
    state = settled() |> Rules.here(:a, "ann", @t) |> Rules.here(:b, "bo", nil)
    assert on(state, @t) == ["ann"]
    assert on(state, @t + 10 * @minute - 1) == ["ann"]
    assert on(state, @t + 10 * @minute) == []
  end

  test "two tabs, two devices: any one is enough, and the last to go decides" do
    state = settled() |> Rules.here(:tab, "ann", @t - 11 * @minute) |> Rules.here(:phone, "ann", :looking)
    assert on(state, @t) == ["ann"]
    state = Rules.gone(state, :phone, @t)
    assert on(state, @t + 29_999) == ["ann"]
    assert on(state, @t + 30_000) == []
  end

  test "gone: thirty seconds more, and never longer than it would have counted open" do
    for {seen, until} <- [
          {:looking, 30_000},
          {@t, 30_000},
          {@t - 10 * @minute + 5_000, 5_000},
          {@t - 11 * @minute, 0},
          {nil, 0}
        ] do
      state = settled() |> Rules.here(:a, "ann", seen) |> Rules.gone(:a, @t)
      if until > 0, do: assert(on(state, @t + until - 1) == ["ann"], inspect(seen))
      assert on(state, @t + until) == [], inspect(seen)
    end

    assert settled() |> Rules.gone(:nobody, @t) |> on(@t) == []
  end

  test "a reload, or a socket that drops and comes back, is told to nobody" do
    {{["ann"], [], false}, state} = settled() |> Rules.here(:a, "ann", :looking) |> told(@t)
    state = Rules.gone(state, :a, @t + 5_000)
    assert {nil, state} = told(state, @t + 7_000)
    state = Rules.here(state, :b, "ann", :looking)
    assert {nil, state} = told(state, @t + 60_000)
    # And gone for good, it is told once.
    state = Rules.gone(state, :b, @t + 70_000)
    assert {nil, state} = told(state, @t + 99_999)
    assert {{[], ["ann"], false}, state} = told(state, @t + 100_000)
    assert {nil, state} = told(state, @t + 100_001)
    assert state.left == %{}
  end

  test "told to be online, one stays so for half a minute, whatever their pages say" do
    # A page that says it was left all but ten minutes ago, and goes.
    blink = fn state, at ->
      state |> Rules.here({:a, at}, "ann", at - 10 * @minute + 2_500) |> Rules.gone({:a, at}, at + 100)
    end

    {{["ann"], [], false}, state} = settled() |> blink.(@t) |> told(@t + 2_000)
    assert Rules.next(state, @t + 2_500) == @t + 32_000

    state =
      Enum.reduce(1..9, state, fn n, state ->
        at = @t + n * 3_000
        assert {nil, state} = state |> blink.(at) |> told(at + 2_000)
        state
      end)

    assert {{[], ["ann"], false}, state} = told(state, @t + 32_000)
    assert state.held == %{} and Rules.next(state, @t + 32_000) == nil
    # Come for good, the hold ends with nothing said.
    assert {{["ann"], [], false}, state} = state |> Rules.here(:b, "ann", :looking) |> told(@t + 40_000)
    assert {nil, _} = told(state, @t + 70_000)
  end

  test "a page's moment is never taken back by what it says" do
    for {before, said, is} <- [
          {nil, :looking, :looking},
          {nil, nil, nil},
          {nil, {:ago, 5}, @t - 5},
          {:looking, {:ago, 999 * @minute}, @t},
          {:looking, nil, @t},
          {@t - 9, {:ago, 999 * @minute}, @t - 9},
          {@t - 9, {:ago, 3}, @t - 3},
          {@t - 9, nil, @t - 9},
          {@t - 9, :looking, :looking}
        ],
        do: assert(Rules.heard(before, said, @t) == is, inspect({before, said}))
  end

  test "what a page may say" do
    assert Rules.parse(%{"looking" => true}) == {:ok, :looking}
    assert Rules.parse(%{"looking" => false, "ago" => 12}) == {:ok, {:ago, 12}}
    assert Rules.parse(%{"looking" => false, "ago" => nil}) == {:ok, nil}

    for wrong <-
          [nil, [], %{}, %{"looking" => "yes"}, %{"looking" => false}] ++
            for(ago <- [-1, 1.5, "9", %{}], do: %{"looking" => false, "ago" => ago}),
        do: assert(Rules.parse(wrong) == :error, inspect(wrong))
  end

  test "a server just begun says who has come and of nobody that they are away; then the whole" do
    state = Rules.start(@t) |> Rules.here(:a, "ann", :looking) |> Rules.here(:b, "bo", nil)
    assert {{["ann"], [], false}, state} = told(state, @t + 2_000)
    assert {nil, state} = told(state, @t + 4_000)
    state = Rules.gone(state, :a, @t + 5_000)
    # Ann went; it is not told before the whole is.
    assert {nil, state} = told(state, @t + 74_999)
    assert Rules.next(state, @t + 74_999) == @t + 75_000

    {change, state} = Rules.tell(state, @t + 75_000)
    assert change.whole? and Enum.empty?(change.on) and MapSet.equal?(change.about, MapSet.new(["bo"]))
    assert {nil, _} = told(state, @t + 75_001)
  end

  test "it wakes when somebody next stops counting, or the settling ends; not for one looked at" do
    assert Rules.next(settled(), @t) == nil
    assert Rules.next(Rules.start(@t), @t) == @t + 75_000
    assert settled() |> Rules.here(:a, "ann", :looking) |> Rules.next(@t) == nil
    state = settled() |> Rules.here(:a, "ann", @t - @minute) |> Rules.here(:b, "bo", @t)
    assert Rules.next(state, @t) == @t + 9 * @minute
    assert state |> Rules.here(:c, "cy", :looking) |> Rules.gone(:c, @t) |> Rules.next(@t) == @t + 30_000
  end

  test "fifty who come back are one line a workspace, with its own people alone" do
    people = for n <- 1..50, do: "p#{n}"
    state = Enum.reduce(people, settled(), &Rules.here(&2, {:page, &1}, &1, :looking))
    {change, _} = Rules.tell(state, @t)
    members = for(p <- people, do: {"w1", p}) ++ [{"w2", "p1"}, {"w2", "quiet"}, {"w3", "quiet"}]

    assert [{"w1", one}, {"w2", %{on: ["p1"], off: [], whole: false}}] = Rules.lines(change, members)
    assert length(one.on) == 50
  end

  test "one asked for is told apart, whatever changed" do
    {change, state} = settled() |> Rules.ask("w1") |> Rules.tell(@t)
    assert MapSet.to_list(change.asked) == ["w1"] and Rules.lines(change, []) == []
    assert {nil, _} = Rules.tell(state, @t)

    {change, _} = settled() |> Rules.here(:a, "ann", :looking) |> Rules.ask("w1") |> Rules.tell(@t)
    assert [{"w2", _}] = Rules.lines(change, [{"w1", "ann"}, {"w2", "ann"}])
  end

  test "what a page is told as it comes is of its workspace's people, and whole only once that is known" do
    on = MapSet.new(["ann", "stranger"])
    assert Rules.whole(on, true, ["bo", "ann"]) == %{on: ["ann"], off: [], whole: true}
    assert Rules.whole(on, false, ["bo"]) == %{on: [], off: [], whole: false}
  end
end
