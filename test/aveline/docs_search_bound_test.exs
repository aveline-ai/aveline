defmodule Aveline.DocsSearchBoundTest do
  @moduledoc """
  A search that runs out of its time is `{:error, :slow}` (the door's 429
  `search_slow`), never a 500: the statement timeout (2 s) inside
  `Aveline.Docs.Search.bounded/2`. Replaces the Workshop's test that
  lowered `search_timeout_ms` (no such config in v2).
  """
  use Aveline.DataCase, async: false

  @tag :slow
  test "a statement past the timeout is slow, and the slot is given back" do
    assert Aveline.Docs.Search.bounded(fn -> Repo.query!("SELECT pg_sleep(3)", []) end) == {:error, :slow}
    assert Aveline.Docs.SearchSlots.held() == 0
    assert {:ok, 1} = Aveline.Docs.Search.bounded(fn -> 1 end)
  end

  @tag :slow
  test "a tally past its own timeout is no tally, and what was read before it stands" do
    assert Aveline.Docs.Search.bounded(fn ->
             before = Repo.query!("SELECT 1", []).rows
             {before, Aveline.Docs.Tallies.tried(fn -> Repo.query!("SELECT pg_sleep(3)", []) end)}
           end) == {:ok, {[[1]], nil}}

    assert Aveline.Docs.Tallies.tried(fn -> Repo.query!("SELECT pg_sleep(3)", []) end) == nil
    assert Aveline.Docs.Tallies.tried(fn -> 7 end) == 7
  end
end
