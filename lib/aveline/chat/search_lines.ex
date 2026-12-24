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
  nowhere; a thread the agent only reads runs the search and records
  nothing (`recorded: false`); recording never breaks a search. A write
  that found no connection is tried once more (`retrying/2`).
  """

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{AgentCommands, Facts, Scope, Store, Wire}
  alias Aveline.Chat.SearchLines.Rules
  alias Aveline.Repo

  require Logger

  @now "(now() AT TIME ZONE 'UTC')"

  @type refusal :: :not_found | {:invalid, :search_thread, :format}

  @doc """
  Run an agent's search door, recording it against the thread
  `params["thread_id"]` names, if any. `door` answers as its controller
  renders it. The search is never the worse for being recorded: a
  thread the agent only reads (another agent's) runs the search and
  writes no line, and so does a record that fails; either answer then
  says `recorded: false`. Otherwise the answer is the door's own,
  untouched. A thread that is not there, or no id, is refused before
  the search. A person's call (`agent` nil) is the door alone.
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

        case note(scope, agent, thread_id, place, params, answer) do
          :failed -> unrecorded(answer)
          _ -> answer
        end

      {:error, :not_your_thread} ->
        unrecorded(door.())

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

  # A search's answer that left no line where one was asked for: it says so.
  defp unrecorded({:ok, json}) when is_binary(json) do
    if String.ends_with?(json, "}") and String.contains?(json, ~s("matched":)),
      do: {:ok, String.replace_suffix(json, "}", ~s(,"recorded":false}))},
      else: {:ok, json}
  end

  defp unrecorded(answer), do: answer

  # Write the line and say it. :ok (written), :none (nothing to write:
  # no search, or one refused) or :failed. Recording never breaks the
  # search: whatever goes wrong here is logged, and the search's answer
  # stands.
  defp note(scope, agent, thread_id, place, params, {:ok, json}) when is_binary(json) do
    with {:ok, decoded} <- Jason.decode(json),
         n when is_integer(n) <- Rules.found(place, decoded) do
      # A search answered. Words that cannot be kept (one character
      # longer than the table holds) leave no line: said, as any failure.
      with q when is_binary(q) <- Rules.words(params["q"]),
           %{} = line <- retrying(fn -> record(scope, thread_id, agent, place, q, n, Rules.paged?(params)) end) do
        Store.Broadcasts.announce(scope, {:thread, thread_id, "search_event", Wire.search_event_json(line)})
        :ok
      else
        _ -> :failed
      end
    else
      _ -> :none
    end
  rescue
    error ->
      Logger.error("an agent's search was not recorded: " <> Exception.format(:error, error, __STACKTRACE__))
      :failed
  catch
    kind, reason ->
      Logger.error("an agent's search was not recorded: " <> Exception.format(kind, reason, __STACKTRACE__))
      :failed
  end

  defp note(_scope, _agent, _thread_id, _place, _params, _refused), do: :none

  # How long before a write that found no connection is tried again.
  @pause_ms 150

  @doc """
  Run `write`, and once more after a short pause when it failed for
  want of a connection (the pool's queue timed out, or the connection
  dropped: `DBConnection.ConnectionError`), which a busy moment does
  and the next moment does not. Anything else (a refusal by the
  database, a bug) is not tried again; a second failure is the
  caller's, as the first would have been. A line that was not written
  is a search the people in the thread never see, so it is worth one
  more try; the search's own answer has waited this long already.
  """
  @spec retrying((-> result), non_neg_integer()) :: result when result: term()
  def retrying(write, pause_ms \\ @pause_ms) do
    write.()
  rescue
    error in [DBConnection.ConnectionError] ->
      Logger.warning("an agent's search is recorded again after: " <> Exception.message(error))
      Process.sleep(pause_ms)
      write.()
  end

  @doc """
  Write one search of a thread and drop the thread's oldest past
  #{Rules.keep()}. Answers the line, or nil when the thread is gone.
  The same search again within a minute is its line: asked again whole
  (`paged?` false), the line says what it found this time; a later page
  of it (`paged?`), the most any page found.
  """
  @spec record(Scope.t(), integer(), Agent.t(), Rules.place(), String.t(), non_neg_integer(), boolean()) ::
          map() | nil
  def record(scope, thread_id, %Agent{kind: kind, id: agent_id}, place, q, found, paged? \\ false) do
    {:ok, id} =
      Repo.transaction(fn ->
        # One writer a thread: the count kept is exact.
        Repo.query!("SELECT pg_advisory_xact_lock($1)", [
          :erlang.phash2({:aveline_agent_searches, scope.workspace_id, thread_id})
        ])

        # The same search again within a minute (a search read a page at
        # a time, or asked again), when it is the thread's last line:
        # that line.
        again =
          Store.run!(
            scope,
            "UPDATE agent_searches s SET found = CASE WHEN $8 THEN greatest(s.found, $6) ELSE $6 END WHERE s.workspace_id = $W AND s.thread_id = $1 " <>
              "AND s.actor_kind = $2 AND s.actor_agent = $3 AND s.q = $4 AND s.place = $5 " <>
              "AND s.inserted_at > #{@now} - make_interval(secs => $7::int) " <>
              "AND s.id = (SELECT max(x.id) FROM agent_searches x WHERE x.workspace_id = $W AND x.thread_id = $1) " <>
              "AND s.after_message = (SELECT coalesce(max(m.id), 0) FROM messages m WHERE m.workspace_id = $W " <>
              "AND m.thread_id = $1) RETURNING s.id",
            [thread_id, kind, agent_id, q, Atom.to_string(place), found, Rules.again_s(), paged?]
          ).rows

        inserted =
          if again != [],
            do: again,
            else: insert(scope, thread_id, kind, agent_id, q, place, found)

        case inserted do
          [[id]] -> id
          [] -> nil
        end
      end)

    id && line(scope, id)
  end

  defp insert(scope, thread_id, kind, agent_id, q, place, found) do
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

    inserted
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
