defmodule Aveline.Repo.Migrations.UserZones do
  @moduledoc """
  **Where a person's clock is** (docs/api.md, "A person's time zone"): the
  name of the time zone their browser last said (`Europe/Lisbon`), or null
  while none has. The people who share a workspace with them read their
  local time by it.

  Expand-only: one nullable column with no default, so nothing is
  rewritten and the release still serving during a deploy never reads it.
  Adding it locks `users` for a moment; a short lock_timeout, so a deploy
  that cannot take the lock fails rather than queueing every request
  behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def change do
    alter table(:users) do
      add :zone, :text
    end
  end
end
