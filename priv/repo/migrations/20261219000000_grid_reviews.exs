defmodule Aveline.Repo.Migrations.GridReviews do
  @moduledoc """
  **A person's review of a mock grid** (docs/api.md, "A review of a
  grid"): which cells they picked and what they noted on each, and one
  comment on the whole. The review is carried by a person's text message
  in the grid's thread (its words a plain copy); these rows are its
  structure.

    * `grid_reviews`: one row a review: the message that carries it
      (`message_id`), the grid's message it is about (`grid_message_id`)
      and the comment;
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

  Every reference to a workspace table is composite (`workspace_id` with
  the id): an item cannot name a file of another workspace, nor a review
  a message of another.

  The order of the locks: only new tables, each locked by nobody else.
  Their foreign keys take a short SHARE ROW EXCLUSIVE lock on the tables
  they name, in the order a post takes them: `workspaces`, then
  `messages`, then `files` (a message with images inserts its row, then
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
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:grid_reviews, [:workspace_id, :id])
    create unique_index(:grid_reviews, [:workspace_id, :message_id])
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
             check: "comment IS NULL OR char_length(comment) BETWEEN 1 AND 2000"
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

    # A cell is marked: picked, or noted, or both; a grid is 6 by 12 at most.
    create constraint(:grid_review_items, :grid_review_items_shape,
             check:
               "position BETWEEN 0 AND 23 AND variant BETWEEN 0 AND 5 AND page BETWEEN 0 AND 11 " <>
                 "AND char_length(variant_name) BETWEEN 1 AND 40 AND char_length(page_name) BETWEEN 1 AND 40 " <>
                 "AND (note IS NULL OR char_length(note) BETWEEN 1 AND 500) AND (picked OR note IS NOT NULL)"
           )
  end

  def down do
    drop table(:grid_review_items)
    drop table(:grid_reviews)
  end
end
