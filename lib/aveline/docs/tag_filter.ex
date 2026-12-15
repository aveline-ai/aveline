defmodule Aveline.Docs.TagFilter do
  @moduledoc """
  Pure: data in, data out. What a list of tags asks of a doc (docs/api.md,
  "Filtering by tags"), wherever one filters docs: a list's and a search's
  `tag=`, a saved view's own tags. Tags of one scope (`status:open`,
  `status:done`) ask for any of them; the scopes, and each tag without
  one, are all asked.

  A view's tags and those added on top of it are two lists, each read by
  the rule on its own, and a doc answers both: what is added narrows the
  view, never widens it.

  `sql/2` is the same rule as a condition the tags' index answers, and
  `terms/1` the rule itself; nothing else reads a filter's tags.
  """

  alias Aveline.Docs.Rules

  @typedoc "One thing asked: a scope (nil: a tag without one) and the tags that answer it, any of them."
  @type asked :: {String.t() | nil, [String.t(), ...]}

  @doc "What these tags ask, in the order they come: one term a scope, one a tag without."
  @spec terms([String.t()]) :: [asked()]
  def terms(tags) do
    tags = Enum.uniq(tags)
    by_scope = Enum.group_by(tags, &Rules.scope/1)

    tags
    |> Enum.map(fn tag ->
      case Rules.scope(tag) do
        nil -> {nil, [tag]}
        scope -> {scope, by_scope[scope]}
      end
    end)
    |> Enum.uniq()
  end

  @doc """
  The condition on `d.tags` that a doc answers every one of `lists`, and
  its parameters, the first of them `$first`: what each doc must carry in
  one containment, then an overlap a scope that names several.
  """
  @spec sql([[String.t()]], pos_integer()) :: {String.t(), [[String.t()]]}
  def sql(lists, first) do
    {one, several} = lists |> Enum.flat_map(&terms/1) |> Enum.split_with(&match?({_, [_]}, &1))
    every = one |> Enum.flat_map(&elem(&1, 1)) |> Enum.uniq()

    conditions =
      if(every == [], do: [], else: [{"@>", every}]) ++ Enum.map(several, fn {_, tags} -> {"&&", tags} end)

    sql =
      conditions
      |> Enum.with_index(first)
      |> Enum.map_join(" AND ", fn {{operator, _}, n} -> "d.tags #{operator} $#{n}::text[]" end)

    {if(sql == "", do: "true", else: sql), Enum.map(conditions, &elem(&1, 1))}
  end
end
