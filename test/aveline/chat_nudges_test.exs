defmodule Aveline.ChatNudgesTest do
  @moduledoc "Which lines of a workspace may change a reader's bell there, and how hints are gathered (`Aveline.Chat.Bell.Nudges`)."
  use ExUnit.Case, async: true

  alias Aveline.Chat.Bell.Nudges

  defp said(author, kind, tagged \\ []),
    do: %{"message_id" => 1, "author_id" => author, "kind" => kind, "tagged" => tagged}

  test "a message rings for whom the bell counts it" do
    for {line, rings?} <- [
          {said(nil, "text"), true},
          {said(nil, "approval"), true},
          {said(nil, "form"), false},
          {said(nil, "system"), false},
          {said("other", "text"), false},
          {said("other", "text", ["third"]), false},
          {said("other", "text", ["third", "me"]), true},
          {said("other", "answer"), true},
          {said("me", "text"), true}
        ] do
      assert Nudges.rings?(line, "me") == rings?, inspect(line)
    end
  end

  test "other lines ring but for those no bell counts; one not known does" do
    for kind <- ~w(archived unarchived withdrawn agents members new), do: assert(Nudges.rings?(%{"kind" => kind}, "me"))

    for kind <- ~w(status thread release doc docs skills logo photo),
        do: refute(Nudges.rings?(%{"kind" => kind}, "me"))

    assert Nudges.own_rings?("read") and Nudges.own_rings?("note")
    refute Nudges.own_rings?("pinned") or Nudges.own_rings?("doc_pinned")
  end

  test "a hundred lines are two hints, and the last line is in one" do
    {:wait, state} = Nudges.hear(Nudges.start(), "a")
    {{:say, first}, state} = Nudges.due(state)
    assert first == MapSet.new(["a"])

    state =
      Enum.reduce(1..99, state, fn n, state ->
        {:quiet, state} = Nudges.hear(state, if(n == 99, do: "b", else: "a"))
        state
      end)

    {{:say, second}, state} = Nudges.due(state)
    assert second == MapSet.new(["a", "b"])
    assert {:rest, state} = Nudges.due(state)
    assert {:wait, _} = Nudges.hear(state, "a")
  end
end
