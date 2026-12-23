defmodule Aveline.Repo.Migrations.MessageSearchIndex do
  @moduledoc """
  The GIN index on `message_search.words`, built once the rows are there
  (the previous migration), `CONCURRENTLY`: SHARE UPDATE EXCLUSIVE on
  `message_search`, so the triggers' writes (a message posted through
  the release still serving) go on while it builds. Nothing else is in
  this migration, and no DDL transaction or migration lock is around it.

  `fastupdate = off`, as `thread_search`'s index has it: each write goes
  straight into the index, so the planner never prices it by a pending
  list a bulk of writes left behind (the backfill is one). A message is
  written once; the cost is paid then.

  A build that failed half way leaves an INVALID index that `IF NOT
  EXISTS` would skip: it is dropped first, so running this again builds
  it.
  """
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  def up do
    %{rows: invalid} =
      repo().query!("""
      SELECT 1 FROM pg_index i JOIN pg_class c ON c.oid = i.indexrelid
      WHERE c.relname = 'message_search_words_index' AND NOT i.indisvalid
      """)

    if invalid != [], do: execute("DROP INDEX CONCURRENTLY IF EXISTS message_search_words_index")

    execute """
    CREATE INDEX CONCURRENTLY IF NOT EXISTS message_search_words_index
      ON message_search USING GIN (words) WITH (fastupdate = off)
    """
  end

  def down do
    execute "DROP INDEX CONCURRENTLY IF EXISTS message_search_words_index"
  end
end
