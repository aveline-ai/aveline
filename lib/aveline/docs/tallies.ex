defmodule Aveline.Docs.Tallies do
  @moduledoc """
  How many of a workspace's docs a list, each tag and each saved view
  would show (docs/api.md, "Counts"): the current, undeleted docs of THIS
  workspace, the orientation among them, exactly the rows the lists read
  (`Aveline.Docs.Store`), so a count never speaks of a doc its reader
  could not list. One statement each, whatever the number of tags or
  views, and none a list waits long for or fails by (`tried/1`).
  `Aveline.Docs.Tally` is the answer.
  """

  require Logger

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Tally
  alias Aveline.Repo

  @typedoc "What a list starts from: the tags a view asks for and its window (none of either: every doc)."
  @type base :: %{tags: [String.t()], edited_days: pos_integer() | nil}

  @now "(now() AT TIME ZONE 'UTC')"
  @timeout_ms 1000

  # The docs of a base: $1 its tags, $2 its window.
  @base "d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL AND d.tags @> $1::text[] " <>
          "AND ($2::int IS NULL OR d.inserted_at > #{@now} - make_interval(days => $2::int))"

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

  @doc """
  The tally of the docs of `base` narrowed by `on` (every one of these
  tags). Each doc is read once, with the tags of `on` it lacks: none, and
  it is in the list and counts for each of its tags; one alone, and it
  counts for its own tag of that one's scope (the list with the one in the
  other's place).
  """
  @spec tally(Scope.t(), base(), [String.t()]) :: Tally.t()
  def tally(scope, %{tags: tags, edited_days: days}, on) do
    Store.run!(
      scope,
      "WITH base AS MATERIALIZED (" <>
        "SELECT d.tags, ARRAY(SELECT o FROM unnest($3::text[]) o WHERE o <> ALL (d.tags)) AS lacks " <>
        "FROM docs d WHERE #{@base}) " <>
        "SELECT NULL, count(*), count(*) FILTER (WHERE cardinality(lacks) = 0) FROM base " <>
        "UNION ALL " <>
        "SELECT x, count(*), NULL FROM base, unnest(tags) x " <>
        "WHERE cardinality(lacks) = 0 OR (cardinality(lacks) = 1 AND strpos(x, ':') > 0 " <>
        "AND strpos(lacks[1], split_part(x, ':', 1) || ':') = 1) GROUP BY x",
      [tags, days, on]
    ).rows
    |> Tally.of_rows()
  end

  @doc "How many docs `base` has: the total of a search, whose own count its search knows."
  @spec total(Scope.t(), base()) :: non_neg_integer()
  def total(scope, %{tags: tags, edited_days: days}) do
    [[n]] = Store.run!(scope, "SELECT count(*) FROM docs d WHERE #{@base}", [tags, days]).rows
    n
  end

  @doc "How many docs there are, and how many each saved view shows: `{total, %{view's slug => n}}`."
  @spec views(Scope.t()) :: {non_neg_integer(), %{String.t() => non_neg_integer()}}
  def views(scope) do
    rows =
      Store.run!(
        scope,
        "WITH live AS MATERIALIZED (SELECT d.tags, d.inserted_at FROM docs d " <>
          "WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL) " <>
          "SELECT NULL, (SELECT count(*) FROM live) " <>
          "UNION ALL " <>
          "SELECT v.slug, (SELECT count(*) FROM live WHERE live.tags @> v.tags AND (v.edited_days IS NULL " <>
          "OR live.inserted_at > #{@now} - make_interval(days => v.edited_days))) " <>
          "FROM doc_views v WHERE v.workspace_id = $W",
        []
      ).rows

    {[[nil, total]], views} = Enum.split_with(rows, &match?([nil, _], &1))
    {total, Map.new(views, fn [slug, n] -> {slug, n} end)}
  end
end
