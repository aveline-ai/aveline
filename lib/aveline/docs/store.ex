defmodule Aveline.Docs.Store do
  @moduledoc """
  A workspace's docs' IO (lifted from the Workshop's `Workshop.Docs.Store`;
  docs/api.md, "Docs"): the rows of `docs` (every version of every doc)
  and `doc_tags`. Decisions are `Aveline.Docs.Rules`'; this reads and
  writes, each write one transaction, every statement scoped to the
  workspace (`Aveline.Chat.Store.run!/3` binds its id where the SQL says
  `$W`).

  **A version is a row.** A save locks the doc's current row, checks the
  version the writer read (`base`: else `{:conflict, {:changed, base, current}}`), marks it
  superseded and inserts the next version; the unique indexes (one
  current row a doc, one current slug a workspace) make a lost race fail
  rather than fork. A delete and an undelete are versions too, so every
  act on a doc carries who and why.

  The tags' rows are `Aveline.Docs.Store.Tags`; the views'
  `Aveline.Docs.Views`.
  """

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Docs.Store.Tags
  alias Aveline.Docs.TagFilter
  alias Aveline.Docs.Version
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
    %Version{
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
  Current, undeleted docs, newest version first, that answer `tags`
  (`Aveline.Docs.TagFilter`), older than the cursor `{at_ms, id}`, at most
  `limit`. With no
  tag the orientation is left out (the door pins it first); with one it is
  a doc like any other, there if it carries them.
  """
  @spec list(Scope.t(), [String.t()], {integer(), integer()} | nil, pos_integer()) :: [Version.t()]
  def list(scope, tags, cursor, limit) do
    {before_ms, before_id} = cursor || {0, 0}
    {carry, params} = TagFilter.sql([tags], 4)

    rows(
      scope,
      "SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL " <>
        "AND #{carry} #{if tags == [], do: "AND NOT d.orientation "}" <>
        "AND ($1::bigint = 0 OR (#{ms("d.inserted_at")}, d.id) < ($1::bigint, $2::bigint)) " <>
        "ORDER BY d.inserted_at DESC, d.id DESC LIMIT $3",
      [before_ms, before_id, limit | params]
    )
  end

  @doc """
  Current, undeleted docs (the orientation included) as a view shows them:
  answering each list of `tags` (the view's own, and what is added on top;
  `Aveline.Docs.TagFilter`); edited within `edited_days`; in one column
  of a board (`{:tag, slug}`, `{:none, scope}` or nil); matching `q`;
  `sort` `"recent"` (the newest change first), `"oldest"` (its exact
  reverse) or `"title"`; `limit` from `offset`.
  """
  @spec view_list(Scope.t(), map()) :: [Version.t()]
  def view_list(scope, %{} = o) do
    {where, params} = view_where(o)
    n = length(params)

    rows(
      scope,
      "SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND #{where} ORDER BY #{order(o.sort)} " <>
        "LIMIT $#{n + 1} OFFSET $#{n + 2}",
      params ++ [o.limit, o.offset]
    )
  end

  defp order("title"), do: "lower(d.title), d.id"
  defp order("oldest"), do: "d.inserted_at, d.id"
  defp order(_recent), do: "d.inserted_at DESC, d.id DESC"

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
        {:tag, slug} -> {"d.tags @> ARRAY[$3::text]", [slug]}
        {:none, scope} -> {"NOT EXISTS (SELECT 1 FROM unnest(d.tags) x WHERE x LIKE $3 || ':%')", [scope]}
        nil -> {"$3::text IS NULL", [nil]}
      end

    {carry, tag_params} = TagFilter.sql(o.tags, 5)

    {"NOT d.superseded AND d.deleted_at IS NULL " <>
       "AND ($1::text IS NULL OR #{Aveline.Docs.Search.matches_sql("english", "$1", "$4")}) " <>
       "AND #{carry} " <>
       "AND ($2::int IS NULL OR d.inserted_at > #{@now} - make_interval(days => $2::int)) " <>
       "AND " <> column_sql, [o[:q], o[:edited_days]] ++ column_params ++ ["english"] ++ tag_params}
  end

  @doc "The workspace's orientation's current row (made first if need be)."
  @spec orientation(Scope.t()) :: Version.t()
  def orientation(scope) do
    ensure_orientation(scope)

    scope
    |> rows("SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.orientation AND NOT d.superseded", [])
    |> List.first()
  end

  @doc """
  The docs a person pinned (`Aveline.Docs.Pins`), as they are now, the
  deleted ones left out, in the order they were pinned.
  """
  @spec pinned(Scope.t(), String.t()) :: [Version.t()]
  def pinned(scope, user_id) do
    rows(
      scope,
      "SELECT #{@cols} FROM doc_pins p JOIN docs d ON d.workspace_id = p.workspace_id AND d.base_id = p.doc_base_id " <>
        "AND NOT d.superseded AND d.deleted_at IS NULL " <>
        "WHERE p.workspace_id = $W AND p.user_id = $1::text::uuid ORDER BY p.pinned_at, p.doc_base_id",
      [user_id]
    )
  end

  @doc "A doc's current row by its slug (deleted ones too), or nil."
  @spec current(Scope.t(), String.t()) :: Version.t() | nil
  def current(scope, slug) do
    scope
    |> rows("SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.slug = $1 AND NOT d.superseded", [slug])
    |> List.first()
  end

  @doc "One version of the doc whose current slug is `slug`, or nil."
  @spec version(Scope.t(), String.t(), pos_integer()) :: Version.t() | nil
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
  @spec history(Scope.t(), String.t(), non_neg_integer(), pos_integer()) :: [Version.t()]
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

  defp known_tags!(scope, tags) do
    known =
      q!(scope, "SELECT slug FROM doc_tags WHERE workspace_id = $W AND slug = ANY($1::text[])", [tags]).rows
      |> List.flatten()

    case tags -- known do
      [] -> :ok
      gone -> Repo.rollback({:invalid, :tags, {:gone, gone}})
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
  while one is taken in the workspace). `{:ok, doc}`, or a refusal: the
  writer's day spent, a tag gone meanwhile, or no slug free.
  """
  @spec create(Scope.t(), map(), actor(), pos_integer()) :: {:ok, Version.t()} | {:error, Aveline.Docs.Refusal.t()}
  def create(scope, %{title: title} = fields, actor, cap) do
    Repo.transaction(fn ->
      within_cap!(scope, actor, cap)
      Tags.shared!(scope)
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

      slug = Docs.free_slug(slug, taken) || Repo.rollback({:conflict, :slug_full})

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
  (`fn current -> {:ok, fields} | {:error, reason} end`, run inside the
  transaction), checked against `base` when given (`{:conflict, {:changed,
  base, current}}` otherwise). `{:ok, doc}` or `{:error, reason}`
  (`:not_found`, the writer's day spent, a tag gone, or `change`'s own).
  """
  @spec next(Scope.t(), String.t(), pos_integer() | nil, actor(), pos_integer(), (Version.t() ->
                                                                                    {:ok, map()}
                                                                                    | {:error, Aveline.Docs.Refusal.t()})) ::
          {:ok, Version.t()} | {:error, Aveline.Docs.Refusal.t()}
  def next(scope, slug, base, actor, cap, change) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_doc, scope.workspace_id, slug})])
      within_cap!(scope, actor, cap)
      Tags.shared!(scope)

      current =
        scope
        |> rows(
          "SELECT #{@cols} FROM docs d WHERE d.workspace_id = $W AND d.slug = $1 AND NOT d.superseded FOR UPDATE",
          [slug]
        )
        |> List.first() || Repo.rollback(:not_found)

      if base != nil and base != current.version, do: Repo.rollback({:conflict, {:changed, base, current.version}})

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
end
