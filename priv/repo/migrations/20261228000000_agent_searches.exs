defmodule Aveline.Repo.Migrations.AgentSearches do
  @moduledoc """
  **An agent's search, recorded against the thread it worked in**
  (docs/api.md, "An agent's searches in a thread"): `agent_searches`, one
  row a search an agent ran with `thread_id`. People see it in the
  thread as a quiet line ("The deployer searched docs for "zoom" · 1
  found"), after message `after_message` (0: before the first), the way
  a doc's change is (`doc_events`).

  **Why a table of its own, and not a message.** A message counts as
  unread, rings the bell, moves the thread in the list, is its preview,
  is read by agents and by a summary. A search is none of those: nothing
  that reads `messages` reads this table.

  **Bounds.** `q` is the search as its door read it (200 characters at
  most, the door's own bound); `place` is which door; the application
  keeps at most 100 rows a thread, the oldest dropped as a new one is
  written.

  **What this migration runs, and the locks:** `CREATE TABLE`, an index
  and two foreign keys, to `threads` and `agents` (SHARE ROW EXCLUSIVE
  on each, brief: the new table holds no row to check). `threads` is
  locked before `agents`. No existing table gains or loses a column.

  Expand-only: the previous release never reads or writes the table. A
  short lock_timeout: a deploy that cannot take a lock fails rather than
  queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:agent_searches, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :thread_id, :bigint, null: false
      add :actor_kind, :text, null: false
      add :actor_agent, :bigint, null: false
      add :q, :text, null: false
      add :place, :text, null: false
      add :found, :integer, null: false
      add :after_message, :bigint, null: false, default: 0
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:agent_searches, [:workspace_id, :id])
    create index(:agent_searches, [:workspace_id, :thread_id, :after_message, :id], name: :agent_searches_by_thread)

    execute """
    ALTER TABLE agent_searches ADD CONSTRAINT agent_searches_thread_id_fkey
      FOREIGN KEY (workspace_id, thread_id) REFERENCES threads (workspace_id, id)
      ON DELETE CASCADE
    """

    # As `doc_events` names its agent: an agent's row is never deleted
    # (a key is revoked, the row stays).
    execute """
    ALTER TABLE agent_searches ADD CONSTRAINT agent_searches_actor_agent_fkey
      FOREIGN KEY (workspace_id, actor_agent) REFERENCES agents (workspace_id, id)
      ON DELETE NO ACTION
    """

    create constraint(:agent_searches, :agent_searches_shape,
             check:
               "place IN ('threads', 'docs', 'questions') AND found >= 0 " <>
                 "AND char_length(q) BETWEEN 1 AND 200 AND actor_kind IN ('deployer', 'builder')"
           )
  end

  # A local database only (docs/deploy.md, "Rollback").
  def down do
    drop table(:agent_searches)
  end
end
