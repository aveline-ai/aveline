defmodule Aveline.DocsPinRulesTest do
  @moduledoc """
  What a press of a doc's or a view's pin does (`Aveline.Docs.PinRules`),
  over every state: wanted or not, pinned or not, with room or none.
  """
  use ExUnit.Case, async: true

  alias Aveline.Docs.PinRules

  @full PinRules.max_pins()

  for {name, want, pinned, count, expected} <- [
        {"pinned", true, false, 0, {:ok, :pin}},
        {"the last there is room for", true, false, @full - 1, {:ok, :pin}},
        {"one too many", true, false, @full, {:error, {:conflict, {:pins_full, :docs}}}},
        {"past the most (a deleted doc brought back)", true, false, @full + 1,
         {:error, {:conflict, {:pins_full, :docs}}}},
        {"pinned twice is once, full or not", true, true, @full, {:ok, :nothing}},
        {"pinned twice", true, true, 1, {:ok, :nothing}},
        {"unpinned", false, true, 1, {:ok, :unpin}},
        {"unpinned when full", false, true, @full, {:ok, :unpin}},
        {"unpinned, not pinned", false, false, 0, {:ok, :nothing}},
        {"unpinned, not pinned, when full", false, false, @full, {:ok, :nothing}}
      ] do
    test name do
      assert PinRules.decide(:docs, unquote(want), %{pinned: unquote(pinned), count: unquote(count)}) ==
               unquote(Macro.escape(expected))
    end
  end

  test "a refusal says which of the two is full" do
    assert PinRules.decide(:views, true, %{pinned: false, count: @full}) == {:error, {:conflict, {:pins_full, :views}}}
  end
end
