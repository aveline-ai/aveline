defmodule Aveline.Line do
  @moduledoc """
  Pure: data in, data out. A one-line text field (a why, a description, a
  label): its line breaks made `\\n` and its ends trimmed, then refused when
  it is empty, more than one line, holds NUL, holds a control character
  (a tab, ESC, C1, the line and paragraph separators, the bidirectional
  marks and overrides; the database checks the same), or is longer than
  `max` characters. The reason is data; `Aveline.Refusal.line/2` says it.
  """

  alias Aveline.Chat.{Rules, Text}

  @type reason :: :empty | :multiline | :nul | :controls | {:too_long, pos_integer()}

  @controls ~r/[\x{0000}-\x{001F}\x{007F}-\x{009F}\x{2028}\x{2029}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}]/u

  @spec check(String.t(), pos_integer()) :: {:ok, String.t()} | {:error, reason()}
  def check(raw, max) when is_binary(raw) do
    words = raw |> Rules.newlines() |> Text.trim()

    cond do
      words == "" -> {:error, :empty}
      String.contains?(words, "\n") -> {:error, :multiline}
      Text.contains?(words, <<0>>) -> {:error, :nul}
      not String.valid?(words) or Regex.match?(@controls, words) -> {:error, :controls}
      Text.length(words) > max -> {:error, {:too_long, max}}
      true -> {:ok, words}
    end
  end
end
