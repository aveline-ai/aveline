defmodule Aveline.Repo.Migrations.MessageSearchBackfill do
  @moduledoc """
  Writes `message_search`'s rows for the messages that were there before
  the table (the previous migration), as `ThreadSearchBackfill` wrote
  the threads': a thousand messages a statement, by id, each statement
  its own short transaction (no DDL transaction and no migration lock
  around the run). A batch takes no lock on `messages`, `grids` or
  `archive_cards` but the ones a read takes (and a key-share lock on
  each message's row, for the foreign key: nothing the application does
  to a message waits on it).

  The triggers are already there, so a message posted while this runs
  has its row from them: `ON CONFLICT DO NOTHING` leaves that row alone.
  The message of an archive card with a summary is left out, as the
  trigger leaves it out.
  Run twice, or again after a failure half way, it writes only what is
  missing. It ends with `ANALYZE message_search`.

  In the deploy's migrations for the reason `ThreadSearchBackfill` gives:
  it holds no long transaction and no lock a request waits on, and left
  to an operator's task the new release would find no message written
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
          SELECT m.workspace_id, m.id, m.thread_id, m.aside, m.approval_title, m.body FROM messages m
          WHERE m.id > $1 ORDER BY m.id LIMIT #{@batch}
        ), put AS (
          INSERT INTO message_search (workspace_id, message_id, thread_id, aside, words)
          SELECT b.workspace_id, b.id, b.thread_id, b.aside,
            message_search_words(message_search_text(b.approval_title, b.body, g.variants || g.pages))
          FROM batch b
          LEFT JOIN grids g ON g.workspace_id = b.workspace_id AND g.message_id = b.id
          WHERE NOT EXISTS (SELECT 1 FROM archive_cards ac
            WHERE ac.workspace_id = b.workspace_id AND ac.message_id = b.id AND ac.summary IS NOT NULL)
          ON CONFLICT (workspace_id, message_id) DO NOTHING
        )
        SELECT max(id) FROM batch
        """,
        [after_id]
      )

    if last, do: fill(last), else: repo().query!("ANALYZE message_search")
  end
end
