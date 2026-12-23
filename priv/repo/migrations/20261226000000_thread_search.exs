defmodule Aveline.Repo.Migrations.ThreadSearch do
  @moduledoc """
  **A thread's searchable words, stored** (docs/api.md, "Finding
  threads"): `thread_search`, one row a thread. `words` is the vector of
  its title and its record's summary and questions (a question weighs
  A, the title B, the summary C: the search's own order); `questions`,
  one vector a question, in the record's order, for the search that
  answers with single questions. The search read and parsed every
  thread of a workspace as it ran; it now reads this. The index on
  `words` is the third migration's, built once the rows are there.

  **Why a table of its own, and not a column on `threads`** (the docs
  keep theirs as a generated column of `docs`, made with that table in
  the first migration). A generated stored column added to a table that
  holds rows rewrites it under ACCESS EXCLUSIVE; and a thread's row is
  rewritten by every message (`last_message_at`), which with a GIN index
  on the same table would index the unchanged vector again each time. A
  row here is written only when the words change.

  **Kept right by triggers, not by the application**, so every write is
  covered, whoever makes it, the release still serving during a deploy
  included (it knows nothing of this table):

    * `threads`, after an insert or an update of `title`;
    * `thread_records`, after an insert, an update of `summary` or
      `questions`, or a delete.

  Each calls `thread_search_put(workspace, thread)`, which reads the
  thread's title and its record as they are and writes the row (an
  upsert). It takes the thread's row lock first (`FOR NO KEY UPDATE`,
  the lock a rename already holds; a new message's key-share lock does
  not wait on it), so a rename and a record's edit at the same moment
  are written one after the other, the second reading what the first
  wrote: without it the later of the two could write the row from a
  title or a record it read before the other committed. Archiving and
  unarchiving change none of the words. A thread
  deleted takes its row with it (`ON DELETE CASCADE`); the record's
  delete trigger then finds no thread and writes nothing.

  **What this migration runs, in order, and the locks:**

    1. `CREATE TABLE thread_search` and its foreign keys to `workspaces`
       and `threads` (SHARE ROW EXCLUSIVE on each, brief: no row is
       read).
    2. Two functions (no table lock).
    3. `CREATE TRIGGER` on `threads`, then on `thread_records` (SHARE ROW
       EXCLUSIVE on each: writes wait, reads do not; metadata only).

  `threads` is locked before `thread_records` at the one strength both
  need; nothing is upgraded. No existing table gains or loses a column.
  The rows of the threads that exist are written by the next migration,
  outside this transaction.

  Expand-only: the previous release never reads the table, and its
  writes fire the triggers. A short lock_timeout: a deploy that cannot
  take a lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:thread_search, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all),
        null: false,
        primary_key: true

      add :thread_id, :bigint, null: false, primary_key: true
      add :words, :tsvector, null: false
      add :questions, {:array, :tsvector}, null: false, default: []
    end

    execute """
    ALTER TABLE thread_search ADD CONSTRAINT thread_search_thread_id_fkey
      FOREIGN KEY (workspace_id, thread_id) REFERENCES threads (workspace_id, id)
      ON DELETE CASCADE
    """

    # The words of one thread. IMMUTABLE: the configuration is named, so
    # the answer depends on the arguments alone.
    execute """
    CREATE FUNCTION thread_search_words(title text, summary text, questions jsonb) RETURNS tsvector
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT
        setweight(to_tsvector('english'::regconfig, coalesce((
          SELECT string_agg(x.q, ' ' ORDER BY x.n)
          FROM jsonb_array_elements_text(coalesce(questions, '[]'::jsonb)) WITH ORDINALITY AS x(q, n)), '')), 'A') ||
        setweight(to_tsvector('english'::regconfig, coalesce(title, '')), 'B') ||
        setweight(to_tsvector('english'::regconfig, coalesce(summary, '')), 'C')
    $$
    """

    execute """
    CREATE FUNCTION thread_search_questions(questions jsonb) RETURNS tsvector[]
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT coalesce(array_agg(to_tsvector('english'::regconfig, x.q) ORDER BY x.n), '{}')
      FROM jsonb_array_elements_text(coalesce(questions, '[]'::jsonb)) WITH ORDINALITY AS x(q, n)
    $$
    """

    execute """
    CREATE FUNCTION thread_search_put() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE
      w uuid;
      t bigint;
    BEGIN
      IF TG_TABLE_NAME = 'threads' THEN
        w := NEW.workspace_id; t := NEW.id;
      ELSIF TG_OP = 'DELETE' THEN
        w := OLD.workspace_id; t := OLD.thread_id;
      ELSE
        w := NEW.workspace_id; t := NEW.thread_id;
      END IF;

      INSERT INTO thread_search (workspace_id, thread_id, words, questions)
      SELECT th.workspace_id, th.id, thread_search_words(th.title, r.summary, r.questions),
        thread_search_questions(r.questions)
      FROM threads th
      LEFT JOIN thread_records r ON r.workspace_id = th.workspace_id AND r.thread_id = th.id
      WHERE th.workspace_id = w AND th.id = t
      FOR NO KEY UPDATE OF th
      ON CONFLICT (workspace_id, thread_id) DO UPDATE SET words = EXCLUDED.words, questions = EXCLUDED.questions;

      RETURN NULL;
    END
    $$
    """

    execute """
    CREATE TRIGGER thread_search_title AFTER INSERT OR UPDATE OF title ON threads
      FOR EACH ROW EXECUTE FUNCTION thread_search_put()
    """

    execute """
    CREATE TRIGGER thread_search_record AFTER INSERT OR UPDATE OF summary, questions OR DELETE ON thread_records
      FOR EACH ROW EXECUTE FUNCTION thread_search_put()
    """
  end

  # A local database only (docs/deploy.md, "Rollback").
  def down do
    execute "DROP TRIGGER thread_search_record ON thread_records"
    execute "DROP TRIGGER thread_search_title ON threads"
    execute "DROP FUNCTION thread_search_put()"
    execute "DROP FUNCTION thread_search_questions(jsonb)"
    execute "DROP FUNCTION thread_search_words(text, text, jsonb)"
    drop table(:thread_search)
  end
end
