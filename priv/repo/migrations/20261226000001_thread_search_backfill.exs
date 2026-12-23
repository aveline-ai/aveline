defmodule Aveline.Repo.Migrations.ThreadSearchBackfill do
  @moduledoc """
  Writes `thread_search`'s rows for the threads that were there before
  the table (the previous migration): a thousand threads a statement, by
  id, each statement its own short transaction (no DDL transaction and
  no migration lock around the run, which would make it one). A batch
  takes no lock on `threads` or `thread_records` but the ones a read
  takes (and a key-share lock on each thread's row, for the foreign key:
  a rename or a new message does not wait on it), so nothing waits on
  the backfill.

  The triggers are already there, so a thread made or renamed while this
  runs has its row from them: `ON CONFLICT DO NOTHING` leaves that row,
  which is the newer, alone. Run twice, or again after a failure half
  way, it writes only what is missing. It ends with `ANALYZE
  thread_search`, so the planner knows the table before the first search
  (autovacuum would get there, later).

  **In the deploy's migrations, though a backfill usually is not**
  (.claude/skills/postgres-migrations, "Backfill outside the schema
  migration"): the reasons there are one long transaction holding row
  locks and a deploy held up. This one holds neither (batches; 26,000
  threads with records at full size took under seven seconds on a laptop), and
  left to an operator's task the new release would find no thread made
  before it until someone ran it.
  """
  use Ecto.Migration

  @disable_ddl_transaction true
  @disable_migration_lock true

  @batch 1000

  def up do
    fill(0)
  end

  def down, do: :ok

  defp fill(after_id) do
    %{rows: [[last]]} =
      repo().query!(
        """
        WITH batch AS (
          SELECT t.workspace_id, t.id, t.title FROM threads t
          WHERE t.id > $1 ORDER BY t.id LIMIT #{@batch}
        ), put AS (
          INSERT INTO thread_search (workspace_id, thread_id, words, questions)
          SELECT b.workspace_id, b.id, thread_search_words(b.title, r.summary, r.questions),
            thread_search_questions(r.questions)
          FROM batch b
          LEFT JOIN thread_records r ON r.workspace_id = b.workspace_id AND r.thread_id = b.id
          ON CONFLICT (workspace_id, thread_id) DO NOTHING
        )
        SELECT max(id) FROM batch
        """,
        [after_id]
      )

    if last, do: fill(last), else: repo().query!("ANALYZE thread_search")
  end
end
