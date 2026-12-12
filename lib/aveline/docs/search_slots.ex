defmodule Aveline.Docs.SearchSlots do
  @moduledoc """
  How many docs searches this node runs at once (lifted from the Workshop's `Workshop.Docs.SearchSlots`): at most `per_node/0`, so searches never take
  more than that many of the host's pool connections. A search past it
  waits briefly (`wait_ms/0`, asking again every `@step_ms`), then is
  refused (`:busy`, 429 `search_busy`).

  A slot is held by the request's process and given back when its search
  ends; if that process dies first, its monitor gives the slot back (the
  pattern of `Aveline.Chat.UploadSlots`).
  """
  use GenServer

  @per_node 2
  @wait_ms 500
  @step_ms 25

  @spec per_node() :: pos_integer()
  def per_node, do: @per_node
  @spec wait_ms() :: pos_integer()
  def wait_ms, do: @wait_ms

  @spec start_link(term()) :: GenServer.on_start()
  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "Take a slot, waiting up to `wait_ms/0`: `{:ok, ref}` or `:busy`."
  @spec acquire() :: {:ok, reference()} | :busy
  def acquire, do: acquire(System.monotonic_time(:millisecond) + @wait_ms)

  defp acquire(deadline) do
    case GenServer.call(__MODULE__, {:acquire, self()}) do
      {:ok, ref} ->
        {:ok, ref}

      :busy ->
        if System.monotonic_time(:millisecond) + @step_ms > deadline do
          :busy
        else
          Process.sleep(@step_ms)
          acquire(deadline)
        end
    end
  end

  @doc "Give a slot back (once; a second time does nothing)."
  @spec release(reference()) :: :ok
  def release(ref), do: GenServer.call(__MODULE__, {:release, ref})

  @doc "How many are held now."
  @spec held() :: non_neg_integer()
  def held, do: GenServer.call(__MODULE__, :held)

  @impl true
  def init(:ok), do: {:ok, %{}}

  @impl true
  def handle_call({:acquire, pid}, _from, slots) do
    if map_size(slots) >= @per_node do
      {:reply, :busy, slots}
    else
      ref = Process.monitor(pid)
      {:reply, {:ok, ref}, Map.put(slots, ref, pid)}
    end
  end

  def handle_call({:release, ref}, _from, slots), do: {:reply, :ok, drop(slots, ref)}
  def handle_call(:held, _from, slots), do: {:reply, map_size(slots), slots}

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, slots), do: {:noreply, drop(slots, ref)}

  defp drop(slots, ref) do
    Process.demonitor(ref, [:flush])
    Map.delete(slots, ref)
  end
end
