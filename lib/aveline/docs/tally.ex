defmodule Aveline.Docs.Tally do
  @moduledoc """
  Pure: data in, data out. How many docs a list has, whatever its page
  shows (docs/api.md, "Counts"): `total` before anything narrows it (every
  doc, or a view's), `count` with the search and the tags on, and for each
  tag how many there would be with it on too (`tags`; a tag left out: none;
  nil: not counted, as in a search, where one more tag can change whether
  every word or any word is asked for).
  A tag of a scope that already has one on counts with it in that one's
  place, as a doc carries one tag a scope.
  """

  @enforce_keys [:total, :count, :tags]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          total: non_neg_integer(),
          count: non_neg_integer(),
          tags: %{optional(String.t()) => pos_integer()} | nil
        }

  @doc "From `Aveline.Docs.Tallies.tally/3`'s rows: `[nil, total, count]` once, and `[tag, n, nil]` a tag."
  @spec of_rows([list()]) :: t()
  def of_rows(rows) do
    {[[nil, total, count]], tags} = Enum.split_with(rows, &match?([nil, _, _], &1))
    %__MODULE__{total: total, count: count, tags: Map.new(tags, fn [tag, n, nil] -> {tag, n} end)}
  end
end
