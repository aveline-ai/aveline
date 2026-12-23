defmodule Aveline.Repo.Migrations.ThreadSearchIndex do
  @moduledoc """
  The GIN index on `thread_search.words`, built once the rows are there
  (the previous migration), `CONCURRENTLY`: SHARE UPDATE EXCLUSIVE on
  `thread_search`, so the triggers' writes (a rename, a record saved by
  the release still serving) go on while it builds. Nothing else is in
  this migration, and no DDL transaction or migration lock is around it
  (a concurrent build cannot run in one).

  `fastupdate = off`: a row here is written only when a thread's words
  change, which is rare, so each write goes straight into the index.
  With the pending list a bulk of writes left the planner pricing the
  index far above a scan of the whole table (measured: it read every
  vector of 26,000 threads for a word in 21 of them), until a vacuum.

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
      WHERE c.relname = 'thread_search_words_index' AND NOT i.indisvalid
      """)

    if invalid != [], do: execute("DROP INDEX CONCURRENTLY IF EXISTS thread_search_words_index")

    execute """
    CREATE INDEX CONCURRENTLY IF NOT EXISTS thread_search_words_index
      ON thread_search USING GIN (words) WITH (fastupdate = off)
    """
  end

  # A local database only.
  def down do
    execute "DROP INDEX CONCURRENTLY IF EXISTS thread_search_words_index"
  end
end
