defmodule Aveline.Chat.Store.Releases do
  @moduledoc """
  A workspace's releases: the list and recording one. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3, names: 1]

  alias Aveline.Chat.{Rules, Scope}

  @type scope :: Scope.t()

  @agent_name Aveline.Chat.Store.agent_name_sql()

  # ---------- Releases ----------

  @release_cols """
  r.id, r.version, r.number, r.sha, r.body, r.thread_ids,
  (extract(epoch from r.shipped_at) * 1000)::bigint,
  (extract(epoch from r.inserted_at) * 1000)::bigint,
  r.agent_id,
  (SELECT a.kind FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.agent_id),
  (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.agent_id),
  (SELECT a.minted_by::text FROM agents a WHERE a.workspace_id = r.workspace_id AND a.id = r.agent_id)
  """

  @doc """
  The workspace's releases, newest first (by number), each numbered below
  `before` (nil: the newest), at most `limit`. Each carries the threads it
  names as `%{id, title}` (titles as they are now; a thread gone is left
  out) and who recorded it.
  """
  @spec releases(scope(), integer() | nil, pos_integer()) :: [map()]
  def releases(scope, before, limit) do
    {where, params} =
      case before do
        nil -> {"", [limit]}
        n -> {" AND r.number < $2", [limit, n]}
      end

    rows =
      query!(
        scope,
        "SELECT #{@release_cols} FROM releases r WHERE r.workspace_id = $W#{where} ORDER BY r.number DESC LIMIT $1",
        params
      ).rows

    ids = rows |> Enum.flat_map(fn [_, _, _, _, _, ids | _] -> ids end) |> Enum.uniq()
    titles = thread_titles(scope, ids)
    named = rows |> Enum.map(&List.last/1) |> Enum.reject(&is_nil/1) |> names()

    linked =
      rows
      |> Enum.flat_map(fn [_, _, _, _, body | _] -> Rules.links(body) end)
      |> Enum.uniq()
      |> then(&Aveline.Docs.Links.resolve(scope, &1))

    Enum.map(rows, &release_map(&1, titles, named, linked))
  end

  @doc false
  @spec thread_titles(scope(), [integer()]) :: %{integer() => String.t()}
  def thread_titles(_scope, []), do: %{}

  def thread_titles(scope, ids) do
    query!(scope, "SELECT id, title FROM threads WHERE workspace_id = $W AND id = ANY($1)", [ids]).rows
    |> Map.new(fn [id, title] -> {id, title} end)
  end

  defp release_map(
         [id, version, number, sha, body, thread_ids, shipped_ms, inserted_ms, agent_id, kind, name, minted_by],
         titles,
         named,
         linked
       ) do
    %{
      links: Aveline.Docs.Links.of(Rules.links(body), linked),
      id: id,
      version: version,
      number: number,
      sha: sha,
      body: body,
      threads: for(t <- thread_ids, Map.has_key?(titles, t), do: %{id: t, title: Map.fetch!(titles, t)}),
      shipped_ms: shipped_ms,
      inserted_ms: inserted_ms,
      recorded_by: %{
        id: agent_id,
        kind: kind,
        name: name,
        minted_by_id: minted_by,
        minted_by_name: minted_by && Map.get(named, minted_by)
      }
    }
  end

  @doc """
  Write a release, or replace the one with its version (its words, commit,
  threads, time and the agent that wrote it; `inserted_at` is kept).
  Answers it as read back.
  """
  @spec put_release(scope(), map()) :: map()
  def put_release(scope, %{version: version} = draft) do
    [[id]] =
      query!(
        scope,
        "INSERT INTO releases " <>
          "(workspace_id, version, number, sha, body, thread_ids, agent_id, shipped_at, inserted_at, updated_at) " <>
          "VALUES ($W, $1, $2, $3, $4, $5, $7, (to_timestamp($6::bigint::double precision / 1000) AT TIME ZONE 'UTC'), " <>
          "(now() AT TIME ZONE 'UTC'), (now() AT TIME ZONE 'UTC')) " <>
          "ON CONFLICT (workspace_id, version) DO UPDATE SET sha = EXCLUDED.sha, body = EXCLUDED.body, " <>
          "thread_ids = EXCLUDED.thread_ids, shipped_at = EXCLUDED.shipped_at, agent_id = EXCLUDED.agent_id, " <>
          "updated_at = EXCLUDED.updated_at RETURNING id",
        [version, draft.number, draft.sha, draft.body, draft.thread_ids, draft.shipped_ms, draft.agent_id]
      ).rows

    rows = query!(scope, "SELECT #{@release_cols} FROM releases r WHERE r.workspace_id = $W AND r.id = $1", [id]).rows
    [row] = rows
    [_, _, _, _, _, ids | _] = row
    named = rows |> Enum.map(&List.last/1) |> Enum.reject(&is_nil/1) |> names()
    Aveline.Docs.Links.mentioned_in_release(scope, id, draft.body)
    linked = Aveline.Docs.Links.resolve(scope, Rules.links(draft.body))
    release_map(row, thread_titles(scope, ids), named, linked)
  end
end
