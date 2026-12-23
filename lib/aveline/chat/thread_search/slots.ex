defmodule Aveline.Chat.ThreadSearch.Slots do
  @moduledoc """
  How many searches of the threads this node runs at once (docs/api.md,
  "Finding threads"): at most `per_workspace/0` in one workspace and
  `per_node/0` in all, so they never take more than that many of the
  pool's connections. They are its own, apart from the docs search's
  (`Aveline.Docs.SearchSlots`): a slow search of the threads cannot make
  a docs search wait, nor a docs search this one; and one workspace's
  searches cannot hold every slot, so another workspace's still run.

  A search past either waits briefly (`wait_ms/0`, asking again every
  `@step_ms`), then is refused (`:busy`, 429 `search_busy`). A slot is
  held by the process that took it; if that process dies first, however
  it dies, its monitor gives the slot back.
  """
  use GenServer

  alias Aveline.Chat.Scope

  @per_workspace 2
  @per_node 6
  @wait_ms 500
  @step_ms 25

  @spec per_workspace() :: pos_integer()
  def per_workspace, do: @per_workspace
  @spec per_node() :: pos_integer()
  def per_node, do: @per_node
  @spec wait_ms() :: pos_integer()
  def wait_ms, do: @wait_ms

  @spec start_link(term()) :: GenServer.on_start()
  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc """
  Runs `fun` as a search runs (`Aveline.Docs.Search.bounded/2`: one
  transaction, the statement timeout, never a 500), holding one of this
  workspace's slots.
  """
  @spec bounded(Scope.t(), (-> term())) :: {:ok, term()} | {:error, :busy | :slow | :unreadable}
  def bounded(%Scope{workspace_id: workspace_id}, fun) do
    Aveline.Docs.Search.bounded(fun, %{acquire: fn -> acquire(workspace_id) end, release: &release/1})
  end

  @doc "Take a slot for a workspace, waiting up to `wait_ms/0`: `{:ok, ref}` or `:busy`."
  @spec acquire(String.t()) :: {:ok, reference()} | :busy
  def acquire(workspace_id), do: acquire(workspace_id, System.monotonic_time(:millisecond) + @wait_ms)

  defp acquire(workspace_id, deadline) do
    case GenServer.call(__MODULE__, {:acquire, workspace_id, self()}) do
      {:ok, ref} ->
        {:ok, ref}

      :busy ->
        if System.monotonic_time(:millisecond) + @step_ms > deadline do
          :busy
        else
          Process.sleep(@step_ms)
          acquire(workspace_id, deadline)
        end
    end
  end

  @doc "Give a slot back (once; a second time does nothing)."
  @spec release(reference()) :: :ok
  def release(ref), do: GenServer.call(__MODULE__, {:release, ref})

  @doc "How many are held now, in all."
  @spec held() :: non_neg_integer()
  def held, do: GenServer.call(__MODULE__, :held)

  @doc """
  Pure: whether a workspace holding `mine` of the `all` held may take
  one more.
  """
  @spec free?(non_neg_integer(), non_neg_integer()) :: boolean()
  def free?(mine, all), do: mine < @per_workspace and all < @per_node

  @impl true
  def init(:ok), do: {:ok, %{}}

  @impl true
  def handle_call({:acquire, workspace_id, pid}, _from, held) do
    mine = Enum.count(held, fn {_ref, w} -> w == workspace_id end)

    if free?(mine, map_size(held)) do
      ref = Process.monitor(pid)
      {:reply, {:ok, ref}, Map.put(held, ref, workspace_id)}
    else
      {:reply, :busy, held}
    end
  end

  def handle_call({:release, ref}, _from, held), do: {:reply, :ok, drop(held, ref)}
  def handle_call(:held, _from, held), do: {:reply, map_size(held), held}

  @impl true
  def handle_info({:DOWN, ref, :process, _, _}, held), do: {:noreply, drop(held, ref)}

  defp drop(held, ref) do
    Process.demonitor(ref, [:flush])
    Map.delete(held, ref)
  end
end
