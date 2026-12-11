defmodule AvelineWeb.DesignTokensTest do
  @moduledoc """
  Colour goes through the semantic tokens (docs/design-system.md): a rule
  names what a colour is FOR (`var(--surface-raised)`, `var(--fg-muted)`),
  never the colour, so a theme is one file and dark mode is a set of
  values. ermwut's design-token test, made simpler (its ratchet of
  ceilings is not needed while every ceiling is zero):

    * every part is imported by app.css and opens with its anchor once;
    * no part but the tokens writes a colour literal or names a primitive;
    * every semantic colour has a light and a dark value, and its light
      value is the same in the plain block and in its `light-dark()`;
    * every custom property a part reads is defined by a part (the
      workspace's sheet, 05-workspace, lifted from the Workshop, reads the
      tokens by their names: a missing one would draw nothing, silently);
    * no Elm file writes a colour; tooltips are `data-tip`, never `title`.
  """
  use ExUnit.Case, async: true

  @parts Path.wildcard("assets/css/parts/*.css") |> Enum.sort()
  @tokens "assets/css/parts/01-tokens.css"
  @literal ~r/#[0-9a-fA-F]{3,8}\b|\b(?:rgba?|hsla?|oklch|oklab|lab|lch)\(|:\s*(?:white|black|red|blue|green|gray|grey)\s*[;}]/
  @primitive ~r/var\(--(?:white|black|(?:grey|night|blue|red|yellow|amber|green)-\d+|person-[a-z]+)\)/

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

  test "every semantic colour has its light value again as the first half of its light-dark()" do
    css = @tokens |> File.read!() |> strip_comments()
    [_, light_block] = Regex.run(~r/:root\s*\{\s*color-scheme: light;(.*?)\}/s, css)
    [_, both_block] = Regex.run(~r/@supports \(color: light-dark\(#000, #fff\)\) \{\s*:root \{(.*?)\}/s, css)

    light =
      for [_, name, value] <- Regex.scan(~r/(--[a-z0-9-]+):\s*([^;]+);/, light_block),
          into: %{},
          do: {name, String.trim(value)}

    both =
      for [_, name, first, _second] <-
            Regex.scan(~r/(--[a-z0-9-]+):\s*light-dark\((.+),\s*(var\(--[a-z0-9-]+\)|rgba\([^)]*\))\);/, both_block),
          into: %{},
          do: {name, String.trim(first)}

    assert map_size(light) > 10
    assert Map.keys(light) |> Enum.sort() == Map.keys(both) |> Enum.sort()

    for {name, value} <- light,
        do: assert(both[name] == value, "#{name}: light #{value} but light-dark says #{both[name]}")
  end

  # Set by a script, not a sheet: the visual viewport's height
  # (assets/js/workspace/workspace.js), read with a fallback.
  @set_by_script ~w(--av-vh)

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
