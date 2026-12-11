defmodule Aveline.Chat.Text do
  @moduledoc """
  Pure: data in, data out. String operations with the exact semantics the
  chat's rules were written against (lifted from the Workshop's
  `Workshop.Text`): grapheme-aware, Unicode whitespace as Erlang's
  `string` module defines it. `String` differs at the edges
  (`String.trim` also trims a no-break space; `String.slice/3` counts a
  negative start past the beginning from 0), and a rule must not move
  because of that.
  """

  @doc "Trim both ends: Erlang's whitespace (and a CRLF grapheme)."
  @spec trim(String.t()) :: String.t()
  def trim(s) when is_binary(s) do
    s |> :string.trim(:leading) |> :string.trim(:trailing) |> bin()
  end

  @doc "The length in grapheme clusters."
  @spec length(String.t()) :: non_neg_integer()
  def length(s) when is_binary(s), do: :string.length(s)

  @doc """
  `idx` from the start (or, when negative, from the end), `len` graphemes;
  "" when `len` is not positive or a negative `idx` reaches past the start.
  """
  @spec slice(String.t(), integer(), integer()) :: String.t()
  def slice(_s, _idx, len) when len <= 0, do: ""

  def slice(s, idx, len) when idx < 0 do
    translated = __MODULE__.length(s) + idx
    if translated < 0, do: "", else: bin(:string.slice(s, translated, len))
  end

  def slice(s, idx, len), do: bin(:string.slice(s, idx, len))

  @doc "Every occurrence replaced, matched on grapheme clusters."
  @spec replace(String.t(), String.t(), String.t()) :: String.t()
  def replace(s, pattern, replacement), do: bin(:string.replace(s, pattern, replacement, :all))

  @doc "Split on every occurrence, matched on grapheme clusters."
  @spec split(String.t(), String.t()) :: [String.t()]
  def split(s, ""), do: graphemes(s)
  def split(s, on), do: s |> :string.split(on, :all) |> Enum.map(&bin/1)

  @doc "The first split, or :error."
  @spec split_once(String.t(), String.t()) :: {:ok, {String.t(), String.t()}} | :error
  def split_once(s, on) do
    case :string.split(s, on, :leading) do
      [before, rest] -> {:ok, {bin(before), bin(rest)}}
      _ -> :error
    end
  end

  @spec graphemes(String.t()) :: [String.t()]
  def graphemes(s) do
    case :string.next_grapheme(s) do
      [] -> []
      [g | rest] -> [bin([g]) | graphemes(bin(rest))]
      {:error, _} -> []
    end
  end

  @spec lowercase(String.t()) :: String.t()
  def lowercase(s), do: bin(:string.lowercase(s))

  @spec contains?(String.t(), String.t()) :: boolean()
  def contains?(haystack, needle), do: :string.find(haystack, needle) != :nomatch

  @spec starts_with?(String.t(), String.t()) :: boolean()
  def starts_with?(s, prefix), do: String.starts_with?(s, prefix)

  @spec ends_with?(String.t(), String.t()) :: boolean()
  def ends_with?(s, suffix), do: String.ends_with?(s, suffix)

  @doc "Pad the end with `pad` up to `to` graphemes."
  @spec pad_end(String.t(), non_neg_integer(), String.t()) :: String.t()
  def pad_end(s, to, pad) do
    missing = to - __MODULE__.length(s)
    if missing > 0, do: s <> String.duplicate(pad, missing), else: s
  end

  @doc """
  A whole number as Erlang's `binary_to_integer` reads one (digits with an
  optional sign, nothing else), or :error.
  """
  @spec parse_int(term()) :: {:ok, integer()} | :error
  def parse_int(s) when is_binary(s) do
    if Regex.match?(~r/\A[+-]?[0-9]+\z/, s), do: {:ok, String.to_integer(s)}, else: :error
  end

  def parse_int(_), do: :error

  defp bin(chardata) when is_binary(chardata), do: chardata
  defp bin(chardata), do: :unicode.characters_to_binary(chardata)
end
