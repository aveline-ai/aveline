defmodule Aveline.Chat.UploadSlots do
  @moduledoc """
  How many chat uploads this node reads at once (lifted from the
  Workshop's `Workshop.UploadSlots`; docs/api.md, "Memory"): an upload is up to 25 MB parsed to disk and then read into
  memory, so a few accounts posting many at once could run a machine out
  of memory. At most `per_node/0` on the node, and `per_account/0` for each
  name an upload is held under: the account behind it (a person; for an
  agent's key, whoever minted it) and, for an agent, its key
  (`AvelineWeb.Plugs.ChatUploads`). So no one account, with all the keys
  it minted in whatever workspaces, can take more than half of the
  node's. Past either, the request is refused before its body is read.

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

  @doc """
  Take a slot held under `holders` (one name, or a list of them): `{:ok,
  ref}`, or `{:busy, :account}` when any of the names holds its most
  already, `{:busy, :node}` when the node does.
  """
  @spec acquire(term() | [term()]) :: {:ok, reference()} | {:busy, :account | :node}
  def acquire(holders), do: GenServer.call(__MODULE__, {:acquire, holders |> List.wrap() |> Enum.uniq(), self()})

  @doc "Give a slot back (once; a second time does nothing)."
  @spec release(reference()) :: :ok
  def release(ref), do: GenServer.cast(__MODULE__, {:release, ref})

  @doc "How many are in flight: `{node, by_holder}`."
  @spec held() :: {non_neg_integer(), map()}
  def held, do: GenServer.call(__MODULE__, :held)

  @impl true
  def init(:ok), do: {:ok, %{slots: %{}}}

  @impl true
  def handle_call({:acquire, holders, pid}, _from, state) do
    held = state.slots |> Enum.flat_map(fn {_, {names, _}} -> names end) |> Enum.frequencies()

    cond do
      Enum.any?(holders, &(Map.get(held, &1, 0) >= @per_account)) ->
        {:reply, {:busy, :account}, state}

      map_size(state.slots) >= @per_node ->
        {:reply, {:busy, :node}, state}

      true ->
        ref = Process.monitor(pid)
        {:reply, {:ok, ref}, %{state | slots: Map.put(state.slots, ref, {holders, pid})}}
    end
  end

  def handle_call(:held, _from, state) do
    by_holder = state.slots |> Enum.flat_map(fn {_, {names, _}} -> names end) |> Enum.frequencies()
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
