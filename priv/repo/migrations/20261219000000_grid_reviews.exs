defmodule Aveline.Repo.Migrations.GridReviews do
  @moduledoc """
  **A person's review of a mock grid** (docs/api.md, "A review of a
  grid"): which cells they picked and what they noted on each, and one
  comment on the whole. The review is carried by a person's text message
  in the grid's thread (its words a plain copy); these rows are its
  structure.

    * `grid_reviews`: one row a review: the message that carries it
      (`message_id`), the grid's message it is about (`grid_message_id`),
      the comment, who sent it (`user_id`) and the draft it was sent from
      (`draft_id`, the sender's client's own id for it: one review a
      sender and draft, so a retry or a second tab posts nothing twice);
    * `grid_review_items`: one row a cell marked, in the order sent: the
      cell's variant and page (their indexes in the grid, and their names
      **as they were**, kept as text), the cell's image (`file_id`),
      whether it was picked, and the note.

  **What a delete does.** The review's own message deleted (its thread,
  its workspace): the review goes with it, and its items with the review
  (`ON DELETE CASCADE`). The grid's message deleted: the review stays and
  names no grid (`SET NULL (grid_message_id)`); that message's files go
  with it, and each item then names no file (`SET NULL (file_id)`). A
  file deleted alone: the same. Either way an item keeps its names, its
  pick and its note, so the review still reads; nothing raises and no row
  points at something gone. `ON DELETE SET NULL (column)` needs Postgres
  15 or newer (docs/deploy.md).

  **The bounds are the rules', and the database's are looser, in bytes.**
  `Aveline.Chat.Reviews.Rules` counts what a person counts (grapheme
  clusters: a flag, an accented letter, an emoji with a skin tone are one
  each, of several code points and many bytes), so no check here counts
  characters: a `char_length` bound would refuse what the rules accept.
  Each text column is instead held to **32,000 bytes** (`octet_length`),
  the most a message's text may be (`Aveline.Chat.Rules.max_text_bytes/0`).
  The arithmetic: a review is accepted only if its words fit a message
  (8,000 characters and 32,000 bytes), and those words hold every item's
  variant name, page name and note, and the comment, each whole (quoting
  only adds bytes). So each of them is at most 32,000 bytes in any review
  the rules accept, whatever it is made of, and the rules can never
  accept what these checks refuse. They are a backstop against a write
  that went round the rules, nothing more.

  Every reference to a workspace table is composite (`workspace_id` with
  the id): an item cannot name a file of another workspace, nor a review
  a message of another.

  The order of the locks: only new tables, each locked by nobody else.
  Their foreign keys take a short SHARE ROW EXCLUSIVE lock on the tables
  they name, in one order: `workspaces`, then `users` (as the skills'
  migration: `workspaces`, `users`), then `messages`, then `files` (a message with images inserts its row, then
  its files), then the new tables. No existing table is altered, so this
  migration and a live post cannot wait on each other.

  Expand-only: the release still serving during a deploy never reads or
  writes the new tables, and a message or a file it deletes is handled
  by the database as above. A short lock_timeout: a deploy that cannot
  take a lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:grid_reviews, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      # The person's message that carries the review.
      add :message_id, :bigint, null: false
      # The grid's message it is about (null: that message is gone).
      add :grid_message_id, :bigint
      add :comment, :text
      # Who sent it (null: the account is gone) and their client's id for
      # the draft it was sent from (null: none given).
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :draft_id, :text
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:grid_reviews, [:workspace_id, :id])
    create unique_index(:grid_reviews, [:workspace_id, :message_id])
    # One review a sender and draft (rows without a draft id never collide).
    create unique_index(:grid_reviews, [:workspace_id, :user_id, :draft_id])
    create index(:grid_reviews, [:workspace_id, :grid_message_id])

    execute """
    ALTER TABLE grid_reviews ADD CONSTRAINT grid_reviews_message_id_fkey
      FOREIGN KEY (workspace_id, message_id) REFERENCES messages (workspace_id, id)
      ON DELETE CASCADE
    """

    execute """
    ALTER TABLE grid_reviews ADD CONSTRAINT grid_reviews_grid_message_id_fkey
      FOREIGN KEY (workspace_id, grid_message_id) REFERENCES messages (workspace_id, id)
      ON DELETE SET NULL (grid_message_id)
    """

    create constraint(:grid_reviews, :grid_reviews_comment,
             check:
               "(comment IS NULL OR octet_length(comment) BETWEEN 1 AND 32000) " <>
                 "AND (draft_id IS NULL OR octet_length(draft_id) BETWEEN 8 AND 64)"
           )

    create table(:grid_review_items, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :review_id, :bigint, null: false
      # Its place among the review's items, from 0, in the order sent.
      add :position, :integer, null: false
      add :variant, :integer, null: false
      add :page, :integer, null: false
      add :variant_name, :text, null: false
      add :page_name, :text, null: false
      # The cell's image (null: the file is gone).
      add :file_id, :bigint
      add :picked, :boolean, null: false
      add :note, :text
    end

    create unique_index(:grid_review_items, [:workspace_id, :id])
    create unique_index(:grid_review_items, [:workspace_id, :review_id, :position])
    # A cell once a review.
    create unique_index(:grid_review_items, [:workspace_id, :review_id, :variant, :page])
    # A file's delete finds its items.
    create index(:grid_review_items, [:workspace_id, :file_id])

    execute """
    ALTER TABLE grid_review_items ADD CONSTRAINT grid_review_items_file_id_fkey
      FOREIGN KEY (workspace_id, file_id) REFERENCES files (workspace_id, id)
      ON DELETE SET NULL (file_id)
    """

    execute """
    ALTER TABLE grid_review_items ADD CONSTRAINT grid_review_items_review_id_fkey
      FOREIGN KEY (workspace_id, review_id) REFERENCES grid_reviews (workspace_id, id)
      ON DELETE CASCADE
    """

    # A cell is marked: picked, or noted, or both; a grid is 6 by 12 at
    # most. The text bounds are bytes, above anything the rules accept
    # (the moduledoc's arithmetic).
    create constraint(:grid_review_items, :grid_review_items_shape,
             check:
               "position BETWEEN 0 AND 23 AND variant BETWEEN 0 AND 5 AND page BETWEEN 0 AND 11 " <>
                 "AND octet_length(variant_name) BETWEEN 1 AND 32000 AND octet_length(page_name) BETWEEN 1 AND 32000 " <>
                 "AND (note IS NULL OR octet_length(note) BETWEEN 1 AND 32000) AND (picked OR note IS NOT NULL)"
           )
  end

  def down do
    drop table(:grid_review_items)
    drop table(:grid_reviews)
  end
end
