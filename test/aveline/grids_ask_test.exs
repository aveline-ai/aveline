defmodule Aveline.GridsAskTest do
  @moduledoc """
  What a mock grid asks (docs/api.md, "Mock grids"): a pick unless it
  says look, at the agent's door, in the column and on the wire; and the
  column's migration, read from its source and as built (expand-only: one
  nullable column the release still serving never reads).
  """
  use Aveline.DataCase, async: true

  alias Aveline.Chat.Grids.{Grid, Rules}
  alias Aveline.Chat.Reviews.Review.Item
  alias Aveline.Chat.Reviews.Rules, as: ReviewRules

  @path "priv/repo/migrations/20261224000000_grid_ask.exs"

  defp grid(fields),
    do:
      Map.merge(
        %{"variants" => ["Before", "After"], "pages" => ["Desktop"], "cells" => cells()},
        fields
      )

  defp cells,
    do: [
      %{"variant" => "Before", "page" => "Desktop", "image" => 0},
      %{"variant" => "After", "page" => "Desktop", "image" => 1}
    ]

  test "at the door: left out or pick is a pick, look is a look, anything else is refused" do
    rows = [
      {%{}, {:ok, :pick}},
      {%{"ask" => nil}, {:ok, :pick}},
      {%{"ask" => "pick"}, {:ok, :pick}},
      {%{"ask" => "look"}, {:ok, :look}},
      {%{"ask" => "Look"}, :refused},
      {%{"ask" => " look"}, :refused},
      {%{"ask" => ""}, :refused},
      {%{"ask" => "choose"}, :refused},
      {%{"ask" => true}, :refused},
      {%{"ask" => 0}, :refused},
      {%{"ask" => ["look"]}, :refused}
    ]

    for {fields, expected} <- rows do
      answer =
        case Rules.check(grid(fields), 2) do
          {:ok, %Grid{ask: ask}} -> {:ok, ask}
          {:error, {:invalid, :grid, :ask}} -> :refused
        end

      assert answer == expected, inspect(fields)
      # The same as a JSON string, as the door receives it.
      assert match?({:ok, _}, Rules.check(Jason.encode!(grid(fields)), 2)) == (expected != :refused)
    end
  end

  test "the layout's own refusals come first: a bad grid that also says look is told of its layout" do
    assert Rules.check(grid(%{"ask" => "nope", "variants" => []}), 2) ==
             {:error, {:invalid, :grid, {:names, :variant, :count}}}
  end

  test "the column read: look only where it says so; null and anything else is a pick" do
    for {stored, ask} <- [{"look", :look}, {"pick", :pick}, {nil, :pick}, {"", :pick}, {"LOOK", :pick}, {7, :pick}] do
      assert Rules.ask(stored) == ask, inspect(stored)
    end
  end

  test "the word written and sent is the one read back" do
    for ask <- [:pick, :look] do
      assert Rules.ask(Rules.ask_word(ask)) == ask
    end

    assert Rules.ask_word(:look) == "look"
    assert Rules.ask_word(:pick) == "pick"
  end

  test "a look's line: the number, the cell's names and the note quoted, no mark" do
    item = %Item{
      variant: 1,
      page: 0,
      variant_name: "After",
      page_name: ~s(Say "hi"),
      file_id: 3,
      picked: false,
      note: "a\\b"
    }

    assert ReviewRules.note_line(3, item) == ~S(3. cell: "After" / "Say \"hi\"" | note: "a\\b")
  end

  describe "the migration" do
    test "is expand-only: one nullable column added, nothing dropped, renamed or constrained" do
      source = File.read!(@path)
      [_, change] = String.split(source, "def change do", parts: 2)
      assert change =~ "alter table(:grids) do"
      assert change =~ "add :ask, :text\n"
      refute change =~ ~r/null: false|default:|remove|modify|rename|drop|execute|constraint|index/
    end

    test "gives up on a lock it cannot take soon" do
      assert File.read!(@path) =~ "SET LOCAL lock_timeout TO '5s'"
    end

    test "as built: nullable, no default, so the release still serving writes a grid without it" do
      assert Repo.query!(
               "SELECT is_nullable, column_default, data_type FROM information_schema.columns " <>
                 "WHERE table_name = 'grids' AND column_name = 'ask'",
               []
             ).rows == [["YES", nil, "text"]]
    end
  end
end
