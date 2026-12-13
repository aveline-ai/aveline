defmodule Aveline.Repo.Migrations.FilesInABucket do
  @moduledoc """
  A file's bytes may live in an S3-compatible bucket (docs/deploy.md,
  "File storage"): the row says where (`store`: 'database' or 's3') and,
  in the bucket, under what key (`object_key`); `bytes` is null then.
  `sha256` is the bytes' digest, written with every new row (null on the
  rows written before), so bytes read back from the bucket are served
  only when they are the file.

  Expand-only: the release still serving during a deploy writes rows with
  bytes and without the new columns (the default says 'database', which
  is true of them) and reads `bytes`, which every row it wrote still
  holds. Every change is metadata only (a constant default; dropping NOT
  NULL); the check is added NOT VALID (new writes only, at once) and
  validated in the next migration. A short lock_timeout: a deploy that
  cannot take the lock fails rather than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def change do
    alter table(:files) do
      add :store, :text, null: false, default: "database"
      add :object_key, :text
      add :sha256, :binary
    end

    execute "ALTER TABLE files ALTER COLUMN bytes DROP NOT NULL", "ALTER TABLE files ALTER COLUMN bytes SET NOT NULL"

    # A row holds its bytes, or names the object that does: never both,
    # never neither.
    create constraint(:files, :files_store,
             check:
               "(store = 'database' AND bytes IS NOT NULL AND object_key IS NULL) OR " <>
                 "(store = 's3' AND bytes IS NULL AND object_key IS NOT NULL)",
             validate: false
           )
  end
end
