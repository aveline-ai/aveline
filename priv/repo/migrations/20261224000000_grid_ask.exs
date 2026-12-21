defmodule Aveline.Repo.Migrations.GridAsk do
  @moduledoc """
  **What a mock grid asks** (docs/api.md, "Mock grids"): `look` for one
  that only shows (a before and an after, the pages of something built),
  `pick` for one a person chooses among. Null is a pick: every grid from
  before this column, and one the release still serving during a deploy
  writes.

  Expand-only: one nullable column with no default and no constraint
  (`Aveline.Chat.Grids.Rules` reads anything but `look` as a pick), so
  nothing is rewritten or scanned and the old release never reads it.
  Adding it locks `grids` for a moment; a short lock_timeout, so a deploy
  that cannot take the lock fails rather than queueing every request
  behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def change do
    alter table(:grids) do
      add :ask, :text
    end
  end
end
