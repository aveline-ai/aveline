defmodule Aveline.Skills.Frontmatter do
  @moduledoc """
  Pure: data in, data out. What a page needs from a SKILL.md's
  frontmatter: the `name:` and `description:` lines between its leading
  `---` fences. Read leniently and by hand: no YAML library, nothing of
  the text ever an atom, and nothing here refuses. A file with no
  frontmatter, an unclosed one, or one that says neither is still a
  skill (`name` and `description` nil).

  What is read:

    * the first line is `---` (a byte-order mark before it and spaces
      after it are let by) and a later line is `---` or `...`: the lines
      between are the frontmatter. Lines end at `\\n`, `\\r\\n` or `\\r`;
    * a line `name: value` or `description: value` at the line's start
      (the first of each wins); a value in matching single or double
      quotes loses them; a `#` line is a comment;
    * a value that is empty, or a block marker (`>`, `|`, with `-` or
      `+`), or that goes on: the indented lines that follow are its
      words, joined by one space;
    * what is kept is one line of plain text: runs of white space made
      one space, control and bidirectional characters dropped,
      `max_name/0` and `max_description/0` characters at most (cut, not
      refused).

  `lines` is how many lines the frontmatter takes, its fences included (0
  for none): the Markdown a page renders starts on the line after
  (docs/api.md, "Skills": `body_line`).
  """

  @enforce_keys [:name, :description, :lines]
  defstruct [:name, :description, :lines]

  @type t :: %__MODULE__{name: String.t() | nil, description: String.t() | nil, lines: non_neg_integer()}

  @max_name 200
  @max_description 1_024
  # A frontmatter longer than this is not looked for: the fence is near the top or it is not one.
  @max_lines 400

  @controls ~r/[\x{0000}-\x{001F}\x{007F}-\x{009F}\x{2028}\x{2029}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}\x{FEFF}]/u

  @doc "The most characters of a frontmatter's name that are kept."
  @spec max_name() :: pos_integer()
  def max_name, do: @max_name

  @doc "The most characters of a frontmatter's description that are kept."
  @spec max_description() :: pos_integer()
  def max_description, do: @max_description

  @doc "The frontmatter of a SKILL.md's text. Text that is not valid UTF-8 has none."
  @spec parse(binary()) :: t()
  def parse(text) when is_binary(text) do
    with true <- String.valid?(text),
         [first | rest] <- text |> strip_bom() |> String.split(~r/\r\n|\r|\n/, parts: @max_lines + 2),
         true <- fence?(first),
         {inner, [_close | _]} <- Enum.split_while(Enum.take(rest, @max_lines), &(not close?(&1))) do
      fields = fields(inner)

      %__MODULE__{
        name: fields |> first_of("name") |> clean(@max_name),
        description: fields |> first_of("description") |> clean(@max_description),
        lines: length(inner) + 2
      }
    else
      _ -> %__MODULE__{name: nil, description: nil, lines: 0}
    end
  end

  defp strip_bom(<<0xEF, 0xBB, 0xBF, rest::binary>>), do: rest
  defp strip_bom(text), do: text

  defp fence?(line), do: String.trim_trailing(line) == "---"
  defp close?(line), do: String.trim_trailing(line) in ["---", "..."]

  # The frontmatter's lines as `[{key, words}]`: a key's own line and the
  # indented lines that follow it.
  defp fields(lines) do
    lines
    |> Enum.reject(&comment?/1)
    |> Enum.chunk_while(nil, &gather/2, &finish/1)
  end

  defp comment?(line), do: String.starts_with?(String.trim_leading(line), "#")

  defp gather(line, open) do
    case {key_line(line), open, indented?(line)} do
      {{key, value}, nil, _} -> {:cont, {key, [value]}}
      {{key, value}, done, _} -> {:cont, close(done), {key, [value]}}
      {nil, {key, words}, true} -> {:cont, {key, [String.trim(line) | words]}}
      {nil, nil, _} -> {:cont, nil}
      {nil, done, false} -> if(String.trim(line) == "", do: {:cont, done}, else: {:cont, close(done), nil})
    end
  end

  defp finish(nil), do: {:cont, nil}
  defp finish(open), do: {:cont, close(open), nil}

  defp close({key, words}), do: {key, words |> Enum.reverse() |> scalar()}

  # `key: value` at the line's start: the key a plain word, a colon, then
  # a space or the line's end.
  defp key_line(line) do
    case Regex.run(~r/^([A-Za-z_][A-Za-z0-9_-]*):(?:[ \t]+(.*))?$/u, line) do
      [_, key] -> {key, ""}
      [_, key, value] -> {key, String.trim(value)}
      nil -> nil
    end
  end

  defp indented?(<<c, _::binary>>) when c in [?\s, ?\t], do: true
  defp indented?(_line), do: false

  # A key's words: its own line's value (a block marker says only that
  # the words follow) and the lines under it.
  defp scalar([first | more]) do
    cond do
      block_marker?(first) -> Enum.join(more, " ")
      more == [] -> unquoted(first)
      true -> Enum.join([first | more], " ")
    end
  end

  defp block_marker?(value), do: Regex.match?(~r/^[>|][+-]?[0-9]?$/, value)

  defp unquoted(value) do
    case Regex.run(~r/^(["'])(.*?)\1(?:[ \t]+#.*)?$/us, value) do
      [_, _quote, inner] -> inner
      nil -> strip_comment(value)
    end
  end

  # A plain value ends at ` #` (a comment), as YAML reads it.
  defp strip_comment(value), do: value |> String.split(~r/[ \t]+#/, parts: 2) |> hd()

  defp first_of(fields, key) do
    Enum.find_value(fields, fn {k, words} -> if k == key, do: words end)
  end

  defp clean(nil, _max), do: nil

  defp clean(words, max) do
    kept =
      words
      |> String.replace(~r/\s+/u, " ")
      |> String.replace(@controls, "")
      |> String.trim()
      |> String.slice(0, max)
      |> String.trim()

    if kept == "", do: nil, else: kept
  end
end
