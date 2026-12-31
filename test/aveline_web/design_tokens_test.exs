defmodule AvelineWeb.DesignTokensTest do
  @moduledoc """
  Colour goes through the semantic tokens (docs/design-system.md): a rule
  names what a colour is FOR (`var(--surface-raised)`, `var(--fg-muted)`),
  never the colour, so the palette is one file. One scheme: dark, in
  Aveline v1's palette (decision 15). ermwut's design-token test, made simpler (its ratchet of
  ceilings is not needed while every ceiling is zero):

    * every part is imported by app.css and opens with its anchor once;
    * no part but the tokens writes a colour literal or names a primitive;
    * one scheme: no `light-dark()`, no `data-theme`, no `data-scheme`,
      no `prefers-color-scheme` anywhere in the sheet, the Elm or the JS;
    * the pairs that carry words have the contrast they need (WCAG 2.2:
      4.5 to 1 for text, 7 for body text on its grounds, 3 for the
      primary button's bold label and the bell's count);
    * every custom property a part reads is defined by a part (the
      workspace's sheet, 05-workspace, lifted from the Workshop, reads the
      tokens by their names: a missing one would draw nothing, silently);
    * no Elm file writes a colour; tooltips are `data-tip`, never `title`.
  """
  use ExUnit.Case, async: true

  @parts Path.wildcard("assets/css/parts/*.css") |> Enum.sort()
  @tokens "assets/css/parts/01-tokens.css"
  @literal ~r/#[0-9a-fA-F]{3,8}\b|\b(?:rgba?|hsla?|oklch|oklab|lab|lch)\(|:\s*(?:white|black|red|blue|green|gray|grey)\s*[;}]/
  @primitive ~r/var\(--(?:white|black|ink-[a-z-]+|paper(?:-[a-z-]+)?|hue-[a-z-]+|person-[a-z]+)\)/

  defp strip_comments(css), do: Regex.replace(~r{/\*.*?\*/}s, css, "")

  test "every part is imported, in order, and opens with its anchor" do
    app = File.read!("assets/css/app.css")

    for part <- @parts do
      name = Path.basename(part)
      assert app =~ ~s(@import "./parts/#{name}";), "#{name} is not imported by app.css"
      [_, area] = Regex.run(~r/^\d+-(.+)\.css$/, name)
      anchor = "========== #{area}"
      assert length(String.split(File.read!(part), anchor)) == 2, "#{name} must open with its anchor once"
    end
  end

  test "no part but the tokens writes a colour or names a primitive" do
    for part <- @parts, part != @tokens do
      css = part |> File.read!() |> strip_comments()
      assert Regex.scan(@literal, css) == [], "#{part} writes a colour literal: #{inspect(Regex.scan(@literal, css))}"
      assert Regex.scan(@primitive, css) == [], "#{part} names a primitive: #{inspect(Regex.scan(@primitive, css))}"
    end
  end

  test "one scheme: nothing chooses between light and dark" do
    sources =
      @parts ++
        Path.wildcard("assets/src/**/*.elm") ++ Path.wildcard("assets/js/**/*.js") ++ ["lib/aveline_web/shell.ex"]

    for file <- sources do
      text = File.read!(file)

      for pattern <- [~r/light-dark\(/, ~r/data-theme/, ~r/data-scheme/, ~r/prefers-color-scheme/] do
        refute text =~ pattern, "#{file} chooses a scheme: #{inspect(Regex.source(pattern))}"
      end
    end

    assert File.read!(@tokens) =~ "color-scheme: dark;"
  end

  # {words, ground, at least}
  @pairs [
    {"--fg", "--surface-page", 7.0},
    {"--fg", "--surface-raised", 7.0},
    {"--fg", "--surface-sunken", 7.0},
    {"--fg-strong", "--surface-page", 7.0},
    {"--fg-secondary", "--surface-raised", 4.5},
    {"--fg-muted", "--surface-page", 4.5},
    {"--fg-muted", "--surface-raised", 4.5},
    {"--fg-hint", "--surface-page", 4.5},
    {"--fg-hint", "--surface-raised", 4.5},
    {"--link", "--surface-page", 4.5},
    {"--link", "--surface-raised", 4.5},
    {"--fg-error", "--surface-page", 4.5},
    {"--success-fg", "--surface-raised", 4.5},
    {"--warning-fg", "--surface-page", 4.5},
    {"--fg-on-accent", "--accent", 4.5},
    {"--fg-on-notice", "--notice", 4.5},
    {"--fg-on-inverse", "--surface-inverse", 7.0},
    {"--fg-on-person", "--person-0", 4.5},
    {"--fg-on-person", "--person-1", 4.5},
    {"--fg-on-person", "--person-2", 4.5},
    {"--fg-on-person", "--person-3", 4.5},
    {"--fg-on-person", "--person-4", 4.5},
    {"--fg-on-person", "--person-5", 4.5},
    {"--code-fg", "--code-bg", 7.0},
    {"--fg-on-primary", "--surface-primary", 3.0},
    {"--fg-on-danger", "--danger", 3.0}
  ]

  test "the pairs that carry words have their contrast" do
    css = @tokens |> File.read!() |> strip_comments()

    values =
      for [_, name, value] <- Regex.scan(~r/(--[a-z0-9-]+):\s*([^;]+);/, css), into: %{}, do: {name, String.trim(value)}

    for {words, ground, least} <- @pairs do
      ratio = contrast(hex(values, words), hex(values, ground))
      assert ratio >= least, "#{words} on #{ground}: #{Float.round(ratio, 2)} to 1, under #{least}"
    end
  end

  defp hex(values, name) do
    case values[name] do
      "var(" <> rest -> hex(values, String.trim_trailing(rest, ")"))
      "#" <> digits when byte_size(digits) == 6 -> digits
      other -> flunk("#{name} is #{inspect(other)}, not a solid colour")
    end
  end

  defp contrast(a, b) do
    [la, lb] = [luminance(a), luminance(b)] |> Enum.sort(:desc)
    (la + 0.05) / (lb + 0.05)
  end

  defp luminance(digits) do
    [r, g, b] =
      for i <- [0, 2, 4] do
        c = String.to_integer(binary_part(digits, i, 2), 16) / 255
        if c <= 0.03928, do: c / 12.92, else: :math.pow((c + 0.055) / 1.055, 2.4)
      end

    0.2126 * r + 0.7152 * g + 0.0722 * b
  end

  # Set by a script, not a sheet, and read with a fallback: the visual
  # viewport's height and where it starts (assets/js/workspace/workspace.js),
  # and the height of a grid's note while it is written on a phone
  # (assets/js/workspace/workspace_viewer.js).
  @set_by_script ~w(--av-vh --av-vo --av-note-h)

  test "every custom property a part reads is defined by a part" do
    css = @parts |> Enum.map(&File.read!/1) |> Enum.join("\n") |> strip_comments()
    defined = for [_, name] <- Regex.scan(~r/(--[a-z0-9-]+)\s*:/, css), into: MapSet.new(), do: name
    read = for [_, name] <- Regex.scan(~r/var\((--[a-z0-9-]+)/, css), into: MapSet.new(), do: name

    missing = read |> MapSet.difference(defined) |> MapSet.difference(MapSet.new(@set_by_script)) |> Enum.sort()
    assert missing == [], "read but defined by no part: #{inspect(missing)}"
  end

  test "no Elm file writes a colour, and none uses a title for a tip" do
    for file <- Path.wildcard("assets/src/**/*.elm") do
      elm = File.read!(file)
      refute elm =~ ~r/"#[0-9a-fA-F]{3,8}"|"rgba?\(/, "#{file} writes a colour"
      refute elm =~ ~r/\bAttr\.title\b|Html\.Attributes\.title\b|attribute "title"/, "#{file} uses title: use data-tip"
    end

    for part <- @parts,
        do: refute(File.read!(part) =~ ~r/\[title\]|attr\(title\)/, "#{part} draws a tooltip of its own")
  end
end
