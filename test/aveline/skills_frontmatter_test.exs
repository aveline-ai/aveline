defmodule Aveline.SkillsFrontmatterTest do
  @moduledoc """
  What a page reads from a SKILL.md's frontmatter
  (`Aveline.Skills.Frontmatter`): the `name:` and `description:` lines
  between its leading fences, leniently, with no YAML library; odd input
  is never refused and never an atom, and a file with no frontmatter is
  still a skill.
  """
  use ExUnit.Case, async: true

  alias Aveline.Skills.Frontmatter

  defp read(text) do
    %Frontmatter{name: name, description: description, lines: lines} = Frontmatter.parse(text)
    {name, description, lines}
  end

  # {the text, {name, description, lines}}
  @table [
    # The plain case, and what follows the fence is not read.
    {"---\nname: pdf\ndescription: Reads PDFs.\n---\n# PDF\nname: no\n", {"pdf", "Reads PDFs.", 4}},
    {"---\ndescription: Second key first.\nname: x\n---\n", {"x", "Second key first.", 4}},
    {"---\nname: only\n---", {"only", nil, 3}},
    {"---\ndescription: only\n---\n", {nil, "only", 3}},
    # No frontmatter, or none that closes: still a skill.
    {"", {nil, nil, 0}},
    {"# Just Markdown\n", {nil, nil, 0}},
    {"\n---\nname: late\n---\n", {nil, nil, 0}},
    {"text\n---\nname: late\n---\n", {nil, nil, 0}},
    {"---\nname: never closed\n", {nil, nil, 0}},
    {"----\nname: four dashes\n----\n", {nil, nil, 0}},
    {"--- \nname: trailing space on the fence\n---  \nrest", {"trailing space on the fence", nil, 3}},
    {"---\n---\n", {nil, nil, 2}},
    {"---\nname: dots close too\n...\n", {"dots close too", nil, 3}},
    # Line ends, a byte-order mark.
    {"---\r\nname: crlf\r\ndescription: Windows.\r\n---\r\nbody", {"crlf", "Windows.", 4}},
    {"---\rname: cr\r---\rbody", {"cr", nil, 3}},
    {<<0xEF, 0xBB, 0xBF>> <> "---\nname: bom\n---\n", {"bom", nil, 3}},
    # Quotes, comments, spacing.
    {"---\nname: \"quoted\"\ndescription: 'single'\n---\n", {"quoted", "single", 4}},
    {"---\nname: \"has: colon # and hash\"\n---\n", {"has: colon # and hash", nil, 3}},
    {"---\nname: \"quoted\" # then a comment\n---\n", {"quoted", nil, 3}},
    {"---\nname: plain # a comment\n---\n", {"plain", nil, 3}},
    {"---\nname: a#b is no comment\n---\n", {"a#b is no comment", nil, 3}},
    {"---\n# a comment\nname:    spaced   out   \n---\n", {"spaced out", nil, 4}},
    {"---\nname:\tx\n---\n", {"x", nil, 3}},
    {"---\nname: \"unclosed\n---\n", {"\"unclosed", nil, 3}},
    {"---\nname: it's\n---\n", {"it's", nil, 3}},
    # Blocks and values that go on.
    {"---\ndescription: >\n  Folded text\n  over lines.\nname: x\n---\n", {"x", "Folded text over lines.", 6}},
    {"---\ndescription: |-\n  Kept\n  lines.\n---\n", {nil, "Kept lines.", 5}},
    {"---\ndescription:\n  Under the key.\n---\n", {nil, "Under the key.", 4}},
    {"---\ndescription: Starts here\n  and goes on.\n---\n", {nil, "Starts here and goes on.", 4}},
    {"---\ndescription: >\n  One.\n\n  Two.\n---\n", {nil, "One. Two.", 6}},
    {"---\ndescription: >\n  # not a comment in YAML, dropped here\n  kept\n---\n", {nil, "kept", 5}},
    # The first of each wins; other keys, nested keys and lists are let by.
    {"---\nname: first\nname: second\n---\n", {"first", nil, 4}},
    {"---\nmetadata:\n  name: nested\n  description: nested\nname: top\n---\n", {"top", nil, 6}},
    {"---\nallowed-tools:\n- Read\n- Bash\nname: x\nlicense: MIT\n---\n", {"x", nil, 7}},
    # A version and a checksum under metadata, after the two keys, as
    # `aveline skill install` writes them: neither is taken for a word.
    {"---\nname: using-x\ndescription: Use when.\nmetadata:\n  version: \"1\"\n  checksum: sha256:ab12\n---\n\n# X\n",
     {"using-x", "Use when.", 7}},
    {"---\nName: capital\nDESCRIPTION: no\n---\n", {nil, nil, 4}},
    {"---\n  name: indented key\n---\n", {nil, nil, 3}},
    {"---\nname:x\n---\n", {nil, nil, 3}},
    {"---\nname\n---\n", {nil, nil, 3}},
    {"---\nname:\n---\n", {nil, nil, 3}},
    {"---\nname: \"\"\n---\n", {nil, nil, 3}},
    {"---\n: no key\n- name: in a list\n---\n", {nil, nil, 4}},
    # Odd values are words, never anything else.
    {"---\nname: true\ndescription: 42\n---\n", {"true", "42", 4}},
    {"---\nname: null\ndescription: [a, b]\n---\n", {"null", "[a, b]", 4}},
    {"---\nname: {a: 1}\ndescription: &anchor *alias !!python/object\n---\n",
     {"{a: 1}", "&anchor *alias !!python/object", 4}},
    {"---\nname: <script>alert(1)</script>\n---\n", {"<script>alert(1)</script>", nil, 3}},
    # Control and bidirectional characters are dropped.
    {"---\nname: a\u202Eb\u0007c\u200F\n---\n", {"abc", nil, 3}},
    {"---\nname: \u202E\n---\n", {nil, nil, 3}},
    # So are the invisible ones a path may not hold: the soft hyphen, the Arabic letter mark, the
    # zero-width space and joiners, the word joiner, a byte-order mark and the tag characters.
    {"---\nname: a\u00ADb\u061Cc\u200Bd\u200Ce\u200Df\u2060g\uFEFFh\n---\n", {"abcdefgh", nil, 3}},
    {"---\ndescription: safe\u{E0041}\u{E0042}\u{E007F} words\n---\n", {nil, "safe words", 3}},
    {"---\nname: \u200B\u2060\n---\n", {nil, nil, 3}}
  ]

  test "the table" do
    for {text, expected} <- @table, do: assert(read(text) == expected, inspect(text))
  end

  # The repository's own skills are what its deployer syncs to the page:
  # each is read as its folder's name and a one-line description.
  test "every skill of this repository reads as its folder's name, with a description" do
    folders = Path.wildcard(".claude/skills/*/SKILL.md")
    assert length(folders) > 10

    for path <- folders do
      folder = path |> Path.dirname() |> Path.basename()
      assert %Frontmatter{name: ^folder, description: description, lines: lines} = Frontmatter.parse(File.read!(path))
      assert is_binary(description) and String.starts_with?(description, "Use when"), path
      assert lines >= 4, path
    end
  end

  test "the using-aveline skill, as `aveline skill install` wrote it: its metadata is let by" do
    text = File.read!(".claude/skills/using-aveline/SKILL.md")
    assert %Frontmatter{name: "using-aveline", description: description, lines: 7} = Frontmatter.parse(text)
    assert String.starts_with?(description, "Use whenever you work in a project that has a .aveline file")
    assert String.ends_with?(description, "leaving what you found easier to find.")
    assert String.length(description) <= 400
    refute description =~ ": "
    refute description =~ "version"
    refute description =~ "checksum"
    # The page renders from the line after the frontmatter.
    assert text |> String.split("\n") |> Enum.drop(7) |> Enum.drop_while(&(&1 == "")) |> hd() == "# Using Aveline"
  end

  test "a name and a description are cut, not refused" do
    assert Frontmatter.max_name() == 200
    assert Frontmatter.max_description() == 1_024
    long = String.duplicate("é", 3_000)
    {name, description, 4} = read("---\nname: #{long}\ndescription: #{long}\n---\n")
    assert String.length(name) == 200
    assert String.length(description) == 1_024
  end

  test "text that is not UTF-8 has no frontmatter, and nothing raises" do
    assert read(<<"---\nname: caf", 0xE9, "\n---\n">>) == {nil, nil, 0}
    assert read(<<0xFF, 0xFE, 0, 0>>) == {nil, nil, 0}
    assert read(:binary.copy(<<0>>, 100)) == {nil, nil, 0}
  end

  test "a fence far from the top is not looked for; a long frontmatter within reach is read" do
    filler = fn n -> String.duplicate("other: x\n", n) end
    assert read("---\n" <> filler.(398) <> "name: near\n---\n") == {"near", nil, 401}
    assert read("---\n" <> filler.(5_000) <> "name: far\n---\n") == {nil, nil, 0}
  end

  test "every key is text: a frontmatter's keys never become atoms" do
    key = "frontmatter_key_#{System.unique_integer([:positive])}"
    assert read("---\n#{key}: #{key}\nname: x\n---\n") == {"x", nil, 4}
    assert_raise ArgumentError, fn -> String.to_existing_atom(key) end
  end

  test "random bytes and random text never raise" do
    :rand.seed(:exsss, {1, 2, 3})

    for _ <- 1..300 do
      bytes = :rand.bytes(:rand.uniform(200))
      assert %Frontmatter{} = Frontmatter.parse(bytes)
      assert %Frontmatter{} = Frontmatter.parse("---\n" <> bytes <> "\n---\n")

      words =
        for _ <- 1..:rand.uniform(40), into: "" do
          Enum.random([
            "name",
            "description",
            ":",
            " ",
            "\n",
            "---",
            ">",
            "|",
            "\"",
            "'",
            "#",
            "  ",
            "x",
            "\r",
            "\t",
            "-"
          ])
        end

      assert %Frontmatter{} = Frontmatter.parse("---\n" <> words)
    end
  end
end
