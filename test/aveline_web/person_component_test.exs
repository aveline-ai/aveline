defmodule AvelineWeb.PersonComponentTest do
  @moduledoc """
  One component shows a person (`Ui.Person`, docs/client.md, "A person's
  photo"): their picture, their initial, the card under a mouse. A place
  that shows one says who and how large. So no other file draws a person's
  `<img>`, marks or styles a picture of one, or builds a photo's address:
  this reads the source and fails on the place that begins to.
  """
  use ExUnit.Case, async: true

  @component "assets/src/Ui/Person.elm"

  defp sources(glob), do: for(file <- Path.wildcard(glob), do: {file, File.read!(file)})
  defp holding(sources, pattern), do: for({file, text} <- sources, text =~ pattern, do: file)

  # Elm's comments go, so that words about a thing are not the thing.
  defp elm do
    for {file, text} <- sources("assets/src/**/*.elm"),
        do: {file, text |> String.replace(~r/\{-.*?-\}/s, "") |> String.replace(~r/^\s*--.*$/m, "")}
  end

  test "only the component marks a person: their picture, their colour, and what opens their card" do
    assert holding(elm(), ~r/"data-(person|photo|hovers|hovers-name)"|av-av-photo|is-hue-/) == [@component]

    # The reader's own picture while it is being framed is no photo of
    # theirs yet: a canvas drawn at the sizes they will have.
    assert holding(elm(), ~r/is-person/) == ["assets/src/Photo.elm", @component]
  end

  test "a photo's address is built in two places, for the component: someone's in a workspace, and one's own" do
    assert holding(elm(), ~r{/photo/"}) == ["assets/src/Session.elm", "assets/src/Workspace/Page.elm"]
    {_, page} = Enum.find(elm(), fn {file, _} -> file == "assets/src/Workspace/Page.elm" end)
    assert length(String.split(page, ~s(/photo/"))) == 2
  end

  test "no `<img>` outside the component is a person's" do
    images = for {file, text} <- elm(), [_, args] <- Regex.scan(~r/\bimg\s*\[(.*?)\]/s, text), do: {file, args}

    assert images |> Enum.map(&elem(&1, 0)) |> Enum.uniq() |> Enum.sort() == [
             "assets/src/Photo.elm",
             "assets/src/Ui/Logo.elm",
             @component,
             "assets/src/Ui/Shell.elm",
             "assets/src/Workspace/Page.elm",
             "assets/src/Workspace/Review.elm",
             "assets/src/Workspace/Viewer.elm"
           ]

    for {file, args} <- images,
        file != @component,
        do: refute(args =~ ~r/faces|photoUrl|person|\.photo/i, "#{file} draws a person itself: use Ui.Person")
  end

  test "the mouse over a person is followed in one script, and they are lit by no style" do
    scripts = sources("assets/js/**/*.js")
    assert holding(scripts, ~r/data-hovers|dataset\.hovers/) == ["assets/js/person/hover.js"]
    assert holding(sources("assets/css/**/*.css"), ~r/\.av-av[^{},]*:hover/) == []
  end
end
