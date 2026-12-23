defmodule Aveline.Repo.Migrations.MessageSearch do
  @moduledoc """
  **A message's searchable words, stored** (docs/api.md, "Searching
  everything"): `message_search`, one row a message, as `thread_search`
  is one row a thread (migration `ThreadSearch`, whose reasons for a
  table of its own and for triggers hold here too). `words` is the
  vector of the message's text; `thread_id` and `aside` are the
  message's own, kept beside the words so a search filters without
  reading `messages`. The index on `words` is the third migration's,
  built once the rows are there.

  **What a message's text is** (`message_search_text/3`): a card's title,
  then the body, then a grid's variant and page names. The body is all
  there is for the rest, and it already holds their words: a form's
  questions, a person's answers, a review's comment and notes are each
  posted as a text message whose body says them. A file has no name
  here (`files` stores none). The message an archive card stands on is
  left out: what it says is the thread's record, which `thread_search`
  holds, and a thread would match twice.

  **Words a code-reading person searches by.** The parser keeps
  `search_rules.ex`, `bin/check`, `Aveline.Chat.Store` and an address
  each as one token, so `search.ex` would not find
  `lib/aveline/docs/search.ex`. `message_search_loose/1` writes a space
  for each of `. / _ : @ < > &` and the backslash (one character for
  one, so a mark made in the loosened text sits at the same place in
  the text itself) and the vector is of that; the search loosens its
  words the same way (`Aveline.Search.Rules.loose/1`).

  **Kept right by triggers**, so every write is covered, whoever makes
  it, the release still serving during a deploy included:

    * `messages`, after an insert or an update of `body`,
      `approval_title`, `aside` or `thread_id` (the application edits no
      message today; one that did would be covered);
    * `grids`, after an insert or an update of `variants` or `pages`;
    * `archive_cards`, after an insert or an update of `message_id`: the
      card's message leaves the table.

  Each calls `message_search_put()`, which reads the message as it is
  and writes its row (an upsert), or deletes it for an archive card's. A
  message is deleted only with its thread or its workspace, and takes
  its row with it (`ON DELETE CASCADE`). No row lock is taken: a
  message's row and its grid are written in the transaction that makes
  the message, and nothing rewrites either after.

  **What this migration runs, in order, and the locks:**

    1. `CREATE TABLE message_search`, its foreign keys to `workspaces`
       and `messages` (SHARE ROW EXCLUSIVE on each, brief: no row is
       read) and its index by thread (the table is empty).
    2. Four functions (no table lock).
    3. `CREATE TRIGGER` on `messages`, `grids`, then `archive_cards`
       (SHARE ROW EXCLUSIVE on each: writes wait, reads do not; metadata
       only).

  No existing table gains or loses a column. The rows of the messages
  that exist are written by the next migration, outside this
  transaction. Expand-only: the previous release never reads the table,
  and its writes fire the triggers. A short lock_timeout: a deploy that
  cannot take a lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:message_search, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all),
        null: false,
        primary_key: true

      add :message_id, :bigint, null: false, primary_key: true
      add :thread_id, :bigint, null: false
      add :aside, :boolean, null: false
      add :words, :tsvector, null: false
    end

    execute """
    ALTER TABLE message_search ADD CONSTRAINT message_search_message_id_fkey
      FOREIGN KEY (workspace_id, message_id) REFERENCES messages (workspace_id, id)
      ON DELETE CASCADE
    """

    create index(:message_search, [:workspace_id, :thread_id])

    # A message's text: the card's title, the body, a grid's names; never
    # one of the three characters a mark travels as.
    execute """
    CREATE FUNCTION message_search_text(title text, body text, names text[]) RETURNS text
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT translate(
        concat_ws(E'\\n', nullif(title, ''), nullif(body, ''), nullif(array_to_string(names, ' '), '')),
        chr(57344) || chr(57345) || chr(57346), '')
    $$
    """

    # One character for one: a place in the answer is the same place in `t`.
    execute """
    CREATE FUNCTION message_search_loose(t text) RETURNS text
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT translate(t, './_:@<>&' || chr(92), '         ')
    $$
    """

    # IMMUTABLE: the configuration is named, so the answer depends on the
    # argument alone.
    execute """
    CREATE FUNCTION message_search_words(t text) RETURNS tsvector
    LANGUAGE sql IMMUTABLE PARALLEL SAFE AS $$
      SELECT to_tsvector('english'::regconfig, message_search_loose(t))
    $$
    """

    execute """
    CREATE FUNCTION message_search_put() RETURNS trigger LANGUAGE plpgsql AS $$
    DECLARE
      w uuid;
      mid bigint;
    BEGIN
      IF TG_TABLE_NAME = 'messages' THEN
        w := NEW.workspace_id; mid := NEW.id;
      ELSE
        w := NEW.workspace_id; mid := NEW.message_id;
      END IF;

      IF EXISTS (SELECT 1 FROM archive_cards ac WHERE ac.workspace_id = w AND ac.message_id = mid) THEN
        DELETE FROM message_search s WHERE s.workspace_id = w AND s.message_id = mid;
        RETURN NULL;
      END IF;

      INSERT INTO message_search (workspace_id, message_id, thread_id, aside, words)
      SELECT m.workspace_id, m.id, m.thread_id, m.aside,
        message_search_words(message_search_text(m.approval_title, m.body, g.variants || g.pages))
      FROM messages m
      LEFT JOIN grids g ON g.workspace_id = m.workspace_id AND g.message_id = m.id
      WHERE m.workspace_id = w AND m.id = mid
      ON CONFLICT (workspace_id, message_id) DO UPDATE
        SET thread_id = EXCLUDED.thread_id, aside = EXCLUDED.aside, words = EXCLUDED.words;

      RETURN NULL;
    END
    $$
    """

    execute """
    CREATE TRIGGER message_search_message AFTER INSERT OR UPDATE OF body, approval_title, aside, thread_id ON messages
      FOR EACH ROW EXECUTE FUNCTION message_search_put()
    """

    execute """
    CREATE TRIGGER message_search_grid AFTER INSERT OR UPDATE OF variants, pages ON grids
      FOR EACH ROW EXECUTE FUNCTION message_search_put()
    """

    execute """
    CREATE TRIGGER message_search_archive_card AFTER INSERT OR UPDATE OF message_id ON archive_cards
      FOR EACH ROW EXECUTE FUNCTION message_search_put()
    """
  end

  # A local database only (docs/deploy.md, "Rollback").
  def down do
    execute "DROP TRIGGER message_search_archive_card ON archive_cards"
    execute "DROP TRIGGER message_search_grid ON grids"
    execute "DROP TRIGGER message_search_message ON messages"
    execute "DROP FUNCTION message_search_put()"
    execute "DROP FUNCTION message_search_words(text)"
    execute "DROP FUNCTION message_search_loose(text)"
    execute "DROP FUNCTION message_search_text(text, text, text[])"
    drop table(:message_search)
  end
end
