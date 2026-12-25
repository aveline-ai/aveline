defmodule Aveline.Chat.SearchLines.Rules do
  @moduledoc """
  Pure: data in, data out. An agent's search recorded against a thread
  (docs/api.md, "An agent's searches in a thread"): the thread a search
  names, the words kept, how many it found (read from the door's own
  answer), and which rows a thread keeps.
  """

  alias Aveline.Chat.Rules, as: ChatRules
  alias Aveline.Docs.SearchRules

  @typedoc "Which door searched: the threads, the docs, the docs' questions, or the skills."
  @type place :: :threads | :docs | :questions | :skills

  @keep 100
  @max_points 200
  @again_s 60

  @doc "The most code points of a search's words the table holds."
  @spec max_points() :: pos_integer()
  def max_points, do: @max_points

  @doc """
  For how many seconds the same search again (the same agent, words and
  place, the thread's last line) is that line and not a new one: a
  search read a page at a time is one search.
  """
  @spec again_s() :: pos_integer()
  def again_s, do: @again_s

  @doc "The most searches a thread keeps: a newer one drops the oldest."
  @spec keep() :: pos_integer()
  def keep, do: @keep

  @doc """
  The thread a search names (`thread_id`): none, a thread's id, or a
  refusal for anything that is no id.
  """
  @spec thread(term()) :: {:ok, pos_integer() | nil} | {:error, {:invalid, :search_thread, :format}}
  def thread(nil), do: {:ok, nil}

  def thread(raw) when is_binary(raw) do
    case ChatRules.parse_bounded(raw) do
      {:ok, n} when n > 0 -> {:ok, n}
      _ -> {:error, {:invalid, :search_thread, :format}}
    end
  end

  def thread(_), do: {:error, {:invalid, :search_thread, :format}}

  @doc "Whether a search asks for a later page of itself (`before`, `offset`)."
  @spec paged?(map()) :: boolean()
  def paged?(params), do: Enum.any?(["before", "offset"], &(params[&1] not in [nil, "", "0"]))

  @doc """
  The words kept, cut as the search cuts them: the door's own reading
  (trimmed, 200 characters at most: `Aveline.Docs.SearchRules.query/1`)
  and no more than the words a search reads
  (#{SearchRules.max_words()}). Then cut to the #{@max_points} code
  points the table holds, between two characters as a person sees them:
  the door counts those (a letter with its accent is one, a family of
  four faces is one), the table counts code points. Nil for no search,
  or one the door refuses.
  """
  @spec words(term()) :: String.t() | nil
  def words(raw) do
    case SearchRules.query(raw) do
      {:ok, q} when is_binary(q) ->
        tokens = String.split(q, ~r/\s+/u, trim: true)

        fit(
          if length(tokens) > SearchRules.max_words(),
            do: tokens |> Enum.take(SearchRules.max_words()) |> Enum.join(" "),
            else: q
        )

      _ ->
        nil
    end
  end

  # The longest head of `q` that is whole characters and no more than
  # the table's code points.
  defp fit(q) do
    q
    |> String.graphemes()
    |> Enum.reduce_while({[], 0}, fn g, {kept, n} ->
      points = n + length(String.codepoints(g))
      if points > @max_points, do: {:halt, {kept, n}}, else: {:cont, {[g | kept], points}}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> Enum.join()
    |> String.trim()
    |> case do
      "" -> nil
      cut -> cut
    end
  end

  @doc """
  How many a search found, from its door's answer as decoded: nil when
  the answer is no search's (a list, a page: it says no `matched`). The
  threads' search says its `count`; a search that says none is counted
  by its rows.
  """
  @spec found(place(), term()) :: non_neg_integer() | nil
  def found(place, %{"matched" => _} = answer) do
    case {place, answer} do
      {:threads, %{"count" => n}} when is_integer(n) and n >= 0 -> n
      _ -> answer |> Map.get(Atom.to_string(place)) |> rows()
    end
  end

  def found(_place, _answer), do: nil

  defp rows(list) when is_list(list), do: length(list)
  defp rows(_), do: 0
end
