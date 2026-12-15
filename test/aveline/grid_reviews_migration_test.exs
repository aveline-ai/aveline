defmodule Aveline.GridReviewsMigrationTest do
  @moduledoc """
  The grid reviews' migration, read from its source (a deadlock with a
  live request cannot be staged in a test's one transaction): it only
  adds tables (expand-only: the release still serving never reads them),
  it alters no table a request writes, it names the tables its foreign
  keys lock in one order (`workspaces`, `users`, `messages`, `files`,
  then its own), and it gives up on a lock it cannot take soon.
  Then the tables as built: scoped, their references composite, and what
  each delete does.
  """
  use Aveline.DataCase, async: true

  @path "priv/repo/migrations/20261219000000_grid_reviews.exs"

  defp source, do: File.read!(@path)

  defp up do
    [_, up] = String.split(source(), "def up do", parts: 2)
    up |> String.split("def down do", parts: 2) |> hd()
  end

  defp at(source, text) do
    case :binary.match(source, text) do
      {at, _} -> at
      :nomatch -> flunk("#{inspect(text)} is not in the migration")
    end
  end

  test "it gives up on a lock it cannot take soon" do
    assert source() =~ "SET LOCAL lock_timeout TO '5s'"
  end

  test "expand-only: it adds tables and alters none that a request writes" do
    up = up()
    refute up =~ "alter table("
    refute up =~ ~r/\bdrop\b/i
    refute up =~ "remove "

    altered = ~r/ALTER TABLE (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) |> Enum.uniq()
    assert altered == ["grid_reviews", "grid_review_items"]

    assert ~r/create table\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ~w(grid_reviews grid_review_items)
  end

  test "the locks its foreign keys take are in one order: workspaces, users, messages, files, then its own tables" do
    up = up()
    reviews = at(up, "create table(:grid_reviews,")
    items = at(up, "create table(:grid_review_items,")

    first = binary_part(up, reviews, items - reviews)
    assert at(first, "references(:workspaces") < at(first, "references(:users")
    assert at(first, "references(:users") < at(first, "REFERENCES messages")
    refute first =~ "REFERENCES files"

    second = binary_part(up, items, byte_size(up) - items)
    refute second =~ "REFERENCES messages"
    refute second =~ "references(:users"
    assert at(second, "references(:workspaces") < at(second, "REFERENCES files")
    # Its own table last, and only once it exists.
    assert at(second, "REFERENCES files") < at(second, "REFERENCES grid_reviews")

    named = ~r/REFERENCES (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1)
    assert named == ~w(messages messages files grid_reviews)
  end

  test "the tables are there, each scoped, every reference composite" do
    for table <- ~w(grid_reviews grid_review_items) do
      assert Repo.query!(
               "SELECT is_nullable FROM information_schema.columns WHERE table_name = $1 AND column_name = 'workspace_id'",
               [table]
             ).rows == [["NO"]]
    end

    keys =
      Repo.query!(
        "SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint " <>
          "WHERE contype = 'f' AND conrelid IN ('grid_reviews'::regclass, 'grid_review_items'::regclass) ORDER BY conname",
        []
      ).rows
      |> Map.new(fn [name, definition] -> {name, definition} end)

    assert keys["grid_reviews_message_id_fkey"] ==
             "FOREIGN KEY (workspace_id, message_id) REFERENCES messages(workspace_id, id) ON DELETE CASCADE"

    assert keys["grid_reviews_grid_message_id_fkey"] ==
             "FOREIGN KEY (workspace_id, grid_message_id) REFERENCES messages(workspace_id, id) ON DELETE SET NULL (grid_message_id)"

    assert keys["grid_review_items_file_id_fkey"] ==
             "FOREIGN KEY (workspace_id, file_id) REFERENCES files(workspace_id, id) ON DELETE SET NULL (file_id)"

    assert keys["grid_review_items_review_id_fkey"] ==
             "FOREIGN KEY (workspace_id, review_id) REFERENCES grid_reviews(workspace_id, id) ON DELETE CASCADE"

    assert keys["grid_reviews_workspace_id_fkey"] =~ "REFERENCES workspaces(id) ON DELETE CASCADE"
    assert keys["grid_review_items_workspace_id_fkey"] =~ "REFERENCES workspaces(id) ON DELETE CASCADE"
    assert keys["grid_reviews_user_id_fkey"] == "FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE SET NULL"
    assert map_size(keys) == 7
  end

  test "one review a sender and draft: the unique key the door's repeat stands on" do
    assert [[definition]] =
             Repo.query!(
               "SELECT indexdef FROM pg_indexes WHERE tablename = 'grid_reviews' AND indexname = 'grid_reviews_workspace_id_user_id_draft_id_index'",
               []
             ).rows

    assert definition =~ "UNIQUE INDEX"
    assert definition =~ "(workspace_id, user_id, draft_id)"
  end

  test "no check counts characters: the rules count what a person counts, the database only bytes, and loosely" do
    refute up() =~ "char_length"
    assert source() =~ "32,000 bytes"

    # The bound is the most a message's text may be: what the rules hold a review's words to.
    assert Aveline.Chat.Rules.max_text_bytes() == 32_000
    assert length(Regex.scan(~r/octet_length\((variant_name|page_name|note|comment)\) BETWEEN 1 AND 32000/, up())) == 4
  end

  test "an item is a cell marked, within a grid's bounds: the database refuses anything else" do
    checks =
      Repo.query!(
        "SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint " <>
          "WHERE contype = 'c' AND conrelid IN ('grid_reviews'::regclass, 'grid_review_items'::regclass) ORDER BY conname",
        []
      ).rows
      |> Map.new(fn [name, definition] -> {name, definition} end)

    assert Map.keys(checks) == ~w(grid_review_items_shape grid_reviews_comment)
    assert checks["grid_review_items_shape"] =~ "picked OR (note IS NOT NULL)"
    assert checks["grid_review_items_shape"] =~ "octet_length(note)"
    assert checks["grid_reviews_comment"] =~ "octet_length(comment)"
    refute checks["grid_review_items_shape"] =~ "char_length"
    refute checks["grid_reviews_comment"] =~ "char_length"
  end
end
