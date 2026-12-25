defmodule Aveline.Repo.Migrations.ValidateAgentSearchesSkills do
  @moduledoc """
  Validates `agent_searches_shape_2` (the migration before added it
  unvalidated): one scan of `agent_searches` under SHARE UPDATE
  EXCLUSIVE, which blocks other DDL on the table and neither reads nor
  writes. Every row there was admitted by the check it replaces, which
  allowed less, so the validation cannot fail.

  The previous release is untouched: nothing it reads or writes changes.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    execute "ALTER TABLE agent_searches VALIDATE CONSTRAINT agent_searches_shape_2"
  end

  def down, do: :ok
end
