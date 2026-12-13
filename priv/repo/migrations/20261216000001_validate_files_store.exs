defmodule Aveline.Repo.Migrations.ValidateFilesStore do
  @moduledoc """
  Validates `files_store` (the previous migration added it NOT VALID): a
  scan under SHARE UPDATE EXCLUSIVE, which lets reads and writes go on.
  Every row there is was written with its bytes, so it passes.
  """
  use Ecto.Migration

  def change do
    execute "ALTER TABLE files VALIDATE CONSTRAINT files_store", ""
  end
end
