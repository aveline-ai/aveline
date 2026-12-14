defmodule Aveline.Repo.Migrations.DefaultWorkspace do
  @moduledoc """
  **A person's default workspace**: `users.default_workspace_id`, the
  workspace `/` opens for them. It applies only while they hold a role
  in that live workspace (read with the membership, never on its own).

  On its own, before the logo's migration: this one locks `users` (and
  `workspaces`, for the reference) and nothing else, so it never holds
  one table's lock while it waits for another's in an order a request
  takes them the other way round.

  Expand-only: the release still serving during a deploy never reads the
  column. Metadata only (a nullable column with no default). A short
  lock_timeout: a deploy that cannot take the lock fails rather than
  queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    alter table(:users) do
      add :default_workspace_id, references(:workspaces, type: :binary_id, on_delete: :nilify_all)
    end
  end

  def down do
    alter table(:users) do
      remove :default_workspace_id
    end
  end
end
