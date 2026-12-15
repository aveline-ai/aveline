defmodule Aveline.DocsTallyTest do
  @moduledoc "The counts' answer from its rows (`Aveline.Docs.Tally`), and a list's asking for them."
  use ExUnit.Case, async: true

  alias Aveline.Docs.{Commands, Tally}

  test "the one row with no tag is the list's; every other is a tag's" do
    for {rows, expected} <- [
          {[[nil, 0, 0]], %Tally{total: 0, count: 0, tags: %{}}},
          {[["area:ci", 2, nil], [nil, 30, 5], ["done", 1, nil]],
           %Tally{total: 30, count: 5, tags: %{"area:ci" => 2, "done" => 1}}}
        ] do
      assert Tally.of_rows(rows) == expected
    end
  end

  test "a list is counted only when it asks" do
    for {params, asks?} <- [
          {%{}, false},
          {%{"counts" => "1"}, true},
          {%{"counts" => "true"}, true},
          {%{"counts" => "0"}, false},
          {%{"counts" => ["1"]}, false}
        ] do
      assert Commands.counts?(params) == asks?, inspect(params)
    end
  end
end
