defmodule Aveline.Docs.Store do
  @moduledoc """
  A workspace's docs' IO (lifted from the Workshop's `Workshop.Docs.Store`;
  docs/api.md, "Docs"): the rows of `docs` (every version of every doc)
  and `doc_tags`. Decisions are `Aveline.Docs.Rules`'; this reads and
  writes, each write one transaction, every statement scoped to the
  workspace (`Aveline.Chat.Store.run!/3` binds its id where the SQL says
  `$W`).

  **A version is a row.** A save locks the doc's current row, checks the
  version the writer read (`base`: else `{:changed, current}`), marks it
  superseded and inserts the next version; the unique indexes (one
  current row a doc, one current slug a workspace) make a lost race fail
  rather than fork. A delete and an undelete are versions too, so every
  act on a doc carries who and why.

  **A tag's rename or removal** changes the tag on every doc's current row
  only: past versions keep the tags they had.
  """

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Repo

  @type actor :: {:user, String.t(), String.t()} | {:agent, Agent.t()}

  defp q!(scope, sql, params), do: Store.run!(scope, sql, params)

  @now "(now() AT TIME ZONE 'UTC')"
  defp ms(col), do: "(extract(epoch from #{col}) * 1000)::bigint"

  @cols """
  d.id, d.base_id, d.version, d.superseded, d.slug, d.title, d.summary, d.body, d.tags,
  d.orientation, d.why, d.actor_kind, d.actor_role, d.actor_user::text,
  (SELECT u.username FROM users u WHERE u.id = d.actor_user),
  d.actor_agent, d.actor_person::text, (SELECT u.username FROM users u WHERE u.id = d.actor_person),
  d.deleted_at IS NOT NULL, #{"(extract(epoch from d.inserted_at) * 1000)::bigint"},
  (SELECT c.version FROM docs c WHERE c.workspace_id = d.workspace_id AND c.base_id = d.base_id AND NOT c.superseded),
  d.questions
  """

  defp row([
         id,
         base_id,
         version,
         superseded,
         slug,
         title,
         summary,
         body,
         tags,
         orientation,
         why,
         kind,
         role,
         user_id,
         user_name,
         agent_id,
         person_id,
         person_name,
         deleted,
         at_ms,
         latest,
         questions
       ]) do
    %{
      id: id,
      base_id: base_id,
      version: version,
      superseded: superseded,
      slug: slug,
      title: title,
      summary: summary,
      body: body,
      tags: tags || [],
      orientation: orientation,
      why: why,
      by: Docs.by(kind, role, {user_id, user_name}, agent_id, {person_id, person_name}),
      deleted: deleted,
      at_ms: at_ms,
      latest: latest,
      questions: questions || []
    }
  end

  defp rows(scope, sql, params), do: q!(scope, sql, params).rows |> Enum.map(&row/1)

  # ---------- The orientation ----------

  @doc """
  The workspace's orientation, made from the starter text the first time
  any door reads its docs (one current orientation a workspace: a second
  writer's insert is a no-op under the partial unique index).
  """
  @spec ensure_orientation(Scope.t()) :: :ok
  def ensure_orientation(scope) do
    q!(
      scope,
      "INSERT INTO docs (id, workspace_id, base_id, version, slug, title, body, orientation, why, actor_kind, inserted_at) " <>
        "SELECT nextval('docs_id_seq'), $W, currval('docs_id_seq'), 1, $1, $2, $3, true, $4, 'library', #{@now} " <>
        "WHERE NOT EXISTS (SELECT 1 FROM docs WHERE workspace_id = $W AND orientation AND NOT superseded) " <>
        "ON CONFLICT DO NOTHING",
      [Docs.orientation_slug(), Docs.orientation_title(), Docs.orientation_body(), Docs.orientation_why()]
    )

    :ok
  end

  # ---------- Reads ----------

  @doc "Current, undeleted docs' slugs and titles, newest first, at most `limit`."
  @spec titles(Scope.t(), pos_integer()) :: [%{slug: String.t(), title: String.t()}]
  def titles(scope, limit) do
    q!(
      scope,
      "SELECT slug, title FROM docs WHERE workspace_id = $W AND NOT superseded AND deleted_at IS NULL " <>
        "ORDER BY inserted_at DESC LIMIT $1",
      [limit]
    ).rows
    |> Enum.map(fn [slug, title] -> %{slug: slug, title: title} end)
  end

  @doc """
  Current, undeleted docs but the orientation, newest version first,
  carrying every tag of `tags`, older than the cursor `{at_ms, id}`, at
  most `limit`.
  """
  @spec list(Scope.t(), [String.t()], {integer(), integer()} | nil, pos_integer()) :: [map()]
  def list(scope, tags, cursor, limit) do
    {before_ms, before_id} = cursor || {0, 0}

    rows(
      scope,
      "SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL " <>
        "AND NOT d.orientation AND d.tags @> $1::text[] " <>
        "AND ($2::bigint = 0 OR (#{ms("d.inserted_at")}, d.id) < ($2::bigint, $3::bigint)) " <>
        "ORDER BY d.inserted_at DESC, d.id DESC LIMIT $4",
      [tags, before_ms, before_id, limit]
    )
  end

  @doc """
  Current, undeleted docs (the orientation included) as a view shows them:
  carrying every tag of `tags`; edited within `edited_days`; in one column
  of a board (`{:tag, slug}`, `{:none, scope}` or nil); matching `q`;
  `sort` `"recent"` or `"title"`; `limit` from `offset`.
  """
  @spec view_list(Scope.t(), map()) :: [map()]
  def view_list(scope, %{} = o) do
    {where, params} = view_where(o)
    order = if o.sort == "title", do: "lower(d.title), d.id", else: "d.inserted_at DESC, d.id DESC"
    n = length(params)

    rows(
      scope,
      "SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND #{where} ORDER BY #{order} " <>
        "LIMIT $#{n + 1} OFFSET $#{n + 2}",
      params ++ [o.limit, o.offset]
    )
  end

  @doc "How many docs `view_list/2` would show in all."
  @spec view_count(Scope.t(), map()) :: non_neg_integer()
  def view_count(scope, %{} = o) do
    {where, params} = view_where(o)
    [[n]] = q!(scope, "SELECT count(*) FROM docs d WHERE d.workspace_id = $W AND #{where}", params).rows
    n
  end

  @doc "How many docs each column of a board grouped by `scope_tag` would show: `%{tag => n}`, `\"none\"` for none."
  @spec view_counts(Scope.t(), map(), String.t()) :: %{String.t() => non_neg_integer()}
  def view_counts(scope, %{} = o, scope_tag) do
    {where, params} = view_where(Map.put(o, :column, nil))

    q!(
      scope,
      "SELECT coalesce(s.x, 'none'), count(*) FROM docs d " <>
        "LEFT JOIN LATERAL (SELECT x FROM unnest(d.tags) x WHERE x LIKE $#{length(params) + 1} || ':%' LIMIT 1) s ON true " <>
        "WHERE d.workspace_id = $W AND #{where} GROUP BY 1",
      params ++ [scope_tag]
    ).rows
    |> Map.new(fn [tag, n] -> {tag, n} end)
  end

  defp view_where(o) do
    {column_sql, column_params} =
      case o[:column] do
        {:tag, slug} -> {"d.tags @> ARRAY[$4::text]", [slug]}
        {:none, scope} -> {"NOT EXISTS (SELECT 1 FROM unnest(d.tags) x WHERE x LIKE $4 || ':%')", [scope]}
        nil -> {"$4::text IS NULL", [nil]}
      end

    {"NOT d.superseded AND d.deleted_at IS NULL " <>
       "AND ($1::text IS NULL OR #{Aveline.Docs.Search.matches_sql("english", "$1", "$5")}) " <>
       "AND d.tags @> $2::text[] " <>
       "AND ($3::int IS NULL OR d.inserted_at > #{@now} - make_interval(days => $3::int)) " <>
       "AND " <> column_sql, [o[:q], o.tags, o[:edited_days]] ++ column_params ++ ["english"]}
  end

  @doc "The workspace's orientation's current row (made first if need be)."
  @spec orientation(Scope.t()) :: map()
  def orientation(scope) do
    ensure_orientation(scope)

    scope
    |> rows("SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.orientation AND NOT d.superseded", [])
    |> List.first()
  end

  @doc "A doc's current row by its slug (deleted ones too), or nil."
  @spec current(Scope.t(), String.t()) :: map() | nil
  def current(scope, slug) do
    scope
    |> rows("SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.slug = $1 AND NOT d.superseded", [slug])
    |> List.first()
  end

  @doc "One version of the doc whose current slug is `slug`, or nil."
  @spec version(Scope.t(), String.t(), pos_integer()) :: map() | nil
  def version(scope, slug, n) do
    scope
    |> rows(
      "SELECT #{@cols} FROM docs d JOIN docs c ON c.workspace_id = d.workspace_id AND c.base_id = d.base_id " <>
        "AND NOT c.superseded AND c.slug = $1 WHERE d.workspace_id = $W AND d.version = $2",
      [slug, n]
    )
    |> List.first()
  end

  @doc "A doc's versions, newest first, below `before` (0: from the newest), at most `limit`."
  @spec history(Scope.t(), String.t(), non_neg_integer(), pos_integer()) :: [map()]
  def history(scope, slug, before, limit) do
    rows(
      scope,
      "SELECT #{@cols} FROM docs d JOIN docs c ON c.workspace_id = d.workspace_id AND c.base_id = d.base_id " <>
        "AND NOT c.superseded AND c.slug = $1 " <>
        "WHERE d.workspace_id = $W AND ($2::int = 0 OR d.version < $2) ORDER BY d.version DESC LIMIT $3",
      [slug, before, limit]
    )
  end

  # ---------- Writes ----------

  @doc "The columns an actor writes: `[kind, user, agent, person, role]`."
  @spec actor_params(actor()) :: list()
  def actor_params({:user, user_id, role}), do: ["user", user_id, nil, nil, role]

  def actor_params({:agent, %Agent{kind: "builder", id: id, user_id: person}}),
    do: ["builder", nil, id, person, nil]

  def actor_params({:agent, %Agent{kind: "deployer", id: id, minted_by: person}}),
    do: ["deployer", nil, id, person, nil]

  # A writer's doc versions in the workspace in the last day, counted
  # inside the write's transaction under a lock of that writer's, so
  # parallel writes never overshoot `cap`.
  defp within_cap!(scope, actor, cap) do
    {key, where, params} =
      case actor do
        {:user, user_id, _} ->
          {"user:" <> user_id, "actor_kind = 'user' AND actor_user = $1::text::uuid", [user_id]}

        {:agent, %Agent{id: id}} ->
          {"agent:#{id}", "actor_agent = $1", [id]}
      end

    Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_doc_writer, scope.workspace_id, key})])

    [[n]] =
      q!(
        scope,
        "SELECT count(*) FROM docs WHERE workspace_id = $W AND #{where} AND inserted_at > #{@now} - interval '1 day'",
        params
      ).rows

    if n >= cap, do: Repo.rollback({:over_cap, cap})
  end

  # Tags change one at a time in a workspace (an exclusive lock); a doc
  # write holds the same lock shared and checks its tags under it, so no
  # version ever wears a tag that is gone.
  defp tags_lock(scope), do: :erlang.phash2({:aveline_doc_tags, scope.workspace_id})
  defp tags_shared!(scope), do: Repo.query!("SELECT pg_advisory_xact_lock_shared($1)", [tags_lock(scope)])
  defp tags_exclusive!(scope), do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [tags_lock(scope)])

  defp known_tags!(scope, tags) do
    known =
      q!(scope, "SELECT slug FROM doc_tags WHERE workspace_id = $W AND slug = ANY($1::text[])", [tags]).rows
      |> List.flatten()

    case tags -- known do
      [] -> :ok
      gone -> Repo.rollback({:unknown_tags, gone})
    end
  end

  defp insert!(scope, fields, actor) do
    [kind, user, agent, person, role] = actor_params(actor)

    [[id]] =
      q!(
        scope,
        "INSERT INTO docs (id, workspace_id, base_id, version, slug, title, summary, body, tags, orientation, " <>
          "why, actor_kind, actor_user, actor_agent, actor_person, deleted_at, inserted_at, actor_role, questions) VALUES " <>
          "(nextval('docs_id_seq'), $W, coalesce($1::bigint, currval('docs_id_seq')), $2, $3, $4, $5, $6, " <>
          "$7::text[], $8, $9, $10, $11::text::uuid, $12, $13::text::uuid, " <>
          "CASE WHEN $14::boolean THEN #{@now} END, #{@now}, $15, $16::text[]) RETURNING id",
        [
          fields.base_id,
          fields.version,
          fields.slug,
          fields.title,
          fields.summary,
          fields.body,
          fields.tags,
          fields.orientation,
          fields.why,
          kind,
          user,
          agent,
          person,
          fields.deleted,
          role,
          Map.get(fields, :questions, [])
        ]
      ).rows

    id
  end

  defp by_id(scope, id),
    do: scope |> rows("SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.id = $1", [id]) |> List.first()

  @doc """
  A new doc: version 1 under a slug made from its title (a number added
  while one is taken in the workspace). `{:ok, doc}` or `{:error, e}`.
  """
  @spec create(Scope.t(), map(), actor(), pos_integer()) :: {:ok, map()} | {:error, term()}
  def create(scope, %{title: title} = fields, actor, cap) do
    Repo.transaction(fn ->
      within_cap!(scope, actor, cap)
      tags_shared!(scope)
      known_tags!(scope, fields.tags)
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_doc_slugs, scope.workspace_id})])
      slug = Docs.slug_of(title)

      taken =
        q!(
          scope,
          "SELECT slug FROM docs WHERE workspace_id = $W AND NOT superseded AND slug LIKE $1 || '%'",
          [String.slice(slug, 0, 49)]
        ).rows
        |> List.flatten()
        |> MapSet.new()

      slug = Docs.free_slug(slug, taken) || Repo.rollback(:slug_full)

      id =
        insert!(
          scope,
          Map.merge(fields, %{base_id: nil, version: 1, slug: slug, orientation: false, deleted: false}),
          actor
        )

      by_id(scope, id)
    end)
  end

  @doc """
  The next version of a doc, made by `change` from its locked current row
  (`fn current -> {:ok, fields} | {:error, e} end`), checked against `base`
  when given (`{:changed, current_version}` otherwise). `{:ok, doc}` or
  `{:error, e}` (`:not_found`).
  """
  @spec next(Scope.t(), String.t(), pos_integer() | nil, actor(), pos_integer(), (map() ->
                                                                                    {:ok, map()} | {:error, term()})) ::
          {:ok, map()} | {:error, term()}
  def next(scope, slug, base, actor, cap, change) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_doc, scope.workspace_id, slug})])
      within_cap!(scope, actor, cap)
      tags_shared!(scope)

      current =
        scope
        |> rows(
          "SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.slug = $1 AND NOT d.superseded FOR UPDATE",
          [slug]
        )
        |> List.first() || Repo.rollback(:not_found)

      if base != nil and base != current.version, do: Repo.rollback({:changed, current.version})

      case change.(current) do
        {:ok, fields} ->
          if Map.has_key?(fields, :tags), do: known_tags!(scope, fields.tags)
          q!(scope, "UPDATE docs SET superseded = true WHERE workspace_id = $W AND id = $1", [current.id])

          id =
            insert!(
              scope,
              %{
                base_id: current.base_id,
                version: current.version + 1,
                slug: current.slug,
                title: Map.get(fields, :title, current.title),
                summary: Map.get(fields, :summary, current.summary),
                body: Map.get(fields, :body, current.body),
                tags: Map.get(fields, :tags, current.tags),
                questions: Map.get(fields, :questions, current.questions),
                orientation: current.orientation,
                why: fields.why,
                deleted: Map.get(fields, :deleted, current.deleted)
              },
              actor
            )

          by_id(scope, id)

        {:error, e} ->
          Repo.rollback(e)
      end
    end)
  end

  # ---------- Tags ----------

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
       do: %{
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
  @spec tags(Scope.t()) :: [map()]
  def tags(scope) do
    q!(
      scope,
      "SELECT #{@tag_cols}, coalesce(c.n, 0) FROM doc_tags t LEFT JOIN (#{@counts}) c ON c.slug = t.slug " <>
        "WHERE t.workspace_id = $W ORDER BY #{@tag_order}",
      []
    ).rows
    |> Enum.map(&tag_row/1)
  end

  @spec tag(Scope.t(), String.t()) :: map() | nil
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

  @doc "A new tag. `{:ok, tag}` or `{:error, :taken | :full}`."
  @spec create_tag(Scope.t(), String.t(), String.t(), String.t(), actor(), integer() | nil) ::
          {:ok, map()} | {:error, term()}
  def create_tag(scope, slug, description, color, actor, position \\ nil) do
    [kind, user, agent] = updater(actor)

    Repo.transaction(fn ->
      tags_exclusive!(scope)
      [[n]] = q!(scope, "SELECT count(*) FROM doc_tags WHERE workspace_id = $W", []).rows
      if n >= Docs.max_tag_count(), do: Repo.rollback(:full)

      case q!(
             scope,
             "INSERT INTO doc_tags (workspace_id, slug, description, color, created_by, position, updated_kind, " <>
               "updated_by, updated_agent, inserted_at, updated_at) " <>
               "VALUES ($W, $1, $2, $3, $4::text::uuid, $5, $6, $4::text::uuid, $7, #{@now}, #{@now}) " <>
               "ON CONFLICT (workspace_id, slug) DO NOTHING RETURNING slug",
             [slug, description, color, user, position, kind, agent]
           ).rows do
        [[_]] -> tag(scope, slug)
        [] -> Repo.rollback(:taken)
      end
    end)
  end

  @doc """
  A tag changed: its description, colour and position, and maybe its
  slug (written on every current doc that carries the old one; past
  versions keep the old). `{:ok, tag}` or `{:error, e}`.
  """
  @spec update_tag(Scope.t(), String.t(), String.t(), String.t(), String.t(), integer() | nil, actor()) ::
          {:ok, map()} | {:error, term()}
  def update_tag(scope, slug, new_slug, description, color, position, actor) do
    [kind, user, agent] = updater(actor)

    Repo.transaction(fn ->
      tags_exclusive!(scope)
      tag(scope, slug) || Repo.rollback(:not_found)

      if new_slug != slug do
        if tag(scope, new_slug), do: Repo.rollback(:taken)
        if clash?(scope, slug, new_slug), do: Repo.rollback(:scope_clash)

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
