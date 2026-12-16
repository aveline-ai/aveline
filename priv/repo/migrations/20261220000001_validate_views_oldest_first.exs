defmodule Aveline.Repo.Migrations.ValidateViewsOldestFirst do
  @moduledoc """
  Validates `doc_views_shape` (the previous migration added it NOT VALID):
  a scan under SHARE UPDATE EXCLUSIVE, which lets reads and writes go on.
  """
  use Ecto.Migration

  def change do
    execute "ALTER TABLE doc_views VALIDATE CONSTRAINT doc_views_shape", ""
  end
end
