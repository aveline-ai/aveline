defmodule Aveline.Chat.UploadSlots do
  @moduledoc """
  How many chat uploads this node reads at once (lifted from the
  Workshop's `Workshop.UploadSlots`; docs/api.md, "Memory"): an upload is up to 25 MB parsed to disk and then read into
  memory, so a few accounts posting many at once could run a machine out
  of memory. At most `per_account/0` uploads in flight per account (an agent is one
  account, `"agent:<id>"`) and `per_node/0` on the node;
  past either, the request is refused before its body is read
  (`AvelineWeb.Plugs.ChatUploads`).

  Per node, on purpose: memory is per node, and so is this count. A slot
  is held by the request's process and given back when its answer is
  sent; if that process dies first, its monitor gives the slot back.
  """
  use GenServer

  @per_account 2
  @per_node 4

  @spec per_account() :: pos_integer()
  def per_account, do: @per_account
  @spec per_node() :: pos_integer()
  def per_node, do: @per_node

  @spec start_link(term()) :: GenServer.on_start()
  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Take a slot for `holder`: `{:ok, ref}` or `{:busy, :account | :node}`."
  @spec acquire(term()) :: {:ok, reference()} | {:busy, :account | :node}
  def acquire(holder), do: GenServer.call(__MODULE__, {:acquire, holder, self()})

  @doc "Give a slot back (once; a second time does nothing)."
  @spec release(reference()) :: :ok
  def release(ref), do: GenServer.cast(__MODULE__, {:release, ref})

  @doc "How many are in flight: `{node, by_holder}`."
  @spec held() :: {non_neg_integer(), map()}
  def held, do: GenServer.call(__MODULE__, :held)

  @impl true
  def init(:ok), do: {:ok, %{slots: %{}}}

  @impl true
  def handle_call({:acquire, holder, pid}, _from, state) do
    mine = Enum.count(state.slots, fn {_, {h, _}} -> h == holder end)

    cond do
      mine >= @per_account ->
        {:reply, {:busy, :account}, state}

      map_size(state.slots) >= @per_node ->
        {:reply, {:busy, :node}, state}

      true ->
        ref = Process.monitor(pid)
        {:reply, {:ok, ref}, %{state | slots: Map.put(state.slots, ref, {holder, pid})}}
    end
  end

  def handle_call(:held, _from, state) do
    by_holder = Enum.frequencies(Enum.map(state.slots, fn {_, {h, _}} -> h end))
    {:reply, {map_size(state.slots), by_holder}, state}
  end

  @impl true
  def handle_cast({:release, ref}, state), do: {:noreply, drop(state, ref)}

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, state), do: {:noreply, drop(state, ref)}

  defp drop(state, ref) do
    Process.demonitor(ref, [:flush])
    %{state | slots: Map.delete(state.slots, ref)}
  end
end
