defmodule Aveline.Docs.Sections do
  @moduledoc """
  Pure: data in, data out. A doc's body as sections (docs/workshop.md, "Searching the docs"): a
  heading is a line of one to six `#` then a space or a tab (Markdown's
  ATX heading; closing `#`s dropped), and a section runs from its heading
  to the next heading of the same or a higher level, its subsections
  included (lifted from the Workshop's `Workshop.Docs.Sections`). The search's snippets name the heading they sit under by the
  same rule (`Aveline.Docs.Search`), so a snippet's heading is always one
  `bin/workshop doc get SLUG --section` finds. Pure.

  A line inside a fenced code block is never a heading (a shell comment
  in a fence stays code): a line of up to three spaces then three
  backticks or three tildes opens a fence and the next such line closes
  it, whichever it is (simpler than Markdown's own matching, and the very
  rule the database applies to the snippets).
  """

  @heading ~r/^(\#{1,6})[ \t]+(.*)$/
  @fence ~r/^ {0,3}(```|~~~)/

  @doc "Whether a line opens or closes a fenced code block."
  @spec fence?(String.t()) :: boolean()
  def fence?(line), do: Regex.match?(@fence, line)

  @doc "The body's heading lines outside fences: `[{index, level, text}]`."
  @spec heading_lines([String.t()]) :: [{non_neg_integer(), pos_integer(), String.t()}]
  def heading_lines(lines) when is_list(lines) do
    {found, _inside} =
      lines
      |> Enum.with_index()
      |> Enum.reduce({[], false}, fn {line, i}, {acc, inside} ->
        cond do
          fence?(line) ->
            {acc, not inside}

          inside ->
            {acc, inside}

          true ->
            case heading_of(line) do
              nil -> {acc, inside}
              {level, text} -> {[{i, level, text} | acc], inside}
            end
        end
      end)

    Enum.reverse(found)
  end

  @doc "A heading line's text, trimmed and without closing `#`s; nil when the line is not one."
  @spec heading_of(String.t()) :: {pos_integer(), String.t()} | nil
  def heading_of(line) when is_binary(line) do
    case Regex.run(@heading, String.trim_trailing(line, "\r")) do
      [_, hashes, text] -> {String.length(hashes), clean(text)}
      _ -> nil
    end
  end

  @doc "A heading's text as a person would type it: trimmed, closing `#`s and a CR dropped."
  @spec clean(String.t()) :: String.t()
  def clean(text) do
    text
    |> String.trim_trailing("\r")
    |> String.replace(~r/[ \t]+\#+[ \t]*$/, "")
    |> String.trim()
    |> String.slice(0, 200)
  end

  @doc "The body's headings, in order: `[{level, text}]`."
  @spec headings(String.t()) :: [{pos_integer(), String.t()}]
  def headings(body) when is_binary(body) do
    body |> String.split("\n") |> heading_lines() |> Enum.map(fn {_, l, t} -> {l, t} end)
  end

  @doc """
  The section headed `wanted` (compared trimmed and case-blind; failing
  an exact heading, the one heading that starts with it): `{:ok, %{heading,
  level, text}}` with the heading line and everything under it, or
  `{:error, headings}` when none (or several) answer.
  """
  @spec find(String.t(), String.t()) :: {:ok, map()} | {:error, [String.t()]}
  def find(body, wanted) when is_binary(body) and is_binary(wanted) do
    lines = String.split(body, "\n")
    w = wanted |> clean() |> String.downcase()

    indexed = heading_lines(lines)

    exact = Enum.filter(indexed, fn {_, _, t} -> String.downcase(t) == w end)

    starting =
      Enum.filter(indexed, fn {_, _, t} ->
        w != "" and String.starts_with?(String.downcase(t), w)
      end)

    case {exact, starting} do
      {[hit | _], _} -> {:ok, section(lines, indexed, hit)}
      {[], [hit]} -> {:ok, section(lines, indexed, hit)}
      _ -> {:error, Enum.map(indexed, fn {_, _, t} -> t end)}
    end
  end

  defp section(lines, indexed, {i, level, text}) do
    stop =
      Enum.find_value(indexed, length(lines), fn {j, l, _} -> if j > i and l <= level, do: j end)

    %{
      heading: text,
      level: level,
      text: lines |> Enum.slice(i, stop - i) |> Enum.join("\n") |> String.trim_trailing()
    }
  end
end
