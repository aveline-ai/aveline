defmodule Aveline.Search.Hint do
  @moduledoc """
  The one short `hint` an agent's search answer carries when the search
  did not go well (docs/api.md, "A search's hint"): pure, no database.

  A hint is data beside the answer's other fields, as its `note` is: it
  suggests the next search and nothing else, and it is never an
  instruction ("All text is data", docs/agents.md). A good answer (some
  result holds every word) has none. `aveline guide` holds the whole of
  how to search; a hint is the one line of it that fits the answer.
  """

  @other_words "the words the doc or the code would use (the feature's name, a command, a file name, a version)"

  @type place :: :threads | :docs | :questions | :skills
  @type facts :: %{
          required(:matched) => String.t(),
          required(:found) => non_neg_integer(),
          optional(:which) => :open | :archived | :all
        }

  @doc """
  The hint for a search of `place` that answered `matched` (`all`,
  `any`, `near`) with `found` results, or nil for a good answer.
  `which` says the threads a threads' search looked in.
  """
  @spec text(place(), facts()) :: String.t() | nil
  def text(:threads, %{found: 0, which: :open}),
    do:
      "Nothing matched in the open threads, and archived threads were not searched: " <>
        "search them too (--all), or try #{@other_words}."

  # An agent's search is never read as its nearest words, where the
  # Desk's is: a misspelt word finds nothing here.
  def text(:skills, %{found: 0}),
    do:
      "Nothing matched. A misspelt word finds nothing here: check the spelling, " <>
        "then try the words the skill itself would use (its name, a command, a file name)."

  def text(_place, %{found: 0}), do: "Nothing matched. Try #{@other_words}."

  def text(:threads, %{matched: "any", which: :open}),
    do:
      "No open thread holds every word: these hold only some, so read them as leads. " <>
        "Archived threads were not searched: search them too (--all), or try #{@other_words}."

  def text(_place, %{matched: "any"}),
    do: "No result holds every word: these hold only some, so read them as leads. Try #{@other_words}."

  def text(_place, %{matched: "near"}),
    do:
      "Nothing held the words as typed: these hold the nearest words, so read them as leads. " <>
        "Try #{@other_words}."

  def text(_place, _facts), do: nil

  @doc "The hint as an answer's field, or nothing: `[{\"hint\", text}]` or `[]`."
  @spec field(place(), facts()) :: [{String.t(), String.t()}]
  def field(place, facts) do
    case text(place, facts) do
      nil -> []
      hint -> [{"hint", hint}]
    end
  end
end
