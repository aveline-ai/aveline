defmodule Aveline.Repo.Migrations.UserPhotos do
  @moduledoc """
  **A person's photo** (docs/api.md, "A person's photo"): one row an
  account at most, the same in every workspace they are in, so the table
  holds no workspace. Its bytes are kept under the same rule as a
  `files` row's (`store`: in the row, or in the bucket with the row
  naming the object); the row's id is the photo's version. The account
  deleted, the row goes with it.

  Expand-only: a new table that the release still serving during a
  deploy never reads. Creating it locks `users` (its reference) only for
  as long as that takes; a short lock_timeout, so a deploy that cannot
  take the lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def change do
    create table(:user_photos, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :size, :integer, null: false
      add :bytes, :binary
      add :store, :text, null: false, default: "database"
      add :object_key, :text
      add :sha256, :binary, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:user_photos, [:user_id])

    create constraint(:user_photos, :user_photos_store,
             check:
               "(store = 'database' AND bytes IS NOT NULL AND object_key IS NULL) " <>
                 "OR (store = 's3' AND bytes IS NULL AND object_key IS NOT NULL)"
           )

    create constraint(:user_photos, :user_photos_size, check: "size > 0 AND octet_length(sha256) = 32")
  end
end
