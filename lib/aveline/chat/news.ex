defmodule Aveline.Chat.News do
  @moduledoc """
  What a person has to read in each of their workspaces: `GET
  /papi/me/news` (docs/api.md, "News in your workspaces"), the switcher's
  badges. A workspace's number is its bell's (`Aveline.Chat.People.bell_unread/2`,
  the one definition), for the workspaces the person is in as it is asked.

  Every one of them is in the answer, so one that is not there is one the
  person is not in; `unread` is nil for one that could not be counted.

  What it may cost is bounded: one workspace after the other, so one of
  the pool's connections at a time; at most 500 ms a statement, no
  workspace begun past 2000 ms, twenty asks an account a minute
  (`Aveline.Chat.Bell.Rules`), and two asks counting at once on a node
  (`Aveline.Slots`): one more waits for nothing and has nil for all. Who
  is counted first takes turns, so none goes uncounted for good.
  """

  require Logger

  alias Aveline.Accounts.Reader
  alias Aveline.Chat.Bell.Rules
  alias Aveline.Chat.{People, Scope}
  alias Aveline.{Repo, Slots}
  alias Aveline.Workspaces.Place

  # A statement's most, and when no other workspace is begun.
  @each_ms 500
  @all_ms 2_000

  @at_once 2
  @slots Aveline.Chat.NewsSlots

  @type count :: %{slug: String.t(), unread: non_neg_integer() | nil}

  @doc "The process that says how many asks count at once (`Aveline.Application`)."
  @spec slots() :: {module(), keyword()}
  def slots, do: {Slots, name: @slots, limit: @at_once}

  @doc "How many are counting now."
  @spec counting() :: non_neg_integer()
  def counting, do: Slots.held(@slots)

  @doc "The reader's workspaces counted: all they are in, or those of `named` (slugs) that they are in."
  @spec news(Reader.t() | nil, DateTime.t(), :all | [String.t()]) ::
          {:ok, [count()]} | {:error, :signed_out | :news_rate}
  def news(reader, now, named \\ :all)
  def news(nil, _now, _named), do: {:error, :signed_out}

  def news(%Reader{user_id: user_id}, now, named) do
    at = DateTime.to_unix(now)

    case Aveline.Limiter.reserve([Rules.news_bucket(user_id)], at) do
      :limited ->
        {:error, :news_rate}

      :allowed ->
        until = monotonic_ms() + @all_ms

        {:ok,
         user_id
         |> Aveline.Workspaces.places_of()
         |> Enum.filter(&(named == :all or &1.slug in named))
         |> Rules.take_turns(div(at, 60))
         |> gather(&People.bell_unread(Scope.from_place(&1), user_id), fn -> until - monotonic_ms() end)}
    end
  end

  @doc """
  Each place's `count`, one after the other while `left` says there is time
  (ms): nil for one whose count fails or runs too long, or was not begun,
  and for all of them when two asks are counting already.
  """
  @spec gather([Place.t()], (Place.t() -> non_neg_integer()), (-> integer())) :: [count()]
  def gather(places, count, left) do
    case Slots.acquire(@slots) do
      :busy ->
        Logger.warning("workspace news not counted: #{@at_once} at once already")
        Enum.map(places, &%{slug: &1.slug, unread: nil})

      {:ok, slot} ->
        try do
          Enum.map(places, &%{slug: &1.slug, unread: one(&1, count, left.())})
        after
          Slots.release(@slots, slot)
        end
    end
  end

  # In a transaction of its own, so a statement that fails takes nothing
  # of the next one's along.
  defp one(_place, _count, left) when left <= 0, do: nil

  defp one(place, count, left) do
    {:ok, n} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL statement_timeout = #{min(left, @each_ms)}", [])
        count.(place)
      end)

    n
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.warning("workspace news not counted: " <> Exception.message(e))
      nil
  end

  defp monotonic_ms, do: System.monotonic_time(:millisecond)
end
