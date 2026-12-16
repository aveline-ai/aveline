defmodule Aveline.Repo.Migrations.DocAndViewPins do
  @moduledoc """
  **A person's pinned docs and views** (docs/api.md, "Pins of docs and
  views"), as `pins` is their pinned threads: one row a person and thing,
  theirs alone.

    * `doc_pins`: a pin is on the doc, not on a version: `doc_base_id` is
      the id of its first version, which every later one carries
      (`docs.base_id`). A doc deleted is a version like any other, so its
      pins stay, unseen, and are there again when it is brought back;
    * `view_pins`: a view deleted is gone, and its pins with it.

  A person's account, their workspace, or the thing itself gone: the row
  goes too (`ON DELETE CASCADE`). Every reference to a workspace table is
  composite, so no pin names a doc or a view of another workspace.

  The statements: two `CREATE TABLE`, two indexes on the new (empty)
  tables, two foreign keys. The order of the locks: only new tables, each
  locked by nobody else. Their foreign keys take a short SHARE ROW
  EXCLUSIVE lock on the tables they name, in one order: `workspaces`,
  `users`, `docs`, `doc_views`. No existing table is altered, and no
  request writes both `docs` and `doc_views` in one transaction, so this
  migration and a live request cannot wait on each other.

  Expand-only: the release still serving during a deploy never reads or
  writes the new tables, and a view it deletes takes its pins with it in
  the database. A short lock_timeout: a deploy that cannot take a lock
  fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:doc_pins, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      # The doc's first version's id: the same for every version of it.
      add :doc_base_id, :bigint, primary_key: true
      add :pinned_at, :utc_datetime_usec, null: false
    end

    create table(:view_pins, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :view_id, :bigint, primary_key: true
      add :pinned_at, :utc_datetime_usec, null: false
    end

    execute """
    ALTER TABLE doc_pins ADD CONSTRAINT doc_pins_doc_base_id_fkey
      FOREIGN KEY (workspace_id, doc_base_id) REFERENCES docs (workspace_id, id)
      ON DELETE CASCADE
    """

    execute """
    ALTER TABLE view_pins ADD CONSTRAINT view_pins_view_id_fkey
      FOREIGN KEY (workspace_id, view_id) REFERENCES doc_views (workspace_id, id)
      ON DELETE CASCADE
    """

    # A delete of the doc or the view finds its pins.
    create index(:doc_pins, [:workspace_id, :doc_base_id])
    create index(:view_pins, [:workspace_id, :view_id])
  end

  def down do
    drop table(:view_pins)
    drop table(:doc_pins)
  end
end
