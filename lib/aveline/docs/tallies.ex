defmodule Aveline.Docs.Tallies do
  @moduledoc """
  How many of a workspace's docs a list, each tag and each saved view
  would show (docs/api.md, "Counts"): the current, undeleted docs of THIS
  workspace, the orientation among them, exactly the rows the lists read
  (`Aveline.Docs.Store`), so a count never speaks of a doc its reader
  could not list. One statement each, whatever the number of tags or
  views. `Aveline.Docs.Tally` is the answer.
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.Tally

  @typedoc """
  A search as a tally reads it: what goes before the docs (`with`, ending
  in a comma, or empty), joined to them (`join`), the condition on `d`
  (`hit`) and their parameters, `$1` on.
  """
  @type match :: %{with: String.t(), join: String.t(), hit: String.t(), params: list()}

  @typedoc "What a list starts from: the tags a view asks for and its window (none of either: every doc)."
  @type base :: %{tags: [String.t()], edited_days: pos_integer() | nil}

  @now "(now() AT TIME ZONE 'UTC')"

  @doc "No search: every doc is a hit."
  @spec everything() :: match()
  def everything, do: %{with: "", join: "", hit: "true", params: []}

  @doc """
  The tally of the docs of `base`, narrowed by `match` and by `on` (every
  one of these tags). Each doc is read once, with the tags of `on` it
  lacks: none, and it is in the list and counts for each of its tags; one
  alone, and it counts for its own tag of that one's scope (the list with
  the one in the other's place).
  """
  @spec tally(Scope.t(), base(), match(), [String.t()]) :: Tally.t()
  def tally(scope, %{tags: tags, edited_days: days}, match, on) do
    n = length(match.params)

    Store.run!(
      scope,
      "WITH #{match.with} base AS MATERIALIZED (" <>
        "SELECT d.tags, coalesce(#{match.hit}, false) AS hit, " <>
        "ARRAY(SELECT o FROM unnest($#{n + 3}::text[]) o WHERE o <> ALL (d.tags)) AS lacks " <>
        "FROM docs d #{match.join} " <>
        "WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL AND d.tags @> $#{n + 1}::text[] " <>
        "AND ($#{n + 2}::int IS NULL OR d.inserted_at > #{@now} - make_interval(days => $#{n + 2}::int))) " <>
        "SELECT NULL, count(*), count(*) FILTER (WHERE hit AND cardinality(lacks) = 0) FROM base " <>
        "UNION ALL " <>
        "SELECT x, count(*), NULL FROM base, unnest(tags) x " <>
        "WHERE hit AND (cardinality(lacks) = 0 OR (cardinality(lacks) = 1 AND strpos(x, ':') > 0 " <>
        "AND strpos(lacks[1], split_part(x, ':', 1) || ':') = 1)) GROUP BY x",
      match.params ++ [tags, days, on]
    ).rows
    |> Tally.of_rows()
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
