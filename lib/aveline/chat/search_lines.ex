defmodule Aveline.Chat.SearchLines do
  @moduledoc """
  An agent's searches, shown in the thread it works in (docs/api.md, "An
  agent's searches in a thread"): a search door called with `thread_id`
  records what was searched, where and how many it found, and people see
  a quiet line there. Not a message: no unread, no bell, nothing in the
  list, nothing an agent reads.

  The one place the agents' search doors share: a controller wraps its
  door in `around/5`, which is parse (`thread_id`), load (the thread),
  decide (the rule `send` has: the deployer any thread, a builder its
  own), then the door itself, then write (the row, and the oldest past
  #{Aveline.Chat.SearchLines.Rules.keep()} dropped) and say (the
  thread's channel alone). A search without `thread_id` is recorded
  nowhere; a refused thread runs no search and records nothing.
  """

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{AgentCommands, Facts, Scope, Store, Wire}
  alias Aveline.Chat.SearchLines.Rules
  alias Aveline.Repo

  @now "(now() AT TIME ZONE 'UTC')"

  @type refusal :: :not_found | :not_your_thread | {:invalid, :search_thread, :format}

  @doc """
  Run an agent's search door, recording it against the thread
  `params["thread_id"]` names, if any. `door` answers as its controller
  renders it; the answer is the door's own, untouched. A person's call
  (`agent` nil) is the door alone.
  """
  @spec around(Scope.t(), Agent.t() | nil, map(), Rules.place(), (-> answer)) :: answer | {:refused, refusal()}
        when answer: term()
  def around(_scope, nil, _params, _place, door), do: door.()

  def around(scope, %Agent{} = agent, params, place, door) do
    case admit(scope, agent, params["thread_id"]) do
      {:ok, nil} ->
        door.()

      {:ok, thread_id} ->
        answer = door.()
        note(scope, agent, thread_id, place, params["q"], answer)
        answer

      {:error, reason} ->
        {:refused, reason}
    end
  end

  # The thread a search may be recorded against: one the agent may write in.
  defp admit(scope, agent, raw) do
    with {:ok, id} when is_integer(id) <- Rules.thread(raw),
         %{} = thread <- Store.Threads.agent_thread(scope, id) || {:error, :not_found},
         :ok <- AgentCommands.owns(Facts.agent(agent), Facts.thread(thread)) do
      {:ok, id}
    end
  end

  defp note(scope, agent, thread_id, place, raw_q, {:ok, json}) when is_binary(json) do
    with q when is_binary(q) <- Rules.words(raw_q),
         {:ok, decoded} <- Jason.decode(json),
         n when is_integer(n) <- Rules.found(place, decoded),
         %{} = line <- record(scope, thread_id, agent, place, q, n) do
      Store.Broadcasts.announce(scope, {:thread, thread_id, "search_event", Wire.search_event_json(line)})
    end

    :ok
  end

  defp note(_scope, _agent, _thread_id, _place, _q, _refused), do: :ok

  @doc """
  Write one search of a thread and drop the thread's oldest past
  #{Rules.keep()}. Answers the line, or nil when the thread is gone.
  """
  @spec record(Scope.t(), integer(), Agent.t(), Rules.place(), String.t(), non_neg_integer()) :: map() | nil
  def record(scope, thread_id, %Agent{kind: kind, id: agent_id}, place, q, found) do
    {:ok, id} =
      Repo.transaction(fn ->
        # One writer a thread: the count kept is exact.
        Repo.query!("SELECT pg_advisory_xact_lock($1)", [
          :erlang.phash2({:aveline_agent_searches, scope.workspace_id, thread_id})
        ])

        inserted =
          Store.run!(
            scope,
            "INSERT INTO agent_searches (workspace_id, thread_id, actor_kind, actor_agent, q, place, found, " <>
              "after_message, inserted_at) " <>
              "SELECT $W, t.id, $2, $3, $4, $5, $6, " <>
              "(SELECT coalesce(max(m.id), 0) FROM messages m WHERE m.workspace_id = $W AND m.thread_id = t.id), " <>
              "#{@now} FROM threads t WHERE t.workspace_id = $W AND t.id = $1 RETURNING id",
            [thread_id, kind, agent_id, q, Atom.to_string(place), found]
          ).rows

        Store.run!(
          scope,
          "DELETE FROM agent_searches WHERE workspace_id = $W AND thread_id = $1 AND id <= " <>
            "(SELECT s.id FROM agent_searches s WHERE s.workspace_id = $W AND s.thread_id = $1 " <>
            "ORDER BY s.id DESC OFFSET $2 LIMIT 1)",
          [thread_id, Rules.keep()]
        )

        case inserted do
          [[id]] -> id
          [] -> nil
        end
      end)

    id && line(scope, id)
  end

  @cols """
  s.id, s.thread_id, s.q, s.place, s.found, s.actor_kind, s.actor_agent,
  (SELECT coalesce(a.user_id, a.minted_by)::text FROM agents a WHERE a.workspace_id = s.workspace_id AND a.id = s.actor_agent),
  (SELECT u.username FROM agents a JOIN users u ON u.id = coalesce(a.user_id, a.minted_by)
    WHERE a.workspace_id = s.workspace_id AND a.id = s.actor_agent),
  (extract(epoch from s.inserted_at) * 1000)::bigint, s.after_message
  """

  @doc "One search of the workspace, by id."
  @spec line(Scope.t(), integer()) :: map() | nil
  def line(scope, id) do
    Store.run!(scope, "SELECT #{@cols} FROM agent_searches s WHERE s.workspace_id = $W AND s.id = $1", [id]).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc """
  The searches a page of a thread's messages covers, oldest first: the
  page is the messages from `first` to `last` (nil, nil: a page with
  none). Those made after a message of the page; before its first too
  when no older message is left, and after its last when no newer one
  is: so every search stands on exactly one page, however the page was
  asked for. At most #{Rules.keep()}: a thread keeps no more.
  """
  @spec lines(Scope.t(), integer(), integer() | nil, integer() | nil) :: [map()]
  def lines(scope, thread_id, first, last) do
    Store.run!(
      scope,
      "SELECT #{@cols} FROM agent_searches s WHERE s.workspace_id = $W AND s.thread_id = $1 " <>
        "AND ($2::bigint IS NULL OR s.after_message >= $2 OR NOT EXISTS (SELECT 1 FROM messages m " <>
        "WHERE m.workspace_id = $W AND m.thread_id = $1 AND m.id < $2)) " <>
        "AND ($3::bigint IS NULL OR s.after_message <= $3 OR NOT EXISTS (SELECT 1 FROM messages m " <>
        "WHERE m.workspace_id = $W AND m.thread_id = $1 AND m.id > $3)) " <>
        "ORDER BY s.after_message, s.id LIMIT #{Rules.keep()}",
      [thread_id, first, last]
    ).rows
    |> Enum.map(&row/1)
  end

  defp row([id, thread_id, q, place, found, kind, agent, person, person_name, at, after_id]) do
    %{
      id: id,
      thread_id: thread_id,
      q: q,
      place: place,
      found: found,
      by: Aveline.Docs.Rules.by(kind, nil, {nil, nil}, agent, {person, person_name}),
      at_ms: at,
      after_id: after_id
    }
  end
end
