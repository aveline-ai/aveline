defmodule Aveline.ThreadSearchMigrationTest do
  @moduledoc """
  The three migrations that store a thread's searchable words, read from
  their source (a lock held against a live request cannot be staged in a
  test's one transaction): the first adds a table, two functions and two
  triggers, alters no table a request writes, takes `threads` before
  `thread_records`, writes no row and gives up on a lock it cannot take
  soon; the backfill and the index each run outside a transaction and
  outside the migration lock; the index is built concurrently and is
  alone in its migration. What they build is tested at the doors
  (`AvelineWeb.Workshop.ThreadSearchTest`, "the stored words").
  """
  use ExUnit.Case, async: true

  @table "priv/repo/migrations/20261226000000_thread_search.exs"
  @backfill "priv/repo/migrations/20261226000001_thread_search_backfill.exs"
  @index "priv/repo/migrations/20261226000002_thread_search_index.exs"

  defp up(path) do
    [_, up] = path |> File.read!() |> String.split("def up do", parts: 2)
    up |> String.split("def down", parts: 2) |> hd()
  end

  test "the table's migration gives up on a lock it cannot take soon, and runs in one transaction" do
    source = File.read!(@table)
    assert source =~ "SET LOCAL lock_timeout TO '5s'"
    refute source =~ "@disable_ddl_transaction"
  end

  test "expand-only: one new table, no existing table altered, nothing dropped" do
    up = up(@table)
    refute up =~ "alter table("
    refute up =~ ~r/\bdrop\b/i
    assert ~r/create table\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ["thread_search"]
    assert ~r/ALTER TABLE (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ["thread_search"]
    # No index here: it is built once the rows are there.
    refute up =~ "create index"
    refute up =~ "CREATE INDEX"
  end

  test "its triggers are taken on threads, then on thread_records, and cover every write that changes a word" do
    triggers = ~r/CREATE TRIGGER \w+ (.+?) ON (\w+)/ |> Regex.scan(up(@table)) |> Enum.map(&tl/1)

    assert triggers == [
             ["AFTER INSERT OR UPDATE OF title", "threads"],
             ["AFTER INSERT OR UPDATE OF summary, questions OR DELETE", "thread_records"]
           ]
  end

  test "it writes no row of an existing thread: that is the backfill's" do
    statements =
      up(@table) |> String.split("execute") |> Enum.reject(&(&1 =~ "CREATE FUNCTION" or &1 =~ "CREATE TRIGGER"))

    refute Enum.any?(statements, &(&1 =~ ~r/\bINSERT\b|\bUPDATE\b/))
  end

  test "the backfill and the index run outside a transaction and the migration lock" do
    for path <- [@backfill, @index] do
      source = File.read!(path)
      assert source =~ "@disable_ddl_transaction true", path
      assert source =~ "@disable_migration_lock true", path
    end
  end

  test "the backfill goes by id in batches, never overwrites a row, and ends by telling the planner" do
    up = File.read!(@backfill)
    assert up =~ "@batch 1000"
    assert up =~ ~S(WHERE t.id > $1 ORDER BY t.id LIMIT #{@batch})
    assert up =~ "ON CONFLICT (workspace_id, thread_id) DO NOTHING"
    assert up =~ ~S|repo().query!("ANALYZE thread_search")|
    refute up =~ ~r/\bUPDATE\b|\bDELETE\b/
  end

  test "the index is built concurrently, alone, and a failed build is dropped first" do
    up = up(@index)
    assert up =~ "CREATE INDEX CONCURRENTLY IF NOT EXISTS thread_search_words_index"
    assert up =~ "USING GIN (words) WITH (fastupdate = off)"
    assert up =~ "NOT i.indisvalid"
    assert up =~ "DROP INDEX CONCURRENTLY IF EXISTS thread_search_words_index"
    assert length(Regex.scan(~r/CREATE /, up)) == 1
  end
end
