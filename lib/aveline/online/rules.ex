defmodule Aveline.Online.Rules do
  @moduledoc """
  Pure: data in, data out. Who is online (docs/api.md, "Who is online"):
  an account with Aveline open and used. Every time is in milliseconds, of
  one clock that only goes forward, and is given.

  An open page is **looked at** (it is visible), or was last looked at some
  time ago. An account is online while any page of theirs is looked at, for
  `idle_ms/0` after one that is still open last was, and for `grace_ms/0`
  after one that counted went: a reload or a socket that drops does not make
  them blink.

  What was **told** is what the open pages believe. It is kept apart from
  what is so: a page that has just come is given the first, and every line
  after it is a change to that (`tell/2`).

  Whoever is told to be online stays so for `grace_ms/0` at least
  (`held`), whatever their pages say: nobody can make a dot blink for a
  whole workspace.

  **Settling.** A server that has just begun knows nobody's page yet. For
  `settle_ms/0` it tells who has come and says of nobody that they are away,
  so a deploy turns nobody's dot off and on; then it tells the whole of it.
  """

  @enforce_keys [:settled_at]
  defstruct settled_at: 0, settled?: false, pages: %{}, left: %{}, held: %{}, told: MapSet.new(), asked: MapSet.new()

  @typedoc "An account's id, a workspace's, and whatever names one open page (its channel's process)."
  @type account :: String.t()
  @type workspace :: String.t()
  @type page :: term()

  @typedoc "Looked at now, or when it last was (nil: not yet, a tab opened behind another)."
  @type seen :: :looking | integer() | nil

  @type t :: %__MODULE__{
          settled_at: integer(),
          settled?: boolean(),
          pages: %{page() => {account(), seen()}},
          left: %{account() => integer()},
          held: %{account() => integer()},
          told: MapSet.t(account()),
          asked: MapSet.t(workspace())
        }

  @typedoc """
  What to tell: who came, who went; with `whole?`, that `on` is all there
  are. `about` is whose workspaces to tell, `asked` the workspaces to tell
  the whole of it whatever changed.
  """
  @type change :: %{
          on: MapSet.t(account()),
          off: MapSet.t(account()),
          whole?: boolean(),
          about: MapSet.t(account()),
          asked: MapSet.t(workspace())
        }

  @typedoc "One workspace's line: ids of its own people alone."
  @type line :: %{on: [account()], off: [account()], whole: boolean()}

  @doc "How long one still counts after they last looked at a page that is still open."
  @spec idle_ms() :: pos_integer()
  def idle_ms, do: 600_000

  @doc "How long after their last page went."
  @spec grace_ms() :: pos_integer()
  def grace_ms, do: 30_000

  @doc """
  How long a server that has just begun waits for the pages to come back:
  longer than the minute after which each open page's channel says it again.
  """
  @spec settle_ms() :: pos_integer()
  def settle_ms, do: 75_000

  @doc "How long a change is gathered with those that follow it."
  @spec gather_ms() :: pos_integer()
  def gather_ms, do: 2_000

  @spec start(integer()) :: t()
  def start(now), do: %__MODULE__{settled_at: now + settle_ms()}

  @doc """
  What a page sent up (`here`), read: `{looking: true}`, or `{looking:
  false, ago}`, `ago` in milliseconds or null. Anything else is nothing.
  """
  @spec parse(term()) :: {:ok, :looking | {:ago, non_neg_integer()} | nil} | :error
  def parse(%{"looking" => true}), do: {:ok, :looking}
  def parse(%{"looking" => false, "ago" => nil}), do: {:ok, nil}
  def parse(%{"looking" => false, "ago" => ago}) when is_integer(ago) and ago >= 0, do: {:ok, {:ago, ago}}
  def parse(_other), do: :error

  @doc """
  A page's moment, from the one before and what it says now. What it says
  never takes back what was known: one that was looked at until now was
  looked at now.
  """
  @spec heard(seen(), :looking | {:ago, non_neg_integer()} | nil, integer()) :: seen()
  def heard(_before, :looking, _now), do: :looking
  def heard(:looking, _said, now), do: now
  def heard(before, nil, _now), do: before
  def heard(nil, {:ago, ago}, now), do: now - ago
  def heard(before, {:ago, ago}, now), do: max(before, now - ago)

  @doc "An open page, and its moment."
  @spec here(t(), page(), account(), seen()) :: t()
  def here(state, page, account, seen), do: %{state | pages: Map.put(state.pages, page, {account, seen})}

  @doc "A page is gone: closed, its socket dropped, or its session over."
  @spec gone(t(), page(), integer()) :: t()
  def gone(state, page, now) do
    case Map.pop(state.pages, page) do
      {nil, _} ->
        state

      {{account, seen}, pages} ->
        # No longer than it would have counted open.
        until = min(until(seen, now), now + grace_ms())
        left = if until > now, do: Map.update(state.left, account, until, &max(&1, until)), else: state.left
        %{state | pages: pages, left: left}
    end
  end

  defp until(:looking, now), do: now + idle_ms()
  defp until(nil, now), do: now
  defp until(at, _now), do: at + idle_ms()

  @doc "A workspace has someone new: it is told the whole of it next."
  @spec ask(t(), workspace()) :: t()
  def ask(state, workspace), do: %{state | asked: MapSet.put(state.asked, workspace)}

  @doc "Everyone online."
  @spec everyone(t(), integer()) :: MapSet.t(account())
  def everyone(state, now) do
    open = for {_page, {account, seen}} <- state.pages, until(seen, now) > now, do: account
    left = for {account, until} <- Enum.concat(state.left, state.held), until > now, do: account
    MapSet.new(open ++ left)
  end

  @doc "What is to be told now (nil: nothing), and the state once it has been."
  @spec tell(t(), integer()) :: {change() | nil, t()}
  def tell(state, now) do
    on = everyone(state, now)
    came = MapSet.difference(on, state.told)
    held = Map.merge(running(state.held, now), Map.new(came, &{&1, now + grace_ms()}))
    next = %{state | left: running(state.left, now), held: held, asked: MapSet.new()}

    cond do
      now < state.settled_at ->
        change(came, MapSet.new(), state.asked, %{next | told: MapSet.union(state.told, on)})

      not state.settled? ->
        about = state.pages |> MapSet.new(fn {_page, {account, _}} -> account end) |> MapSet.union(on)

        {%{on: on, off: MapSet.new(), whole?: true, about: about, asked: state.asked},
         %{next | told: on, settled?: true}}

      true ->
        change(came, MapSet.difference(state.told, on), state.asked, %{next | told: on})
    end
  end

  defp running(untils, now), do: Map.filter(untils, fn {_account, until} -> until > now end)

  defp change(came, went, asked, next) do
    about = MapSet.union(came, went)

    if Enum.empty?(about) and Enum.empty?(asked),
      do: {nil, next},
      else: {%{on: came, off: went, whole?: false, about: about, asked: asked}, next}
  end

  @doc "When somebody next stops counting, or the settling ends, if nothing is heard before: the moment to look again."
  @spec next(t(), integer()) :: integer() | nil
  def next(state, now) do
    ends = for {_page, {_account, at}} <- state.pages, is_integer(at), do: at + idle_ms()
    settles = if state.settled?, do: [], else: [state.settled_at]

    (ends ++ Map.values(state.left) ++ Map.values(state.held))
    |> Enum.filter(&(&1 > now))
    |> Enum.concat(settles)
    |> Enum.min(fn -> nil end)
  end

  @doc """
  What each workspace is told of a change, by who is in it (`members`,
  `{workspace, account}`): its own people and no one else. One asked for is
  left to `whole/3`; one with nothing to hear is not named.
  """
  @spec lines(change(), [{workspace(), account()}]) :: [{workspace(), line()}]
  def lines(change, members) do
    for {workspace, people} <- members |> Enum.group_by(&elem(&1, 0), &elem(&1, 1)) |> Enum.sort(),
        workspace not in change.asked,
        line = %{on: among(people, change.on), off: among(people, change.off), whole: change.whole?},
        line.whole or line.on != [] or line.off != [],
        do: {workspace, line}
  end

  @doc "All a page of a workspace is told as it comes: what was told of those in it. Not `whole` while settling."
  @spec whole(MapSet.t(account()), boolean(), [account()]) :: line()
  def whole(told, settled?, people), do: %{on: among(people, told), off: [], whole: settled?}

  defp among(people, some), do: people |> Enum.filter(&MapSet.member?(some, &1)) |> Enum.sort()
end
