defmodule Aveline.DocWordsTest do
  @moduledoc """
  Ported from the Workshop's `Workshop.DocWordsTest`: docs replaced the
  knowledge base, so no sentence the server answers says "fact" or
  "truth". v2 adds the owner's naming: the section is the Chat, so no
  sentence says "Inbox" (the agents' `inbox` door is a name, not a word a
  person reads). Dropped: the Workshop's Elm page and `bin/workshop` checks
  (the client is another PR's; the CLI is not in this repo).
  """
  use ExUnit.Case, async: true

  defp strings(text) do
    text
    |> then(&Regex.replace(~r/"""[\s\S]*?"""/, &1, ""))
    |> String.split("\n")
    |> Enum.reject(&String.starts_with?(String.trim_leading(&1), "#"))
    |> Enum.reject(&(&1 =~ ~r/^\s*@(doc|moduledoc|spec)\b/))
    |> Enum.flat_map(fn line -> Regex.scan(~r/"((?:[^"\\\n]|\\.)*)"/, line) |> Enum.map(fn [_, s] -> s end) end)
  end

  defp said(pattern) do
    for f <- Path.wildcard("lib/**/*.ex"),
        s <- strings(File.read!(f)),
        s =~ pattern,
        not (s =~ ~r/SELECT|INSERT|UPDATE|DELETE|JOIN|WHERE/),
        do: {f, s}
  end

  test "the server says no word fact or truth to a person or an agent" do
    assert said(~r/\b(truths?|facts?)\b/i) == []
  end

  test "the server never calls the Chat an Inbox" do
    assert said(~r/\bInbox\b/) == []
  end
end
