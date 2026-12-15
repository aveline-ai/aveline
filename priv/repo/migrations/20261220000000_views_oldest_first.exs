defmodule Aveline.Repo.Migrations.ViewsOldestFirst do
  @moduledoc """
  A saved view's order may be `oldest` (docs/api.md, "A view's order"):
  `doc_views_shape` with one more value of `sort`, the rest as it was.

  Expand-only: every row there is passes, and the release still serving
  during a deploy (or put back after one) reads an order it does not know
  as `recent`. The check is added NOT VALID (new writes only, at once) and
  validated in the next migration. A short lock_timeout: a deploy that
  cannot take the lock fails rather than queueing every request behind it.
  Going down leaves the rows alone: the narrow check is of new writes.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up, do: shape("'recent', 'oldest', 'title'")
  def down, do: shape("'recent', 'title'")

  defp shape(sorts) do
    drop constraint(:doc_views, :doc_views_shape)

    create constraint(:doc_views, :doc_views_shape,
             check:
               "cardinality(tags) <= 16 AND (edited_days IS NULL OR edited_days BETWEEN 1 AND 365) " <>
                 "AND (group_by IS NULL OR group_by ~ '^[a-z0-9][a-z0-9-]{0,31}$') " <>
                 "AND sort IN (#{sorts}) AND layout IN ('list', 'board') " <>
                 "AND updated_kind IN ('user', 'deployer', 'builder') " <>
                 "AND (updated_kind = 'user') = (updated_agent IS NULL)",
             validate: false
           )
  end
end
