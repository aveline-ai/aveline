defmodule Aveline.MessageSearchMigrationTest do
  @moduledoc """
  The three migrations that store a message's searchable words, read
  from their source as the threads' are
  (`Aveline.ThreadSearchMigrationTest`): the first adds a table, its
  functions and three triggers, alters no table a request writes, takes
  `messages`, then `grids`, then `archive_cards`, writes no row and
  gives up on a lock it cannot take soon; the backfill and the index
  each run outside a transaction and outside the migration lock; the
  index is built concurrently and is alone in its migration. What they
  build is tested at the doors (`AvelineWeb.Workshop.MessageSearchTest`,
  "the stored words").
  """
  use ExUnit.Case, async: true

  @table "priv/repo/migrations/20261227000000_message_search.exs"
  @backfill "priv/repo/migrations/20261227000001_message_search_backfill.exs"
  @index "priv/repo/migrations/20261227000002_message_search_index.exs"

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
    assert ~r/create table\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ["message_search"]
    assert ~r/ALTER TABLE (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) |> Enum.uniq() == ["message_search"]
    # The index on the words is not here: it is built once the rows are there.
    refute up =~ ~r/USING GIN/i
  end

  test "its triggers are taken on messages, grids, then archive_cards, and cover every write that changes a word" do
    triggers = ~r/CREATE TRIGGER \w+ (.+?) ON (\w+)/ |> Regex.scan(up(@table)) |> Enum.map(&tl/1)

    assert triggers == [
             ["AFTER INSERT OR UPDATE OF body, approval_title, aside, thread_id", "messages"],
             ["AFTER INSERT OR UPDATE OF variants, pages", "grids"],
             ["AFTER INSERT OR UPDATE OF message_id, summary", "archive_cards"]
           ]
  end

  test "a message's row goes with the message" do
    assert up(@table) =~ ~r/REFERENCES messages \(workspace_id, id\)\s+ON DELETE CASCADE/
  end

  test "the loosened text is one character for one, so a mark sits where it was made" do
    up = up(@table)
    [_, from, to] = Regex.run(~r/translate\(t, '([^']+)' \|\| chr\(92\), '( +)'\)/, up)
    assert from == "./_:@<>&"
    assert String.length(to) == String.length(from) + 1
    # The search loosens its words by the same characters.
    for c <- String.graphemes(from) ++ ["\\"], do: assert(Aveline.Search.Rules.loose("a" <> c <> "b") == ~s("a b"), c)
  end

  test "it writes no row of an existing message: that is the backfill's" do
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
    assert up =~ ~S(WHERE m.id > $1 ORDER BY m.id LIMIT #{@batch})
    assert up =~ "ON CONFLICT (workspace_id, message_id) DO NOTHING"
    assert up =~ ~S|repo().query!("ANALYZE message_search")|
    refute up =~ ~r/\bUPDATE\b|\bDELETE\b/
  end

  test "the index is built concurrently, alone, and a failed build is dropped first" do
    up = up(@index)
    assert up =~ "CREATE INDEX CONCURRENTLY IF NOT EXISTS message_search_words_index"
    assert up =~ "USING GIN (words) WITH (fastupdate = off)"
    assert up =~ "NOT i.indisvalid"
    assert up =~ "DROP INDEX CONCURRENTLY IF EXISTS message_search_words_index"
    assert length(Regex.scan(~r/CREATE /, up)) == 1
  end
end
