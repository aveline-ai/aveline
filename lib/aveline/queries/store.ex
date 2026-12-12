defmodule Aveline.Queries.Store do
  @moduledoc """
  A workspace's saved queries' rows (`queries`; lifted from the
  Workshop's `Workshop.Queries.Store`): every version of every query,
  kept as docs keep theirs: a save locks the query's name, counts the
  writer's day inside the write, supersedes the current row and inserts
  the next version. Each version names its connection. Every statement is
  scoped to the workspace.
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Repo

  @now "(now() AT TIME ZONE 'UTC')"

  @cols """
  q.id, q.base_id, q.version, q.name, q.description, q.sql, q.why, q.actor_kind, q.actor_role,
  q.actor_user::text, (SELECT u.username FROM users u WHERE u.id = q.actor_user),
  q.actor_agent, q.actor_person::text, (SELECT u.username FROM users u WHERE u.id = q.actor_person),
  q.deleted_at IS NOT NULL, (extract(epoch from q.inserted_at) * 1000)::bigint,
  (SELECT c.version FROM queries c WHERE c.workspace_id = q.workspace_id AND c.base_id = q.base_id AND NOT c.superseded),
  q.connection_id,
  (SELECT k.name FROM connections k WHERE k.workspace_id = q.workspace_id AND k.id = q.connection_id),
  (SELECT k.deleted_at IS NOT NULL FROM connections k WHERE k.workspace_id = q.workspace_id AND k.id = q.connection_id)
  """

  defp row([
         id,
         base,
         version,
         name,
         description,
         sql,
         why,
         kind,
         role,
         user,
         user_name,
         agent,
         person,
         person_name,
         deleted,
         at,
         latest,
         connection_id,
         connection,
         connection_gone
       ]) do
    %{
      id: id,
      base_id: base,
      version: version,
      name: name,
      description: description,
      sql: sql,
      why: why,
      by: Docs.by(kind, role, {user, user_name}, agent, {person, person_name}),
      deleted: deleted,
      at_ms: at,
      latest: latest,
      connection_id: connection_id,
      connection: connection,
      connection_gone: connection_gone == true
    }
  end

  defp rows(scope, sql, params), do: Store.run!(scope, sql, params).rows |> Enum.map(&row/1)

  # A doc names a query when a line of its body reads `query: <name>` (the
  # chart block's own line).
  @uses "d.body ~ ('(^|\\n)[ \\t]*query:[ \\t]*' || q.name || '[ \\t]*(\\n|$)')"

  @doc "Current queries (deleted ones too, marked), by name, with how many current docs use each."
  @spec list(Scope.t(), pos_integer()) :: [map()]
  def list(scope, limit) do
    Store.run!(
      scope,
      "SELECT #{@cols}, (SELECT count(*) FROM docs d WHERE d.workspace_id = q.workspace_id AND NOT d.superseded " <>
        "AND d.deleted_at IS NULL AND #{@uses}) FROM queries q WHERE q.workspace_id = $W AND NOT q.superseded " <>
        "ORDER BY q.name LIMIT $1",
      [limit]
    ).rows
    |> Enum.map(fn r -> r |> Enum.drop(-1) |> row() |> Map.put(:docs, List.last(r)) end)
  end

  @spec current(Scope.t(), String.t()) :: map() | nil
  def current(scope, name),
    do:
      scope
      |> rows("SELECT #{@cols} FROM queries q WHERE q.workspace_id = $W AND q.name = $1 AND NOT q.superseded", [name])
      |> List.first()

  @spec version(Scope.t(), String.t(), pos_integer()) :: map() | nil
  def version(scope, name, n) do
    scope
    |> rows(
      "SELECT #{@cols} FROM queries q JOIN queries c ON c.workspace_id = q.workspace_id AND c.base_id = q.base_id " <>
        "AND NOT c.superseded AND c.name = $1 WHERE q.workspace_id = $W AND q.version = $2",
      [name, n]
    )
    |> List.first()
  end

  @spec history(Scope.t(), String.t(), non_neg_integer(), pos_integer()) :: [map()]
  def history(scope, name, before, limit) do
    rows(
      scope,
      "SELECT #{@cols} FROM queries q JOIN queries c ON c.workspace_id = q.workspace_id AND c.base_id = q.base_id " <>
        "AND NOT c.superseded AND c.name = $1 WHERE q.workspace_id = $W AND ($2::int = 0 OR q.version < $2) " <>
        "ORDER BY q.version DESC LIMIT $3",
      [name, before, limit]
    )
  end

  @doc "The current, undeleted docs of the workspace whose chart blocks name this query: `[%{slug, title}]`."
  @spec docs_using(Scope.t(), String.t()) :: [map()]
  def docs_using(scope, name) do
    Store.run!(
      scope,
      "SELECT d.slug, d.title FROM docs d, (SELECT $1::text AS name) q " <>
        "WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL AND #{@uses} ORDER BY d.title LIMIT 100",
      [name]
    ).rows
    |> Enum.map(fn [slug, title] -> %{slug: slug, title: title} end)
  end

  @doc "The names of the workspace's current, undeleted queries among `names`."
  @spec existing(Scope.t(), [String.t()]) :: [String.t()]
  def existing(_scope, []), do: []

  def existing(scope, names) do
    Store.run!(
      scope,
      "SELECT name FROM queries WHERE workspace_id = $W AND NOT superseded AND deleted_at IS NULL AND name = ANY($1)",
      [names]
    ).rows
    |> List.flatten()
  end

  # ---------- Writes ----------

  defp within_cap!(scope, actor, cap) do
    {key, where, params} =
      case actor do
        {:user, id, _} -> {"user:" <> id, "actor_kind = 'user' AND actor_user = $1::text::uuid", [id]}
        {:agent, %{id: id}} -> {"agent:#{id}", "actor_agent = $1", [id]}
      end

    Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_query_writer, scope.workspace_id, key})])

    [[n]] =
      Store.run!(
        scope,
        "SELECT count(*) FROM queries WHERE workspace_id = $W AND #{where} AND inserted_at > #{@now} - interval '1 day'",
        params
      ).rows

    if n >= cap, do: Repo.rollback({:over_cap, cap})
  end

  defp insert!(scope, f, actor) do
    [kind, user, agent, person, role] = Aveline.Docs.Store.actor_params(actor)

    [[id]] =
      Store.run!(
        scope,
        "INSERT INTO queries (id, workspace_id, base_id, version, name, description, sql, connection_id, why, actor_kind, " <>
          "actor_user, actor_agent, actor_person, actor_role, deleted_at, inserted_at) VALUES " <>
          "(nextval('queries_id_seq'), $W, coalesce($1::bigint, currval('queries_id_seq')), " <>
          "$2, $3, $4, $5, $6, $7, $8, $9::text::uuid, $10, $11::text::uuid, $12, " <>
          "CASE WHEN $13::boolean THEN #{@now} END, #{@now}) RETURNING id",
        [
          f.base_id,
          f.version,
          f.name,
          f.description,
          f.sql,
          f.connection_id,
          f.why,
          kind,
          user,
          agent,
          person,
          role,
          f.deleted
        ]
      ).rows

    scope |> rows("SELECT #{@cols} FROM queries q WHERE q.workspace_id = $W AND q.id = $1", [id]) |> List.first()
  end

  defp lock_name!(scope, name),
    do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_query, scope.workspace_id, name})])

  @doc "Version 1 of a new query. `{:ok, query}`, or `{:error, :taken | {:over_cap, n}}`."
  @spec create(Scope.t(), map(), Aveline.Docs.Store.actor(), pos_integer()) :: {:ok, map()} | {:error, term()}
  def create(scope, fields, actor, cap) do
    Repo.transaction(fn ->
      lock_name!(scope, fields.name)
      within_cap!(scope, actor, cap)
      if current(scope, fields.name), do: Repo.rollback(:taken)
      insert!(scope, Map.merge(fields, %{base_id: nil, version: 1, deleted: false}), actor)
    end)
  end

  @doc """
  The next version of `name`, made by `change` from its current row,
  checked against `base` when given (`{:changed, current_version}`
  otherwise).
  """
  @spec next(Scope.t(), String.t(), pos_integer() | nil, Aveline.Docs.Store.actor(), pos_integer(), (map() ->
                                                                                                       {:ok, map()}
                                                                                                       | {:error,
                                                                                                          term()})) ::
          {:ok, map()} | {:error, term()}
  def next(scope, name, base, actor, cap, change) do
    Repo.transaction(fn ->
      lock_name!(scope, name)
      within_cap!(scope, actor, cap)

      current =
        scope
        |> rows(
          "SELECT #{@cols} FROM queries q WHERE q.workspace_id = $W AND q.name = $1 AND NOT q.superseded FOR UPDATE",
          [name]
        )
        |> List.first() || Repo.rollback(:not_found)

      if base != nil and base != current.version, do: Repo.rollback({:changed, current.version})

      case change.(current) do
        {:ok, fields} ->
          Store.run!(scope, "UPDATE queries SET superseded = true WHERE workspace_id = $W AND id = $1", [current.id])

          insert!(
            scope,
            %{
              base_id: current.base_id,
              version: current.version + 1,
              name: current.name,
              description: Map.get(fields, :description, current.description),
              sql: Map.get(fields, :sql, current.sql),
              connection_id: Map.get(fields, :connection_id, current.connection_id),
              why: fields.why,
              deleted: Map.get(fields, :deleted, current.deleted)
            },
            actor
          )

        {:error, e} ->
          Repo.rollback(e)
      end
    end)
  end
end
