defmodule Aveline.Online do
  @moduledoc """
  Who is online, in this process and nowhere else: never in the database,
  never in a log, and no time of it is told to anybody. `Aveline.Online.Rules`
  (pure) decides; this holds its state, hears the pages
  (`AvelineWeb.MeChannel`: `here/2`, and by a monitor that they are gone) and
  tells the workspaces (`online` on the lobby), changes gathered, so fifty
  people coming back after a deploy are a line or two and not fifty. Not an
  agent's presence, which is `Aveline.Chat.Presence`.

  A page that comes is given what was told so far (`line/1`), read from a
  table written before the line that changes it is said: so whichever
  reaches it first, it ends with what is so.

  One machine: a node knows its own pages alone. With several, somebody
  would be online only for those on the machine they reached; the pages'
  moments would have to be shared (`Phoenix.Tracker` on the PubSub there
  is), and one node tell.
  """
  use GenServer
  require Logger

  alias Aveline.Chat.Scope
  alias Aveline.Online.{Rules, Store}
  alias Aveline.Workspaces.Live

  @table __MODULE__

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(_opts), do: GenServer.start_link(__MODULE__, [], name: __MODULE__)

  @doc "The calling process is an open page of this account, with its moment (`now/0`'s clock)."
  @spec here(Ecto.UUID.t(), Rules.seen()) :: :ok
  def here(account, seen), do: GenServer.cast(__MODULE__, {:here, self(), account, seen})

  @doc "Someone new is in a workspace: those there are told whether they are online."
  @spec joined(Ecto.UUID.t()) :: :ok
  def joined(workspace_id), do: GenServer.cast(__MODULE__, {:joined, workspace_id})

  @doc "What a page of the workspace is told as it comes."
  @spec line(Scope.t()) :: Rules.line()
  def line(%Scope{} = scope) do
    # The people first: the table is read last, so it is never older than
    # a line already said.
    people = Store.people(scope.workspace_id)
    {told, settled?} = told()
    Rules.whole(told, settled?, people)
  end

  defp told do
    [{:told, told, settled?}] = :ets.lookup(@table, :told)
    {told, settled?}
  rescue
    # Between a fall of the process and its return.
    _ -> {MapSet.new(), false}
  end

  @doc "The clock a page's moment is of."
  @spec now() :: integer()
  def now, do: System.monotonic_time(:millisecond)

  @impl true
  def init(_opts) do
    :ets.new(@table, [:set, :protected, :named_table, read_concurrency: true])
    {:ok, %{rules: Rules.start(now()), gathering: nil, waking: nil} |> kept() |> wake()}
  end

  @impl true
  def handle_cast({:here, page, account, seen}, %{rules: rules} = state) do
    case rules.pages do
      # Said again, each minute.
      %{^page => {^account, ^seen}} ->
        {:noreply, state}

      pages ->
        unless is_map_key(pages, page), do: Process.monitor(page)
        {:noreply, changed(state, Rules.here(rules, page, account, seen))}
    end
  end

  def handle_cast({:joined, workspace}, state), do: {:noreply, changed(state, Rules.ask(state.rules, workspace))}

  @impl true
  def handle_info({:DOWN, _ref, :process, page, _reason}, state),
    do: {:noreply, changed(state, Rules.gone(state.rules, page, now()))}

  def handle_info(:wake, state), do: {:noreply, gather(%{state | waking: nil})}

  def handle_info(:tell, state) do
    state = %{state | gathering: nil}
    {change, rules} = Rules.tell(state.rules, now())

    # One whose people cannot be read (the database away) is told with the next.
    case change && rows(change) do
      :error -> {:noreply, gather(state)}
      nil -> {:noreply, %{state | rules: rules} |> kept() |> wake()}
      rows -> {:noreply, %{state | rules: rules} |> kept() |> say(change, rows) |> wake()}
    end
  end

  def handle_info(_other, state), do: {:noreply, state}

  defp changed(state, rules), do: %{state | rules: rules} |> gather() |> wake()

  defp gather(%{gathering: nil} = state),
    do: %{state | gathering: Process.send_after(self(), :tell, Rules.gather_ms())}

  defp gather(state), do: state

  defp kept(state) do
    :ets.insert(@table, {:told, state.rules.told, state.rules.settled?})
    state
  end

  # The one timer, to the next moment that matters by itself.
  defp wake(state) do
    if state.waking, do: Process.cancel_timer(state.waking)
    now = now()
    next = Rules.next(state.rules, now)
    %{state | waking: next && Process.send_after(self(), :wake, max(next - now, 0))}
  end

  defp rows(change) do
    asked = for workspace <- change.asked, do: {workspace, Store.people(workspace)}
    {Store.places(MapSet.to_list(change.about)), asked}
  rescue
    error ->
      Logger.warning("who is online was not told: #{inspect(error.__struct__)}")
      :error
  end

  defp say(state, change, {members, asked}) do
    for {workspace, line} <- Rules.lines(change, members), do: Live.tell_online(workspace, line)

    for {workspace, people} <- asked,
        do: Live.tell_online(workspace, Rules.whole(state.rules.told, state.rules.settled?, people))

    state
  end
end
