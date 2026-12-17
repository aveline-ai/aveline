defmodule AvelineWeb.Overlays do
  @moduledoc """
  The overlay catalogue (ermwut's idea, docs/testing.md "Overlays"): every
  place the Elm draws something that covers the page -- a `Ui.Dialog`
  call, or a class the stylesheet makes `position: fixed; inset: 0` -- by
  file and top-level function, with what opens it.
  `test/aveline_web/overlays_test.exs` scans the source (`scan/1`) and
  fails on a site no one has classified, so whoever adds an overlay says
  what opens it. None may open by itself on account data: every site here
  is `:tapped` (a tap or a key opens it) or `:address` (the address asks
  for it).
  """

  @doc "Every overlay site, as `{\"<file>:<function>\", kind, what opens it}`."
  @spec sites() :: [{String.t(), :tapped | :address, String.t()}]
  def sites do
    [
      {"assets/src/Ui/Shell.elm:scrim", :tapped,
       "the menus' clear layer (the workspace switcher, the account menu): a tap on their button"},
      {"assets/src/Ui/Shell.elm:narrow", :tapped,
       "the phone's drawer (the workspace's menu) and its scrim: a tap on the slim bar's menu button (Escape, a tap beside it or a section closes it)"},
      {"assets/src/Main.elm:view", :tapped, "the sign-in dialog: Log in in the account menu"},
      {"assets/src/Photo.elm:sheet", :tapped,
       "the reader's own photo: a file they chose after Add a photo in the account menu, or Remove photo there"},
      {"assets/src/Workspace/Viewer.elm:view", :tapped,
       "the image viewer, full screen: a tap on an image or a grid's cell in a thread"},
      {"assets/src/Workspace/Bell.elm:view", :tapped,
       "the bell's panel and the clear layer under it: a tap on the bar's bell"},
      {"assets/src/Workspace/Page.elm:reactPicker", :tapped,
       "the reactions over the composer and the clear layer under them: a tap on a message's react control"},
      {"assets/src/Workspace/PersonCard.elm:view", :tapped,
       "a person's card: a tap on their picture or their name in a thread, with the layer under it; a mouse at rest on a person, without it"},
      {"assets/src/Workspace/DocsMenus.elm:scrim", :tapped,
       "the clear layer under the Docs menus: a tap on the rail's title (the views), on Filter (the tags) or on a board card's Move to"}
    ]
  end

  @doc """
  The overlay sites in the source under `root`, as `"<file>:<function>"`:
  a call of `Dialog.view`, or a class the sheet (app.css and the parts it
  imports) makes `position: fixed; inset: 0` (the last class of a rule's
  selector). The dialog component itself is its callers' site.
  """
  @spec scan(String.t()) :: [String.t()]
  def scan(root) do
    css = root |> Path.join("assets/css/app.css") |> sheet() |> String.replace(~r{/\*.*?\*/}s, "")

    classes =
      for [_, selector, body] <- Regex.scan(~r/([^{}]+)\{([^{}]*)\}/, css),
          body =~ ~r/position:\s*fixed/,
          body =~ ~r/(^|[;\s])inset:\s*0/,
          part <- String.split(selector, ","),
          last = part |> String.trim() |> String.split(~r/\s+/) |> List.last(),
          [_, class] <- Regex.scan(~r/\.([A-Za-z0-9_-]+)/, last || "") |> Enum.take(-1),
          uniq: true,
          do: class

    for file <- Path.wildcard(Path.join(root, "assets/src/**/*.elm")),
        relative = Path.relative_to(file, root),
        relative != "assets/src/Ui/Dialog.elm",
        site <- sites_in(relative, File.read!(file), classes),
        uniq: true,
        do: site
  end

  # The sheet with every `@import "./..."` it names read in place.
  defp sheet(path) do
    dir = Path.dirname(path)

    Regex.replace(~r/@import "(\.[^"]+)";/, File.read!(path), fn _, relative ->
      sheet(Path.join(dir, relative))
    end)
  end

  defp sites_in(file, source, classes) do
    {sites, _} =
      source
      |> String.split("\n")
      |> Enum.reduce({[], nil}, fn line, {sites, fun} ->
        fun =
          case Regex.run(~r/^([a-z][A-Za-z0-9_']*)(\s[^=:]*)?\s=(\s|$)/, line) do
            [_, name | _] -> name
            _ -> fun
          end

        covers? =
          not (line =~ ~r/^\s*--/) and
            (Regex.match?(~r/\bDialog\.view\b/, line) or
               Enum.any?(classes, &Regex.match?(~r/["\s]#{Regex.escape(&1)}["\s]/, line)))

        if covers?, do: {["#{file}:#{fun}" | sites], fun}, else: {sites, fun}
      end)

    sites
  end
end
