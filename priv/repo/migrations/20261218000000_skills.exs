defmodule Aveline.Repo.Migrations.Skills do
  @moduledoc """
  **A workspace's skills** (docs/api.md, "Skills"): what the project's
  repository holds under `.claude/skills/<name>/`, sent up by the
  workspace's deployer (`POST agent/skills/sync`) and read by its people.
  The instance fetches nothing.

    * `skill_syncs`: the log of every sync: which agent key (and so who
      minted it), the commit it was run at, when, how many skills it
      added, changed, removed and left unchanged, and the request it
      answered, if one was pending (who asked, their role then, when);
    * `skills`: a workspace's skills as the newest sync left them: the
      folder's name, SKILL.md's text and its sha256, what its frontmatter
      says (`title`, `description`), the other files' manifest (`files`:
      `[{path, size}]`, no bytes) and the sync that last wrote it;
    * `skill_sync_requests`: the pending request, one a workspace at
      most: who asked, their role at that moment, when. A sync deletes
      it (and records it on its own row). Its `id` is drawn from the
      messages' sequence, so the line it is in the deployer's inbox has a
      place among the messages' ids, which the inbox's cursor counts in.
      `heard_at` is when a read of the deployer's inbox first returned
      that line (null: none has yet). The id is drawn at the insert, so a
      message with a later id can be committed, and read, before the
      request is: until it is heard, the line is returned whatever the
      reader's cursor.

  The order of the locks: only new tables, each locked by nobody else.
  Their foreign keys take a short SHARE ROW EXCLUSIVE lock on the tables
  they name, always in the order `workspaces`, `users`, `agents`, then the
  new tables. No existing table is altered, and no request writes two of
  those three in one transaction, so this migration and a live request
  cannot wait on each other.

  Expand-only: the release still serving during a deploy never reads the
  new tables. A short lock_timeout: a deploy that cannot take a lock
  fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create table(:skill_syncs, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      # Who had asked for a sync when this one landed (null: nobody).
      add :requested_by_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :requested_role, :text
      add :requested_at, :utc_datetime_usec
      # The agent key that sent it: a deployer's (the doors' rule).
      add :agent_id, :bigint, null: false
      add :commit_sha, :text, null: false
      add :added, :integer, null: false
      add :changed, :integer, null: false
      add :removed, :integer, null: false
      add :unchanged, :integer, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:skill_syncs, [:workspace_id, :id])

    execute """
    ALTER TABLE skill_syncs ADD CONSTRAINT skill_syncs_agent_id_fkey
      FOREIGN KEY (workspace_id, agent_id) REFERENCES agents (workspace_id, id)
    """

    create constraint(:skill_syncs, :skill_syncs_commit_sha, check: "commit_sha ~ '^([0-9a-f]{40}|[0-9a-f]{64})$'")

    create constraint(:skill_syncs, :skill_syncs_counts,
             check: "added >= 0 AND changed >= 0 AND removed >= 0 AND unchanged >= 0"
           )

    create constraint(:skill_syncs, :skill_syncs_requested,
             check:
               "(requested_at IS NULL AND requested_role IS NULL AND requested_by_id IS NULL) OR " <>
                 "(requested_at IS NOT NULL AND requested_role IN ('owner', 'member'))"
           )

    create table(:skills, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :body, :text, null: false
      add :sha256, :text, null: false
      add :title, :text
      add :description, :text
      add :files, :jsonb, null: false
      # The sync that added it or last changed it.
      add :sync_id, :bigint, null: false
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:skills, [:workspace_id, :name])
    create unique_index(:skills, [:workspace_id, :id])

    execute """
    ALTER TABLE skills ADD CONSTRAINT skills_sync_id_fkey
      FOREIGN KEY (workspace_id, sync_id) REFERENCES skill_syncs (workspace_id, id)
    """

    create constraint(:skills, :skills_name, check: "name ~ '^[a-z0-9][a-z0-9-]{0,63}$'")
    create constraint(:skills, :skills_sha256, check: "sha256 ~ '^[0-9a-f]{64}$'")
    create constraint(:skills, :skills_body, check: "octet_length(body) <= 262144")
    create constraint(:skills, :skills_files, check: "jsonb_typeof(files) = 'array'")

    create table(:skill_sync_requests, primary_key: false) do
      add :id, :bigint, primary_key: true, default: fragment("nextval('messages_id_seq')")
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :role, :text, null: false
      add :inserted_at, :utc_datetime_usec, null: false
      add :heard_at, :utc_datetime_usec
    end

    # One pending request a workspace.
    create unique_index(:skill_sync_requests, [:workspace_id])
    create constraint(:skill_sync_requests, :skill_sync_requests_role, check: "role IN ('owner', 'member')")
  end

  def down do
    drop table(:skill_sync_requests)
    drop table(:skills)
    drop table(:skill_syncs)
  end
end
