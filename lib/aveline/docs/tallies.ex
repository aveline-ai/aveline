defmodule Aveline.Docs.Tallies do
  @moduledoc """
  How many of a workspace's docs a list and each saved view would show,
  and how many there are (docs/api.md, "Counts"): the current, undeleted docs of THIS
  workspace, the orientation among them, exactly the rows the lists read
  (`Aveline.Docs.Store`), so a count never speaks of a doc its reader
  could not list. One statement for every view, and none a list waits
  long for or fails by (`tried/1`).
  """

  require Logger

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.{TagFilter, View}
  alias Aveline.Repo

  @typedoc "What a list starts from: the tags a view asks for and its window (none of either: every doc)."
  @type base :: %{tags: [String.t()], edited_days: pos_integer() | nil}

  @now "(now() AT TIME ZONE 'UTC')"
  @timeout_ms 1000

  @doc "Every doc: what a list starts from when it is not a view's."
  @spec everything() :: base()
  def everything, do: %{tags: [], edited_days: nil}

  @doc """
  What `fun` counts, or nil: a count is an extra, so one that fails or
  runs past #{@timeout_ms} ms leaves the docs read with it standing. In a
  savepoint, so it can be tried inside the caller's transaction too.
  """
  @spec tried((-> value)) :: value | nil when value: term()
  def tried(fun) do
    {:ok, value} =
      Repo.transaction(fn ->
        Repo.query!("SAVEPOINT tally", [])

        try do
          Repo.query!("SET LOCAL statement_timeout = #{@timeout_ms}", [])
          fun.()
        rescue
          e in Postgrex.Error ->
            Logger.warning("docs tally left out: " <> Exception.message(e))
            Repo.query!("ROLLBACK TO SAVEPOINT tally", [])
            nil
        end
      end)

    value
  end

  @doc "How many docs `base` has, before a search or a tag narrows it."
  @spec total(Scope.t(), base()) :: non_neg_integer()
  def total(scope, %{tags: tags, edited_days: days}) do
    {carry, params} = TagFilter.sql([tags], 2)

    [[n]] =
      Store.run!(
        scope,
        "SELECT count(*) FROM docs d WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL AND #{carry} " <>
          "AND ($1::int IS NULL OR d.inserted_at > #{@now} - make_interval(days => $1::int))",
        [days | params]
      ).rows

    n
  end

  @doc "How many docs there are, and how many each of these saved views shows: `{total, %{view's slug => n}}`."
  @spec views(Scope.t(), [View.t()]) :: {non_neg_integer(), %{String.t() => non_neg_integer()}}
  def views(scope, views) do
    {columns, params} =
      Enum.map_reduce(views, [], fn view, params ->
        n = length(params) + 1
        {carry, tags} = TagFilter.sql([view.tags], n + 1)

        {"count(*) FILTER (WHERE #{carry} AND ($#{n}::int IS NULL OR d.inserted_at > #{@now} - make_interval(days => $#{n}::int)))",
         params ++ [view.edited_days | tags]}
      end)

    [[total | counts]] =
      Store.run!(
        scope,
        "SELECT #{Enum.join(["count(*)" | columns], ", ")} FROM docs d " <>
          "WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL",
        params
      ).rows

    {total, views |> Enum.map(& &1.slug) |> Enum.zip(counts) |> Map.new()}
  end
end
