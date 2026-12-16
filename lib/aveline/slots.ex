defmodule Aveline.Slots do
  @moduledoc """
  How many of one kind of work this node does at once: at most `limit`
  under a name, each started in `Aveline.Application` (docs searches,
  `Aveline.Docs.SearchSlots`; counts of every workspace's news,
  `Aveline.Chat.News`), so that kind never takes more than that many of
  the pool's connections.

  A slot is held by the process that took it and given back by it; if that
  process dies first, however it dies, its monitor gives the slot back.
  """
  use GenServer

  @spec start_link(name: atom(), limit: pos_integer()) :: GenServer.on_start()
  def start_link(name: name, limit: limit), do: GenServer.start_link(__MODULE__, limit, name: name)

  @spec child_spec(name: atom(), limit: pos_integer()) :: Supervisor.child_spec()
  def child_spec(opts), do: %{id: Keyword.fetch!(opts, :name), start: {__MODULE__, :start_link, [opts]}}

  @doc "Take a slot for the calling process: `{:ok, ref}`, or `:busy` at once."
  @spec acquire(atom()) :: {:ok, reference()} | :busy
  def acquire(name), do: GenServer.call(name, {:acquire, self()})

  @doc "Give a slot back (once; a second time does nothing)."
  @spec release(atom(), reference()) :: :ok
  def release(name, ref), do: GenServer.call(name, {:release, ref})

  @doc "How many are held now."
  @spec held(atom()) :: non_neg_integer()
  def held(name), do: GenServer.call(name, :held)

  @impl true
  def init(limit), do: {:ok, %{limit: limit, held: MapSet.new()}}

  @impl true
  def handle_call({:acquire, pid}, _from, state) do
    if MapSet.size(state.held) >= state.limit do
      {:reply, :busy, state}
    else
      ref = Process.monitor(pid)
      {:reply, {:ok, ref}, %{state | held: MapSet.put(state.held, ref)}}
    end
  end

  def handle_call({:release, ref}, _from, state), do: {:reply, :ok, drop(state, ref)}
  def handle_call(:held, _from, state), do: {:reply, MapSet.size(state.held), state}

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, state), do: {:noreply, drop(state, ref)}

  defp drop(state, ref) do
    Process.demonitor(ref, [:flush])
    %{state | held: MapSet.delete(state.held, ref)}
  end
end
