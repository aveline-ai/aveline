defmodule Aveline.Docs.Links do
  @moduledoc """
  Docs in the chat (lifted from the Workshop's `Workshop.Docs.Links`;
  docs/api.md, "Docs in the chat"): what a message's or a release's
  `#doc:` and `#view:` references stand for now in the SAME workspace
  (`resolve/2`), where each doc is mentioned (`doc_mentions`, written
  with the message or release that mentions it), and a doc's changes
  recorded against a thread (`doc_events`: a quiet line in its flow, not
  a message), and `#query:` references to the workspace's saved queries.
  """

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{Rules, Scope, Store}
  alias Aveline.Repo

  @now "(now() AT TIME ZONE 'UTC')"
  defp ms(col), do: "(extract(epoch from #{col}) * 1000)::bigint"

  # ---------- References ----------

  @doc """
  The titles of the references that exist now in this workspace, keyed
  by `{kind, key}`: a current, undeleted doc's title; a view's name; a
  current, undeleted query's name. A
  reference to nothing (or to another workspace's doc) is not in the map.
  """
  @spec resolve(Scope.t(), [{String.t(), String.t()}]) :: %{{String.t(), String.t()} => String.t()}
  def resolve(_scope, []), do: %{}

  def resolve(scope, pairs) do
    keys = fn kind -> for {^kind, key} <- pairs, do: key end

    docs =
      case keys.("doc") do
        [] ->
          []

        slugs ->
          Store.run!(
            scope,
            "SELECT slug, title FROM docs WHERE workspace_id = $W AND NOT superseded AND deleted_at IS NULL " <>
              "AND slug = ANY($1)",
            [slugs]
          ).rows
          |> Enum.map(fn [k, t] -> {{"doc", k}, t} end)
      end

    views =
      case keys.("view") do
        [] ->
          []

        slugs ->
          Store.run!(scope, "SELECT slug, name FROM doc_views WHERE workspace_id = $W AND slug = ANY($1)", [slugs]).rows
          |> Enum.map(fn [k, t] -> {{"view", k}, t} end)
      end

    queries =
      case keys.("query") do
        [] -> []
        names -> scope |> Aveline.Queries.Store.existing(names) |> Enum.map(&{{"query", &1}, &1})
      end

    Map.new(docs ++ views ++ queries)
  end

  @doc "A text's references that exist, in the order written: `[%{kind, key, title}]`."
  @spec of([{String.t(), String.t()}], map()) :: [map()]
  def of(pairs, titles) do
    for {kind, key} = pair <- pairs,
        title = Map.get(titles, pair),
        title != nil,
        do: %{kind: kind, key: key, title: title}
  end

  # ---------- Mentions ----------

  @doc "Record the docs a message's words mention (`#doc:<slug>` of a current doc of the workspace)."
  @spec mentioned_in_message(Scope.t(), integer(), integer(), String.t()) :: :ok
  def mentioned_in_message(scope, message_id, thread_id, words) do
    for slug <- doc_slugs(words) do
      Store.run!(
        scope,
        "INSERT INTO doc_mentions (workspace_id, doc_slug, message_id, thread_id, inserted_at) " <>
          "SELECT $W, $1, $2, $3, #{@now} WHERE EXISTS " <>
          "(SELECT 1 FROM docs WHERE workspace_id = $W AND slug = $1 AND NOT superseded)",
        [slug, message_id, thread_id]
      )
    end

    :ok
  end

  @doc "Record the docs a release's words mention, replacing what it mentioned before."
  @spec mentioned_in_release(Scope.t(), integer(), String.t()) :: :ok
  def mentioned_in_release(scope, release_id, words) do
    Store.run!(scope, "DELETE FROM doc_mentions WHERE workspace_id = $W AND release_id = $1", [release_id])

    for slug <- doc_slugs(words) do
      Store.run!(
        scope,
        "INSERT INTO doc_mentions (workspace_id, doc_slug, release_id, inserted_at) " <>
          "SELECT $W, $1, $2, #{@now} WHERE EXISTS " <>
          "(SELECT 1 FROM docs WHERE workspace_id = $W AND slug = $1 AND NOT superseded)",
        [slug, release_id]
      )
    end

    :ok
  end

  defp doc_slugs(words), do: for({"doc", slug} <- Rules.links(words), do: slug)

  @doc "The most a doc's page lists of where it is mentioned."
  @spec max_mentions() :: pos_integer()
  def max_mentions, do: 10

  @doc """
  Where a doc of the workspace is mentioned, newest first: each release
  once and each thread once (titled as it is now), at most
  `max_mentions/0`; releases and threads of this workspace only.
  """
  @spec mentions(Scope.t(), String.t()) :: [map()]
  def mentions(scope, slug) do
    Store.run!(
      scope,
      "SELECT kind, release_version, thread_id, thread_title, at FROM (" <>
        "SELECT DISTINCT ON (coalesce(m.thread_id, -m.release_id)) " <>
        "CASE WHEN m.release_id IS NULL THEN 'thread' ELSE 'release' END AS kind, " <>
        "r.version AS release_version, t.id AS thread_id, t.title AS thread_title, " <>
        "#{ms("m.inserted_at")} AS at, m.id AS mid FROM doc_mentions m " <>
        "LEFT JOIN releases r ON r.workspace_id = m.workspace_id AND r.id = m.release_id " <>
        "LEFT JOIN threads t ON t.workspace_id = m.workspace_id AND t.id = m.thread_id " <>
        "WHERE m.workspace_id = $W AND m.doc_slug = $1 ORDER BY coalesce(m.thread_id, -m.release_id), m.id DESC) x " <>
        "ORDER BY at DESC, mid DESC LIMIT $2",
      [slug, max_mentions()]
    ).rows
    |> Enum.map(fn
      ["release", version, _, _, at] -> %{kind: "release", version: version, at_ms: at}
      ["thread", _, id, title, at] -> %{kind: "thread", id: id, title: title, at_ms: at}
    end)
  end

  # ---------- A doc's changes in a thread ----------

  @doc """
  Record a doc's change against a thread, or fold it into the thread's
  last line when that line is the same doc's by the same agent and
  nothing was written in the thread since. Answers the line.
  """
  @spec record_event(Scope.t(), integer(), String.t(), String.t(), String.t(), Agent.t()) :: map()
  def record_event(scope, thread_id, slug, change, why, %Agent{kind: kind, id: agent_id}) do
    {:ok, id} =
      Repo.transaction(fn ->
        Repo.query!("SELECT pg_advisory_xact_lock($1)", [
          :erlang.phash2({:aveline_doc_events, scope.workspace_id, thread_id})
        ])

        [[newest]] =
          Store.run!(scope, "SELECT coalesce(max(id), 0) FROM messages WHERE workspace_id = $W AND thread_id = $1", [
            thread_id
          ]).rows

        last =
          Store.run!(
            scope,
            "SELECT e.id FROM doc_events e WHERE e.workspace_id = $W AND e.thread_id = $1 AND e.doc_slug = $2 " <>
              "AND e.actor_kind = $3 AND e.actor_agent = $4 " <>
              "AND e.id = (SELECT max(id) FROM doc_events WHERE workspace_id = $W AND thread_id = $1) " <>
              "AND e.after_message = $5",
            [thread_id, slug, kind, agent_id, newest]
          ).rows

        case last do
          [[id]] ->
            Store.run!(
              scope,
              "UPDATE doc_events SET changes = changes + 1, why = $2, " <>
                "change = CASE WHEN change = 'created' AND $3 <> 'deleted' THEN 'created' ELSE $3 END, " <>
                "updated_at = #{@now} WHERE workspace_id = $W AND id = $1",
              [id, why, change]
            )

            id

          [] ->
            [[id]] =
              Store.run!(
                scope,
                "INSERT INTO doc_events (workspace_id, thread_id, doc_slug, change, why, actor_kind, actor_agent, " <>
                  "after_message, inserted_at, updated_at) VALUES ($W, $1, $2, $3, $4, $5, $6, $7, #{@now}, #{@now}) " <>
                  "RETURNING id",
                [thread_id, slug, change, why, kind, agent_id, newest]
              ).rows

            id
        end
      end)

    event(scope, id)
  end

  @event_cols """
  e.id, e.thread_id, e.doc_slug, d.title, e.change, e.why, e.actor_kind, e.actor_agent,
  (SELECT coalesce(a.user_id, a.minted_by)::text FROM agents a WHERE a.workspace_id = e.workspace_id AND a.id = e.actor_agent),
  (SELECT u.username FROM agents a JOIN users u ON u.id = coalesce(a.user_id, a.minted_by)
    WHERE a.workspace_id = e.workspace_id AND a.id = e.actor_agent),
  e.changes, #{"(extract(epoch from e.inserted_at) * 1000)::bigint"}, #{"(extract(epoch from e.updated_at) * 1000)::bigint"},
  e.after_message
  """

  @event_from "FROM doc_events e LEFT JOIN docs d ON d.workspace_id = e.workspace_id AND d.slug = e.doc_slug " <>
                "AND NOT d.superseded AND d.deleted_at IS NULL"

  @doc "One line of the workspace, by id."
  @spec event(Scope.t(), integer()) :: map() | nil
  def event(scope, id) do
    Store.run!(scope, "SELECT #{@event_cols} #{@event_from} WHERE e.workspace_id = $W AND e.id = $1", [id]).rows
    |> Enum.map(&event_row/1)
    |> List.first()
  end

  @doc """
  A thread's lines after a message from `from_id` (0: the start) up to
  `to_id` (nil: the newest, and the lines after it), at most 200.
  """
  @spec events(Scope.t(), integer(), integer(), integer() | nil) :: [map()]
  def events(scope, thread_id, from_id, to_id \\ nil) do
    Store.run!(
      scope,
      "SELECT #{@event_cols} #{@event_from} WHERE e.workspace_id = $W AND e.thread_id = $1 " <>
        "AND e.after_message >= $2 AND ($3::bigint IS NULL OR e.after_message < $3) " <>
        "ORDER BY e.after_message, e.id LIMIT 200",
      [thread_id, from_id, to_id]
    ).rows
    |> Enum.map(&event_row/1)
  end

  defp event_row([
         id,
         thread_id,
         slug,
         title,
         change,
         why,
         kind,
         agent,
         person,
         person_name,
         changes,
         at,
         updated,
         after_id
       ]) do
    %{
      id: id,
      thread_id: thread_id,
      slug: slug,
      title: title,
      change: change,
      why: why,
      by: Aveline.Docs.Rules.by(kind, nil, {nil, nil}, agent, {person, person_name}),
      changes: changes,
      at_ms: at,
      updated_ms: updated,
      after_id: after_id
    }
  end
end
