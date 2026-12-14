defmodule Aveline.Repo.Migrations.WorkspaceLogosAndDefaultWorkspace do
  @moduledoc """
  Two small things a person sees a workspace by.

  **A workspace's logo** (docs/api.md, "A workspace's logo"). Its bytes
  are a `files` row like a chat image's (so they live where FILE_STORE
  says, and the mover, the sweep and the doctor see them), held by no
  message: `files.message_id` may be null now. `workspace_logos` is the
  log of every change: who set or removed the logo, their role at that
  moment, and when (traceability). The newest row says what the logo is:
  `kind = 'set'` with its file, or `removed`. A replaced or removed logo's
  file is deleted, which nulls the older row's `file_id` (the row stays:
  it is the record).

  **A person's default workspace**: `users.default_workspace_id`, the
  workspace `/` opens for them. It applies only while they hold a role
  in that live workspace (read with the membership, never on its own).

  Expand-only: the release still serving during a deploy never reads the
  new table or column, and writes every `files` row with a message.
  Every change is metadata only (dropping NOT NULL, a nullable column
  with no default, a new table). A short lock_timeout: a deploy that
  cannot take the lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    execute "ALTER TABLE files ALTER COLUMN message_id DROP NOT NULL"

    create table(:workspace_logos, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :text, null: false
      add :file_id, :bigint
      add :actor_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :actor_role, :text, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:workspace_logos, [:workspace_id, :id])

    # A row names a file of its own workspace only; the file gone, the
    # row keeps its record and names nothing.
    execute """
    ALTER TABLE workspace_logos ADD CONSTRAINT workspace_logos_file_id_fkey
      FOREIGN KEY (workspace_id, file_id) REFERENCES files (workspace_id, id)
      ON DELETE SET NULL (file_id)
    """

    create constraint(:workspace_logos, :workspace_logos_kind,
             check: "kind IN ('set', 'removed') AND (kind = 'set' OR file_id IS NULL)"
           )

    # Only an owner sets or removes a logo: the role at that moment.
    create constraint(:workspace_logos, :workspace_logos_actor_role, check: "actor_role = 'owner'")

    alter table(:users) do
      add :default_workspace_id, references(:workspaces, type: :binary_id, on_delete: :nilify_all)
    end
  end

  def down do
    alter table(:users) do
      remove :default_workspace_id
    end

    drop table(:workspace_logos)
    execute "DELETE FROM files WHERE message_id IS NULL"
    execute "ALTER TABLE files ALTER COLUMN message_id SET NOT NULL"
  end
end
