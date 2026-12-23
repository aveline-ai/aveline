defmodule Aveline.Docs.SearchRules do
  @moduledoc """
  Pure: data in, data out. What a docs search sends the database, and how
  its marked answers come back (lifted from the Workshop's
  `Workshop.Docs.Search`): the words of a search (every word, any word,
  the unfinished last word as a prefix), the marked text as parts, and the
  words a question must hold.

  Marks travel as a private delimiter (U+E000 opens, U+E001 closes, U+E002
  parts fragments) that `ts_headline` writes and `parts/2` turns into a
  list whose odd places are the marked words; a doc's text has every such
  character taken out before the database marks it, so a doc cannot forge
  or break a mark.
  """

  @max_words 16
  @snippet_chars 240

  @open <<0xE000::utf8>>
  @close <<0xE001::utf8>>

  @doc "The most words a search reads."
  @spec max_words() :: pos_integer()
  def max_words, do: @max_words

  @doc "How long a snippet's parts are at most."
  @spec snippet_chars() :: pos_integer()
  def snippet_chars, do: @snippet_chars

  @doc """
  What a search sends the database: `%{all, any, head, last}`. `all` is
  the search as typed, cut to its first #{@max_words} words; `any` its
  plain words (none negated) joined by `or`; with `prefix: true` and a
  last word typed but not finished (no space after it, two characters
  or more, outside quotes), `last` is that word, matched as a prefix
  too, and `head` the words before it.

  A minus before a word or a quoted phrase leaves out what holds it,
  and only narrows a search that has something to find: a search whose
  every term is negated (`-word`, `-"a phrase"`) would answer with
  everything that lacks them, so its minuses are dropped and it is read
  as those words and phrases. A run of minuses is one, a token with no
  letter, digit or quote in it (`-`, `--`, `&`) is no word at all, and
  an empty pair of quotes before a term is nothing: the database nests
  a level for each minus, and past fifty it fails ("tsquery stack too
  small").
  """
  @spec words(String.t(), keyword()) :: map()
  def words(q, opts \\ []) when is_binary(q) do
    tokens =
      q
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.filter(&String.match?(&1, ~r/[\p{L}\p{N}"]/u))
      |> Enum.map(&String.replace(&1, ~r/-{2,}/u, "-"))
      |> terms()
      |> Enum.take(@max_words)

    tokens =
      if Enum.all?(tokens, fn {token, starts?} -> not starts? or String.starts_with?(token, "-") end),
        do: Enum.map(tokens, fn {token, starts?} -> if starts?, do: String.trim_leading(token, "-"), else: token end),
        else: Enum.map(tokens, &elem(&1, 0))

    all = Enum.join(tokens, " ")

    any =
      tokens
      |> Enum.reject(&String.starts_with?(&1, "-"))
      |> Enum.flat_map(&Regex.scan(~r/[\p{L}\p{N}]+/u, &1))
      |> List.flatten()
      |> Enum.map(&String.downcase/1)
      |> Enum.reject(&(&1 in ["or", "and"]))
      |> Enum.uniq()
      |> Enum.take(@max_words)
      |> Enum.join(" or ")

    last = List.last(tokens)

    prefix? =
      Keyword.get(opts, :prefix, false) and last != nil and
        not String.match?(q, ~r/\s$/u) and
        String.match?(last, ~r/^[\p{L}\p{N}]{2,40}$/u) and
        rem(length(String.split(all, "\"")) - 1, 2) == 0

    if prefix?,
      do: %{
        all: all,
        any: any,
        head: tokens |> Enum.drop(-1) |> Enum.join(" "),
        last: String.downcase(last)
      },
      else: %{all: all, any: any, head: nil, last: nil}
  end

  # Each token with whether a term starts at it: a word, or a quoted
  # phrase's first token (the tokens inside a phrase start none). Empty
  # pairs of quotes before a term are dropped; a token of nothing else is.
  defp terms(tokens) do
    {kept, _in_quote} =
      Enum.reduce(tokens, {[], false}, fn token, {acc, in_quote} ->
        token = if in_quote, do: token, else: String.replace(token, ~r/^(-?)(?:"")+/u, "\\1")
        quotes = token |> String.graphemes() |> Enum.count(&(&1 == "\""))
        closes = if rem(quotes, 2) == 1, do: not in_quote, else: in_quote

        if token in ["", "-"], do: {acc, in_quote}, else: {[{token, not in_quote} | acc], closes}
      end)

    Enum.reverse(kept)
  end

  @doc """
  A marked text from the database as parts: plain, marked, plain, ...
  (even places plain, odd places marked), whitespace runs as one space,
  at most `max` characters in all. A mark left open or a close without
  an open is dropped, never trusted.
  """
  @spec parts(String.t(), pos_integer()) :: [String.t()]
  def parts(text, max \\ @snippet_chars) when is_binary(text) do
    text
    |> String.replace(~r/\s+/u, " ")
    |> then(&Regex.split(~r/[\x{E000}\x{E001}]/u, &1, include_captures: true))
    |> Enum.reduce({[""], false}, fn
      @open, {acc, false} -> {["" | acc], true}
      @close, {acc, true} -> {["" | acc], false}
      m, state when m in [@open, @close] -> state
      s, {[cur | rest], marked} -> {[cur <> s | rest], marked}
    end)
    |> elem(0)
    |> Enum.reverse()
    |> cut(max)
  end

  # At most `max` characters, a part cut short ending in an ellipsis.
  defp cut(parts, max) do
    {kept, _} =
      Enum.reduce(parts, {[], max}, fn p, {acc, left} ->
        cond do
          left <= 0 -> {acc, 0}
          String.length(p) <= left -> {[p | acc], left - String.length(p)}
          true -> {[String.slice(p, 0, left) <> "…" | acc], 0}
        end
      end)

    kept = Enum.reverse(kept)
    # A dangling marked part's plain partner is kept: parts start plain.
    if rem(length(kept), 2) == 0 and kept != [], do: kept ++ [""], else: kept
  end

  @doc "The plain text of parts."
  @spec plain([String.t()]) :: String.t()
  def plain(parts), do: Enum.join(parts)

  @doc "The words a search matches questions by: lowercase, at most eight, LIKE-escaped."
  @spec question_words(String.t() | nil) :: [String.t()]
  def question_words(nil), do: []

  def question_words(q) do
    q
    |> String.downcase()
    |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true)
    |> Enum.take(8)
    |> Enum.map(&String.replace(&1, ["\\", "%", "_"], fn c -> "\\" <> c end))
  end

  @doc "Each caller's searches a minute (people and agents alike)."
  @spec per_minute() :: pos_integer()
  def per_minute, do: 60

  @doc """
  A search as a door reads it: nil for none, the trimmed words, or a
  refusal past 200 characters or with a NUL byte in them (`Aveline.Docs.Refusal`).
  """
  @spec query(term()) :: {:ok, String.t() | nil} | {:error, {:invalid, :search, :too_long | :not_text | :nul}}
  def query(nil), do: {:ok, nil}

  def query(q) when is_binary(q) do
    trimmed = String.trim(q)

    cond do
      String.contains?(q, <<0>>) -> {:error, {:invalid, :search, :nul}}
      trimmed == "" -> {:ok, nil}
      String.length(trimmed) > 200 -> {:error, {:invalid, :search, :too_long}}
      true -> {:ok, trimmed}
    end
  end

  def query(_), do: {:error, {:invalid, :search, :not_text}}
end
