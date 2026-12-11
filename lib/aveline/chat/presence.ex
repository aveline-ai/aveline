defmodule Aveline.Chat.Presence do
  @moduledoc """
  Whether an agent's loop is checking in (lifted from the Workshop's
  `Workshop.Presence`). Each inbox poll calls `seen/4` with the agent's
  workspace and key (`deployer` or `builder:<id>`); the moment is written
  to `presence` at most every `write_every_s/0` seconds per workspace and
  key on this node (an ETS table remembers the last write), so a long poll
  every ~25 s costs one small write at most. Who is online is
  `Aveline.Chat.Rules.online?/2`.

  Like the limiter, this is a brake on writes, not a record: a node that
  restarts writes again at the next poll. A presence write that fails is
  dropped (it never fails a poll).
  """

  use GenServer
  require Logger

  alias Aveline.Agents.Agent

  @table __MODULE__
  @write_every_s 20

  @doc "The fewest seconds between two writes of one agent's moment on a node."
  @spec write_every_s() :: pos_integer()
  def write_every_s, do: @write_every_s

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:set, :public, :named_table, write_concurrency: true])
    {:ok, %{}}
  end

  @doc "The key an agent's moment is kept under."
  @spec key(Agent.t()) :: String.t()
  def key(%Agent{kind: "builder", id: id}), do: "builder:" <> Integer.to_string(id)
  def key(%Agent{}), do: "deployer"

  @doc """
  The agent checked in at `now_s`: written through `write` (the store's
  `put_seen/2`, given the key) unless this node wrote its moment less than
  `write_every_s/0` ago.
  """
  @spec seen(Agent.t(), (String.t() -> :ok), integer()) :: :ok
  def seen(%Agent{workspace_id: workspace_id} = agent, write, now_s) do
    k = key(agent)

    due? =
      try do
        case :ets.lookup(@table, {workspace_id, k}) do
          [{_, last}] when now_s - last < @write_every_s -> false
          _ -> :ets.insert(@table, {{workspace_id, k}, now_s})
        end
      rescue
        ArgumentError -> true
      end

    if due? do
      try do
        write.(k)
      rescue
        e -> Logger.warning("agent presence not written: #{Exception.message(e)}")
      end
    end

    :ok
  end

  @doc "Forget every moment this node wrote. Tests only."
  @spec reset() :: :ok
  def reset do
    :ets.delete_all_objects(@table)
    :ok
  rescue
    ArgumentError -> :ok
  end
end
