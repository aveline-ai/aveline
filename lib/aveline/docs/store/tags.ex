defmodule Aveline.Docs.Store.Tags do
  @moduledoc """
  A workspace's doc tags' IO (lifted from the Workshop's
  `Workshop.Docs.Store`; docs/api.md, "Docs"): the rows of `doc_tags`,
  every statement scoped to the workspace (`$W`). Decisions are
  `Aveline.Docs.Rules`'.

  **A tag's rename or removal** changes the tag on every doc's current row
  only: past versions keep the tags they had. Tags change one at a time
  in a workspace (an exclusive lock); a doc write holds the same lock
  shared (`shared!/1`) and checks its tags under it, so no version ever
  wears a tag that is gone.
  """

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Docs.Tag
  alias Aveline.Repo

  @type actor :: Aveline.Docs.Store.actor()

  defp q!(scope, sql, params), do: Store.run!(scope, sql, params)

  @now "(now() AT TIME ZONE 'UTC')"

  defp tags_lock(scope), do: :erlang.phash2({:aveline_doc_tags, scope.workspace_id})

  @doc "Inside a doc write's transaction: the tags' lock, shared."
  @spec shared!(Scope.t()) :: Postgrex.Result.t()
  def shared!(scope), do: Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [tags_lock(scope)])

  defp tags_exclusive!(scope), do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [tags_lock(scope)])

  @counts "SELECT x AS slug, count(*) AS n FROM docs d, unnest(d.tags) x " <>
            "WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL GROUP BY x"

  @tag_cols "t.slug, t.description, t.color, t.position, t.updated_kind, t.updated_by::text, " <>
              "(SELECT u.username FROM users u WHERE u.id = t.updated_by), t.updated_agent, " <>
              "(SELECT a.kind FROM agents a WHERE a.workspace_id = t.workspace_id AND a.id = t.updated_agent), " <>
              "(SELECT coalesce(a.user_id, a.minted_by)::text FROM agents a WHERE a.workspace_id = t.workspace_id AND a.id = t.updated_agent), " <>
              "(SELECT u.username FROM agents a JOIN users u ON u.id = coalesce(a.user_id, a.minted_by) " <>
              "WHERE a.workspace_id = t.workspace_id AND a.id = t.updated_agent), " <>
              "(extract(epoch from t.updated_at) * 1000)::bigint"

  defp tag_row([
         slug,
         description,
         color,
         position,
         kind,
         user,
         user_name,
         agent,
         _agent_kind,
         person,
         person_name,
         at,
         count
       ]),
       do: %Tag{
         slug: slug,
         description: description,
         color: color,
         position: position,
         count: count,
         by: Docs.by(kind, nil, {user, user_name}, agent, {person, person_name}),
         at_ms: at
       }

  @tag_order "split_part(t.slug, ':', 1), t.position NULLS LAST, t.slug"

  @doc "Every tag of the workspace, in order (by scope, position, name), with how many current docs carry it."
  @spec tags(Scope.t()) :: [Tag.t()]
  def tags(scope) do
    q!(
      scope,
      "SELECT #{@tag_cols}, coalesce(c.n, 0) FROM doc_tags t LEFT JOIN (#{@counts}) c ON c.slug = t.slug " <>
        "WHERE t.workspace_id = $W ORDER BY #{@tag_order}",
      []
    ).rows
    |> Enum.map(&tag_row/1)
  end

  @spec tag(Scope.t(), String.t()) :: Tag.t() | nil
  def tag(scope, slug) do
    q!(
      scope,
      "SELECT #{@tag_cols}, (SELECT count(*) FROM docs d WHERE d.workspace_id = t.workspace_id AND NOT d.superseded " <>
        "AND d.deleted_at IS NULL AND d.tags @> ARRAY[t.slug]) FROM doc_tags t WHERE t.workspace_id = $W AND t.slug = $1",
      [slug]
    ).rows
    |> Enum.map(&tag_row/1)
    |> List.first()
  end

  @doc "The workspace's tags, as a set of slugs."
  @spec tag_slugs(Scope.t()) :: MapSet.t()
  def tag_slugs(scope) do
    q!(scope, "SELECT slug FROM doc_tags WHERE workspace_id = $W", []).rows |> List.flatten() |> MapSet.new()
  end

  # Who changes a tag or a view: `[kind, user, agent]`.
  @doc false
  @spec updater(actor()) :: list()
  def updater({:user, user_id, _role}), do: ["user", user_id, nil]
  def updater({:agent, %Agent{kind: kind, id: id}}), do: [kind, nil, id]

  @doc "A new tag. `{:ok, tag}`, or a refusal: the slug taken, or the workspace's tags full."
  @spec create_tag(Scope.t(), String.t(), String.t(), String.t(), actor(), integer() | nil) ::
          {:ok, Tag.t()} | {:error, {:conflict, {:tag_taken, String.t()} | :tags_full}}
  def create_tag(scope, slug, description, color, actor, position \\ nil) do
    [kind, user, agent] = updater(actor)

    Repo.transaction(fn ->
      tags_exclusive!(scope)
      [[n]] = q!(scope, "SELECT count(*) FROM doc_tags WHERE workspace_id = $W", []).rows
      if n >= Docs.max_tag_count(), do: Repo.rollback({:conflict, :tags_full})

      case q!(
             scope,
             "INSERT INTO doc_tags (workspace_id, slug, description, color, created_by, position, updated_kind, " <>
               "updated_by, updated_agent, inserted_at, updated_at) " <>
               "VALUES ($W, $1, $2, $3, $4::text::uuid, $5, $6, $4::text::uuid, $7, #{@now}, #{@now}) " <>
               "ON CONFLICT (workspace_id, slug) DO NOTHING RETURNING slug",
             [slug, description, color, user, position, kind, agent]
           ).rows do
        [[_]] -> tag(scope, slug)
        [] -> Repo.rollback({:conflict, {:tag_taken, slug}})
      end
    end)
  end

  @doc """
  A tag changed: its description, colour and position, and maybe its
  slug (written on every current doc that carries the old one; past
  versions keep the old). `{:ok, tag}`, `{:error, :not_found}` or a
  refusal: the new slug taken, or a doc that would carry two tags of a scope.
  """
  @spec update_tag(Scope.t(), String.t(), String.t(), String.t(), String.t(), integer() | nil, actor()) ::
          {:ok, Tag.t()} | {:error, :not_found | {:conflict, {:tag_taken, String.t()} | :scope_clash}}
  def update_tag(scope, slug, new_slug, description, color, position, actor) do
    [kind, user, agent] = updater(actor)

    Repo.transaction(fn ->
      tags_exclusive!(scope)
      tag(scope, slug) || Repo.rollback(:not_found)

      if new_slug != slug do
        if tag(scope, new_slug), do: Repo.rollback({:conflict, {:tag_taken, new_slug}})
        if clash?(scope, slug, new_slug), do: Repo.rollback({:conflict, :scope_clash})

        q!(
          scope,
          "UPDATE docs SET tags = array_replace(tags, $1, $2) WHERE workspace_id = $W AND NOT superseded AND $1 = ANY(tags)",
          [slug, new_slug]
        )
      end

      q!(
        scope,
        "UPDATE doc_tags SET slug = $2, description = $3, color = $4, position = $5, updated_kind = $6, " <>
          "updated_by = $7::text::uuid, updated_agent = $8, updated_at = #{@now} WHERE workspace_id = $W AND slug = $1",
        [slug, new_slug, description, color, position, kind, user, agent]
      )

      tag(scope, new_slug) || Repo.rollback(:not_found)
    end)
  end

  defp clash?(scope, old, new) do
    case Docs.scope(new) do
      nil ->
        false

      tag_scope ->
        q!(
          scope,
          "SELECT 1 FROM docs WHERE workspace_id = $W AND NOT superseded AND $1 = ANY(tags) AND EXISTS " <>
            "(SELECT 1 FROM unnest(tags) x WHERE x <> $1 AND x LIKE $2 || ':%') LIMIT 1",
          [old, tag_scope]
        ).num_rows > 0
    end
  end

  @doc "A tag deleted: taken off every current doc (past versions keep it). `:ok` or `{:error, :not_found}`."
  @spec delete_tag(Scope.t(), String.t()) :: :ok | {:error, :not_found}
  def delete_tag(scope, slug) do
    Repo.transaction(fn ->
      tags_exclusive!(scope)

      if q!(scope, "DELETE FROM doc_tags WHERE workspace_id = $W AND slug = $1", [slug]).num_rows == 0,
        do: Repo.rollback(:not_found)

      q!(
        scope,
        "UPDATE docs SET tags = array_remove(tags, $1) WHERE workspace_id = $W AND NOT superseded AND $1 = ANY(tags)",
        [slug]
      )

      :ok
    end)
    |> case do
      {:ok, :ok} -> :ok
      e -> e
    end
  end
end
