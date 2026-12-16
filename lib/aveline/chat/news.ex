defmodule Aveline.Chat.News do
  @moduledoc """
  What a person has to read in each of their workspaces: `GET
  /papi/me/news` (docs/api.md, "News in your workspaces"), the switcher's
  badges. A workspace's number is its bell's (`Aveline.Chat.People.bell_unread/2`,
  the one definition), for the workspaces the person is in as it is asked.

  What it may cost is bounded: one workspace after the other, so one of
  the pool's connections at a time; at most 500 ms a statement, no
  workspace begun past 2000 ms, and twenty an account a minute (`Aveline.Chat.Bell.Rules`). One
  that cannot be counted in that is left out of the answer, the others
  stand, and who goes first takes turns, so none is left out for good.
  """

  require Logger

  alias Aveline.Accounts.Reader
  alias Aveline.Chat.Bell.Rules
  alias Aveline.Chat.{People, Scope}
  alias Aveline.Repo
  alias Aveline.Workspaces.Place

  # A statement's most, and when no other workspace is begun.
  @each_ms 500
  @all_ms 2_000

  @type count :: %{slug: String.t(), unread: non_neg_integer()}

  @spec news(Reader.t() | nil, DateTime.t()) :: {:ok, [count()]} | {:error, :signed_out | :news_rate}
  def news(nil, _now), do: {:error, :signed_out}

  def news(%Reader{user_id: user_id}, now) do
    at = DateTime.to_unix(now)

    case Aveline.Limiter.reserve([Rules.news_bucket(user_id)], at) do
      :limited ->
        {:error, :news_rate}

      :allowed ->
        until = monotonic_ms() + @all_ms

        {:ok,
         user_id
         |> Aveline.Workspaces.places_of()
         |> Rules.take_turns(div(at, 60))
         |> gather(&People.bell_unread(Scope.from_place(&1), user_id), fn -> until - monotonic_ms() end)}
    end
  end

  @doc """
  Each place's `count`, one after the other while `left` says there is time
  (ms): one whose count fails or runs too long is left out.
  """
  @spec gather([Place.t()], (Place.t() -> non_neg_integer()), (-> integer())) :: [count()]
  def gather(places, count, left) do
    Enum.flat_map(places, fn place ->
      case left.() do
        ms when ms > 0 -> counted(place, count, min(ms, @each_ms))
        _none -> []
      end
    end)
  end

  # In a transaction of its own, so a statement that fails takes nothing
  # of the next one's along.
  defp counted(place, count, timeout_ms) do
    {:ok, n} =
      Repo.transaction(fn ->
        Repo.query!("SET LOCAL statement_timeout = #{timeout_ms}", [])
        count.(place)
      end)

    [%{slug: place.slug, unread: n}]
  rescue
    e in [Postgrex.Error, DBConnection.ConnectionError] ->
      Logger.warning("workspace news left out: " <> Exception.message(e))
      []
  end

  defp monotonic_ms, do: System.monotonic_time(:millisecond)
end
