defmodule Aveline.Chat.Limiter do
  @moduledoc """
  The counters behind the chat's rate limits (lifted from the Workshop's
  `Workshop.Limiter`; docs/api.md, "Budgets"). Every chat bucket names its caller (an account, the
  agent's address, the agent's token) and lives in one ETS table on each
  node, `{key, window_start, count, window_s}`, its window starting at its
  first use: best effort, per node and per boot. The budgets that must
  hold across the cluster (a day's messages and bytes, the store's 2 GB)
  are not here: they are counted in Postgres with the write
  (`Aveline.Chat.Store.Messages.post_budgeted/3`).

  A bucket is `{key, limit, window_s}`. `allow/1` reserves one use from
  every bucket at once, or none: a refused caller spends nothing.

  **Unavailable.** A limiter that is not answering must not turn a request
  into a 500: every chat bucket fails open (the request goes on). The
  limits are a brake, not a lock; the token, the role and the budgets in
  Postgres still hold.
  """

  use GenServer
  require Logger

  @table __MODULE__
  @call_timeout 250

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc """
  Reserve one use from every `{key, limit, window_s}` bucket: `:ok`, or
  `{:refused, key, retry_after_s}` naming the full bucket that frees up
  last and how long until it does.
  """
  @spec allow([{String.t(), pos_integer(), pos_integer()}]) :: :ok | {:refused, String.t(), pos_integer()}
  def allow(buckets) when is_list(buckets) do
    GenServer.call(__MODULE__, {:allow, buckets}, @call_timeout)
  rescue
    _ -> :ok
  catch
    :exit, _ -> :ok
  end

  @doc "How many uses of a bucket are taken in its live window, on this node."
  @spec used({String.t(), pos_integer(), pos_integer()}) :: non_neg_integer()
  def used({key, _limit, window_s}) do
    now = System.system_time(:second)

    case :ets.lookup(@table, key) do
      [{^key, started, count, _}] when now - started < window_s -> count
      _ -> 0
    end
  rescue
    ArgumentError -> 0
  end

  @doc "Forget every count on this node. Tests only."
  @spec reset() :: :ok
  def reset, do: GenServer.call(__MODULE__, :reset)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:set, :protected, :named_table, read_concurrency: true])
    schedule_sweep()
    {:ok, %{}}
  end

  @impl true
  def handle_call(:reset, _from, state) do
    :ets.delete_all_objects(@table)
    {:reply, :ok, state}
  end

  def handle_call({:allow, buckets}, _from, state) do
    now = System.system_time(:second)
    buckets = Enum.map(buckets, &bucket(&1, now))

    if Enum.all?(buckets, fn {_key, _started, limit, _window_s, count} -> count < limit end) do
      Enum.each(buckets, fn {key, started, _limit, window_s, count} ->
        :ets.insert(@table, {key, started, count + 1, window_s})
      end)

      {:reply, :ok, state}
    else
      full = Enum.filter(buckets, fn {_key, _started, limit, _w, count} -> count >= limit end)
      log_limited(full)

      {key, started, _limit, window_s, _count} =
        Enum.max_by(full, fn {_key, started, _limit, window_s, _count} -> started + window_s end)

      {:reply, {:refused, key, max(started + window_s - now, 1)}, state}
    end
  end

  @impl true
  def handle_info(:sweep, state) do
    now = System.system_time(:second)

    :ets.foldl(
      fn
        {key, started, _count, window_s}, :ok when now - started >= window_s ->
          :ets.delete(@table, key)
          :ok

        _, :ok ->
          :ok
      end,
      :ok,
      @table
    )

    schedule_sweep()
    {:noreply, state}
  end

  defp schedule_sweep, do: Process.send_after(self(), :sweep, :timer.hours(1))

  defp bucket({key, limit, window_s}, now)
       when is_binary(key) and is_integer(limit) and limit > 0 and is_integer(window_s) and
              window_s > 0 do
    {started, count} =
      case :ets.lookup(@table, key) do
        [{^key, started, count, _}] when now - started < window_s -> {started, count}
        _ -> {now, 0}
      end

    {key, started, limit, window_s, count}
  end

  # A refusal is logged once per policy per window, naming the policy only:
  # the rest of a key is an account id or an address's opaque hash.
  defp log_limited(full) do
    full
    |> Enum.group_by(fn {key, _, _, _, _} -> policy(key) end)
    |> Enum.each(fn {policy, exhausted} ->
      {_key, started, _limit, window_s, _count} =
        Enum.min_by(exhausted, fn {_key, started, _, _, _} -> started end)

      marker = {:limit_log, policy, started, window_s}

      if :ets.insert_new(@table, {marker, started, 1, window_s}) do
        Logger.warning("chat limited: #{policy}")
      end
    end)
  end

  defp policy(key), do: key |> String.split(":") |> hd()
end
