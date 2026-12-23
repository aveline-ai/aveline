defmodule Aveline.Repo.Migrations.ThreadArchive do
  @moduledoc """
  **The archive card and a thread's record** (docs/api.md, "The archive
  card").

    * `archive_cards`: one row a card. It rides on a text message
      (`message_id`: where it is drawn; a person's "Archive?" at first,
      then the agent's answer), names the message that asked
      (`request_message_id`) and the person's message that answered
      (`answer_message_id`). Its `state` is its own closed set, in its own
      table: nothing here is a `messages.approval_state`, so no card of
      this kind can read as approved to anything that checks a deploy.
      One live card a thread (`archive_cards_one_live`).
    * `thread_records`: one row a thread: its summary and the questions it
      answers, who wrote them (a person or an agent) and when, who
      archived the thread with the card and when.

  **What a delete does.** A thread deleted: its cards and its record go
  with it (`ON DELETE CASCADE`), as its messages do. The card's own
  message deleted alone: the card goes. The asking or the answering
  message, an agent, an account: the card or the record names none (`SET
  NULL`), and still reads. `ON DELETE SET NULL (column)` needs Postgres
  15 or newer (docs/deploy.md).

  **The bounds are the rules', and the database's are looser, in bytes**
  (as the grid reviews': `Aveline.Chat.Archive.Rules` counts characters as
  a person does). A summary is 600 characters at most there, so 4,000
  bytes here is above anything accepted; eight questions or five open
  things of 160 characters each are under 16,000 bytes of JSON.

  The order of the locks: only new tables. Their foreign keys take a
  short SHARE ROW EXCLUSIVE lock on the tables they name, in one order:
  `workspaces`, `users`, `agents`, `threads`, `messages` (a thread's row
  is written before its messages'), then the new tables. No existing
  table is altered.

  Expand-only: the release still serving during a deploy never reads or
  writes the new tables. A short lock_timeout: a deploy that cannot take
  a lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:archive_cards, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :thread_id, :bigint, null: false
      # The text message it is drawn on.
      add :message_id, :bigint, null: false
      # The person's message that asked (null: the agent offered it, or
      # that message is gone) and the person's message that answered.
      add :request_message_id, :bigint
      add :answer_message_id, :bigint
      add :state, :text, null: false
      # Who pressed "Archive?" (null: nobody, the agent offered).
      add :asked_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :summary, :text
      add :questions, :jsonb
      add :open_items, :jsonb
      # The agent that filled it, and when.
      add :filled_agent_id, :bigint
      add :filled_at, :utc_datetime_usec
      # The person whose tap closed it, their role at the tap, and when.
      add :answered_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :answered_role, :text
      add :closed_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:archive_cards, [:workspace_id, :id])
    create unique_index(:archive_cards, [:workspace_id, :message_id])
    create index(:archive_cards, [:workspace_id, :request_message_id])
    create index(:archive_cards, [:workspace_id, :answer_message_id])
    create index(:archive_cards, [:workspace_id, :filled_agent_id])

    create unique_index(:archive_cards, [:workspace_id, :thread_id],
             where: "state IN ('checking', 'ready', 'not_ready')",
             name: :archive_cards_one_live
           )

    execute """
    ALTER TABLE archive_cards ADD CONSTRAINT archive_cards_filled_agent_id_fkey
      FOREIGN KEY (workspace_id, filled_agent_id) REFERENCES agents (workspace_id, id)
      ON DELETE SET NULL (filled_agent_id)
    """

    execute """
    ALTER TABLE archive_cards ADD CONSTRAINT archive_cards_thread_id_fkey
      FOREIGN KEY (workspace_id, thread_id) REFERENCES threads (workspace_id, id)
      ON DELETE CASCADE
    """

    execute """
    ALTER TABLE archive_cards ADD CONSTRAINT archive_cards_message_id_fkey
      FOREIGN KEY (workspace_id, message_id) REFERENCES messages (workspace_id, id)
      ON DELETE CASCADE
    """

    execute """
    ALTER TABLE archive_cards ADD CONSTRAINT archive_cards_request_message_id_fkey
      FOREIGN KEY (workspace_id, request_message_id) REFERENCES messages (workspace_id, id)
      ON DELETE SET NULL (request_message_id)
    """

    execute """
    ALTER TABLE archive_cards ADD CONSTRAINT archive_cards_answer_message_id_fkey
      FOREIGN KEY (workspace_id, answer_message_id) REFERENCES messages (workspace_id, id)
      ON DELETE SET NULL (answer_message_id)
    """

    create constraint(:archive_cards, :archive_cards_state,
             check: "state IN ('checking', 'ready', 'not_ready', 'archived', 'kept', 'cancelled', 'withdrawn')"
           )

    # Bytes, above anything the rules accept (the moduledoc's arithmetic).
    create constraint(:archive_cards, :archive_cards_words,
             check:
               "(summary IS NULL OR octet_length(summary) BETWEEN 1 AND 4000) " <>
                 "AND (questions IS NULL OR (jsonb_typeof(questions) = 'array' AND octet_length(questions::text) <= 16000)) " <>
                 "AND (open_items IS NULL OR (jsonb_typeof(open_items) = 'array' AND octet_length(open_items::text) <= 16000)) " <>
                 "AND (answered_role IS NULL OR answered_role IN ('owner', 'member'))"
           )

    create table(:thread_records, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all),
        null: false,
        primary_key: true

      add :thread_id, :bigint, null: false, primary_key: true
      add :summary, :text
      add :questions, :jsonb, null: false, default: fragment("'[]'::jsonb")
      # Who wrote the summary and the questions as they are: a person
      # (their role then) or an agent; null while there are none.
      add :written_kind, :text
      add :written_user, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :written_role, :text
      add :written_agent, :bigint
      add :written_at, :utc_datetime_usec
      # Whose tap on the card archived the thread, their role then, and
      # when (null again once the thread is unarchived).
      add :archived_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :archived_role, :text
      add :archived_at, :utc_datetime_usec
      add :updated_at, :utc_datetime_usec, null: false
    end

    create index(:thread_records, [:workspace_id, :written_agent])

    execute """
    ALTER TABLE thread_records ADD CONSTRAINT thread_records_written_agent_fkey
      FOREIGN KEY (workspace_id, written_agent) REFERENCES agents (workspace_id, id)
      ON DELETE SET NULL (written_agent)
    """

    execute """
    ALTER TABLE thread_records ADD CONSTRAINT thread_records_thread_id_fkey
      FOREIGN KEY (workspace_id, thread_id) REFERENCES threads (workspace_id, id)
      ON DELETE CASCADE
    """

    create constraint(:thread_records, :thread_records_shape,
             check:
               "(summary IS NULL OR octet_length(summary) BETWEEN 1 AND 4000) " <>
                 "AND jsonb_typeof(questions) = 'array' AND octet_length(questions::text) <= 16000 " <>
                 "AND (written_kind IS NULL OR written_kind IN ('user', 'agent')) " <>
                 "AND (written_role IS NULL OR written_role IN ('owner', 'member')) " <>
                 "AND (archived_role IS NULL OR archived_role IN ('owner', 'member'))"
           )
  end

  def down do
    drop table(:thread_records)
    drop table(:archive_cards)
  end
end
