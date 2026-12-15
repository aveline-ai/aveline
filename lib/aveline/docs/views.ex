defmodule Aveline.Docs.Views do
  @moduledoc """
  A workspace's saved views of its docs: the rows of `doc_views` (lifted
  from the Workshop's `Workshop.Docs.Views`; the rules are
  `Aveline.Docs.Rules.check_view/3`). A view is a name, the tags it
  asks for (`Aveline.Docs.TagFilter`), an optional "edited within" window, a tag scope to group
  by, an order and a layout. Not versioned: a view keeps who last changed
  it (person or agent) and when. At most 50 a workspace.
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Docs.View
  alias Aveline.Repo

  @now "(now() AT TIME ZONE 'UTC')"

  @cols "v.slug, v.name, v.tags, v.edited_days, v.group_by, v.sort, v.layout, v.updated_kind, " <>
          "v.updated_by::text, (SELECT u.username FROM users u WHERE u.id = v.updated_by), v.updated_agent, " <>
          "(SELECT coalesce(a.user_id, a.minted_by)::text FROM agents a WHERE a.workspace_id = v.workspace_id AND a.id = v.updated_agent), " <>
          "(SELECT u.username FROM agents a JOIN users u ON u.id = coalesce(a.user_id, a.minted_by) " <>
          "WHERE a.workspace_id = v.workspace_id AND a.id = v.updated_agent), " <>
          "(extract(epoch from v.updated_at) * 1000)::bigint"

  defp row([slug, name, tags, days, group, sort, layout, kind, user, user_name, agent, person, person_name, at]) do
    who = Docs.by(kind, nil, {user, user_name}, agent, {person, person_name})

    %View{
      slug: slug,
      name: name,
      tags: tags || [],
      edited_days: days,
      group_by: group,
      sort: sort,
      layout: layout,
      by: who.name,
      who: who,
      at_ms: at
    }
  end

  @spec all(Scope.t()) :: [View.t()]
  def all(scope) do
    Store.run!(scope, "SELECT #{@cols} FROM doc_views v WHERE v.workspace_id = $W ORDER BY v.id", []).rows
    |> Enum.map(&row/1)
  end

  @spec get(Scope.t(), String.t()) :: View.t() | nil
  def get(scope, slug) do
    Store.run!(scope, "SELECT #{@cols} FROM doc_views v WHERE v.workspace_id = $W AND v.slug = $1", [slug]).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc "A new view: `{:ok, view}`, or `{:conflict, :views_full}` (50 already, or no slug free)."
  @spec create(Scope.t(), map(), Aveline.Docs.Store.actor()) :: {:ok, View.t()} | {:error, {:conflict, :views_full}}
  def create(scope, f, actor) do
    [kind, user, agent] = Aveline.Docs.Store.Tags.updater(actor)

    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_doc_views, scope.workspace_id})])
      [[n]] = Store.run!(scope, "SELECT count(*) FROM doc_views WHERE workspace_id = $W", []).rows
      if n >= Docs.max_views(), do: Repo.rollback({:conflict, :views_full})

      taken =
        Store.run!(scope, "SELECT slug FROM doc_views WHERE workspace_id = $W", []).rows
        |> List.flatten()
        |> MapSet.new()

      slug = Docs.free_view_slug(Docs.view_slug_of(f.name), taken) || Repo.rollback({:conflict, :views_full})

      Store.run!(
        scope,
        "INSERT INTO doc_views (workspace_id, slug, name, tags, edited_days, group_by, sort, layout, updated_kind, " <>
          "updated_by, updated_agent, inserted_at, updated_at) VALUES ($W, $1, $2, $3, $4, $5, $6, $7, $8, " <>
          "$9::text::uuid, $10, #{@now}, #{@now})",
        [slug, f.name, f.tags, f.edited_days, f.group_by, f.sort, f.layout, kind, user, agent]
      )

      get(scope, slug)
    end)
  end

  @doc "A view changed in place (its slug stays): `{:ok, view}` or `{:error, :not_found}`."
  @spec update(Scope.t(), String.t(), map(), Aveline.Docs.Store.actor()) :: {:ok, View.t()} | {:error, :not_found}
  def update(scope, slug, f, actor) do
    [kind, user, agent] = Aveline.Docs.Store.Tags.updater(actor)

    case Store.run!(
           scope,
           "UPDATE doc_views SET name = $2, tags = $3, edited_days = $4, group_by = $5, sort = $6, " <>
             "layout = $7, updated_kind = $8, updated_by = $9::text::uuid, updated_agent = $10, updated_at = #{@now} " <>
             "WHERE workspace_id = $W AND slug = $1",
           [slug, f.name, f.tags, f.edited_days, f.group_by, f.sort, f.layout, kind, user, agent]
         ) do
      %{num_rows: 1} -> {:ok, get(scope, slug)}
      _ -> {:error, :not_found}
    end
  end

  @spec delete(Scope.t(), String.t()) :: :ok | {:error, :not_found}
  def delete(scope, slug) do
    case Store.run!(scope, "DELETE FROM doc_views WHERE workspace_id = $W AND slug = $1", [slug]) do
      %{num_rows: 1} -> :ok
      _ -> {:error, :not_found}
    end
  end
end
