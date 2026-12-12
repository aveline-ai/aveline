defmodule Aveline.Queries.Runs do
  @moduledoc """
  The node's runs of saved queries (lifted from the Workshop's
  `Workshop.Queries.Runs`; docs/queries.md): a cache, single flight, a cap
  on runs at once, and a hard stop. It also owns the table the guard
  keeps its answers in (`Aveline.Queries.Guard`).

    * **Cached** per workspace, query version and connection version: a
      result for 60 s, an error for 10 s.
      A fresh run (Run again) skips the cache and replaces what it held.
    * **Single flight**: a run asked for while the same version is already
      running waits for that run's answer; it never starts a second one.
    * **At most `Aveline.Queries.Rules.concurrency/0` runs at once** on
      this node (2), each its own connection, and at most
      `workspace_concurrency/0` (1) for one workspace, so no workspace holds
      every slot: past either the answer is `:busy` at once, never a wait.
      A connection's test (`Aveline.Queries.test_connection_json/3`) takes
      a slot like a run (its key `{workspace, :test, ...}`), and is never
      cached.
    * **A budget a caller**, counted only for runs that really run (an
      answer from the cache or from another caller's run costs nothing):
      `Aveline.Queries.Rules.runs_per_minute/0` runs and
      `Aveline.Queries.Rules.run_ms_per_minute/0` of running time a minute.
    * **A hard stop**: each run is a task under `Aveline.TaskSupervisor`;
      if it has not answered 2 s after its statement timeout, it is killed
      (its connection, linked to it, dies with it, and Postgres ends the
      backend's work) and every waiter is told it ran too long.
  """
  use GenServer

  alias Aveline.Queries.Rules, as: Queries

  @cache_max 64

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  The answer for `key` (`{workspace id, connection id, connection
  version, query base id, query version}`), running `job` (a function the
  run's task calls) when nothing fresh is cached: `{:ok, result, at_ms}`,
  `{:error, sentence, at_ms}`, `{:off, sentence}`, `:busy` or `:limited`.
  """
  @spec run(term(), (-> term()), boolean(), String.t()) :: term()
  def run(key, job, fresh?, caller) do
    GenServer.call(__MODULE__, {:run, key, job, fresh?, caller}, kill_after() + 10_000)
  end

  @doc "Forget every cached answer (the tests)."
  @spec clear() :: :ok
  def clear, do: GenServer.call(__MODULE__, :clear)

  @doc "How many runs are in flight now."
  @spec running() :: non_neg_integer()
  def running, do: GenServer.call(__MODULE__, :running)

  # The statement timeout, the dial (5 s) and a margin.
  defp kill_after, do: Queries.timeout_ms() + 7_000

  @impl true
  def init(_) do
    :ets.new(Aveline.Queries.Guard.table(), [:set, :public, :named_table, read_concurrency: true])
    {:ok, %{cache: %{}, flights: %{}, spent: %{}}}
  end

  @impl true
  def handle_call(:clear, _from, state), do: {:reply, :ok, %{state | cache: %{}, spent: %{}}}
  def handle_call(:running, _from, state), do: {:reply, map_size(state.flights), state}

  def handle_call({:run, key, job, fresh?, caller}, from, state) do
    now = now()
    {runs, ms} = spent(state, caller, now)

    cond do
      Map.has_key?(state.flights, key) ->
        {:noreply, update_in(state.flights[key].waiters, &[from | &1])}

      not fresh? and fresh_cached?(state, key, now) ->
        {:reply, state.cache[key].answer, state}

      map_size(state.flights) >= Queries.concurrency() ->
        {:reply, :busy, state}

      in_flight(state, key) >= Queries.workspace_concurrency() ->
        {:reply, :busy, state}

      runs >= Queries.runs_per_minute() or ms >= Queries.run_ms_per_minute() ->
        {:reply, :limited, state}

      true ->
        task = Task.Supervisor.async_nolink(Aveline.TaskSupervisor, job)
        timer = Process.send_after(self(), {:too_long, key, task.ref}, kill_after())
        flight = %{task: task, timer: timer, waiters: [from], caller: caller, started: now}
        state = %{state | spent: Map.put(state.spent, caller, {minute(now), runs + 1, ms})}
        {:noreply, put_in(state.flights[key], flight)}
    end
  end

  @impl true
  def handle_info({ref, outcome}, state) when is_reference(ref) do
    case flight_of(state, ref) do
      {key, flight} ->
        Process.demonitor(ref, [:flush])
        Process.cancel_timer(flight.timer)
        {:noreply, land(state, key, flight, outcome)}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info({:DOWN, ref, :process, _, reason}, state) do
    case flight_of(state, ref) do
      {key, flight} ->
        Process.cancel_timer(flight.timer)
        # Killed by its heap limit (Queries.max_heap/0): what came was too large.
        sentence = if reason == :killed, do: Queries.too_large(), else: "The query could not be run."
        {:noreply, land(state, key, flight, {:error, sentence})}

      nil ->
        {:noreply, state}
    end
  end

  def handle_info({:too_long, key, ref}, state) do
    case state.flights[key] do
      %{task: %{ref: ^ref, pid: pid}} = flight ->
        Process.demonitor(ref, [:flush])
        Process.exit(pid, :kill)

        {:noreply,
         land(
           state,
           key,
           flight,
           {:error, "The query ran past #{Queries.timeout_ms()} ms and was stopped."}
         )}

      _ ->
        {:noreply, state}
    end
  end

  def handle_info(_, state), do: {:noreply, state}

  defp land(state, key, flight, outcome) do
    at = now()
    state = charge(state, flight, at)

    {answer, ttl} =
      case outcome do
        {:ok, result} -> {{:ok, result, at}, Queries.ok_ttl_ms()}
        {:error, sentence} -> {{:error, sentence, at}, Queries.error_ttl_ms()}
        # Off: never kept (the check itself is kept, per repo).
        {:off, sentence} -> {{:off, sentence}, 0}
      end

    Enum.each(flight.waiters, &GenServer.reply(&1, answer))

    # A connection's test (`{workspace, :test, ...}`) shares the slots and
    # is never kept: each is asked for now.
    cache =
      state.cache
      |> Map.reject(fn {_, entry} -> entry.until < at end)
      |> then(fn cache -> if test?(key), do: cache, else: Map.put(cache, key, %{answer: answer, until: at + ttl}) end)
      |> trim()

    %{state | cache: cache, flights: Map.delete(state.flights, key)}
  end

  # The minute's runs and running time of a caller.
  defp spent(state, caller, now) do
    case state.spent[caller] do
      {m, runs, ms} -> if m == minute(now), do: {runs, ms}, else: {0, 0}
      nil -> {0, 0}
    end
  end

  defp charge(state, %{caller: caller, started: started}, at) do
    {runs, ms} = spent(state, caller, at)

    %{
      state
      | spent: Map.put(state.spent, caller, {minute(at), max(runs, 1), ms + (at - started)})
    }
  end

  defp minute(ms), do: div(ms, 60_000)

  defp trim(cache) when map_size(cache) <= @cache_max, do: cache

  defp trim(cache) do
    cache
    |> Enum.sort_by(fn {_, e} -> e.until end, :desc)
    |> Enum.take(@cache_max)
    |> Map.new()
  end

  defp fresh_cached?(state, key, now) do
    case state.cache[key] do
      %{until: until} -> until >= now
      nil -> false
    end
  end

  defp test?(key), do: is_tuple(key) and tuple_size(key) > 1 and elem(key, 1) == :test

  # Runs in flight for the workspace a key names (its first element).
  defp in_flight(state, key) do
    Enum.count(state.flights, fn {k, _} -> workspace_of(k) == workspace_of(key) end)
  end

  defp workspace_of(key) when is_tuple(key) and tuple_size(key) > 0, do: elem(key, 0)
  defp workspace_of(key), do: key

  defp flight_of(state, ref) do
    Enum.find(state.flights, fn {_, f} -> f.task.ref == ref end)
  end

  defp now, do: System.system_time(:millisecond)
end
