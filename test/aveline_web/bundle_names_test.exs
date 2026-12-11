defmodule AvelineWeb.BundleNamesTest do
  @moduledoc """
  The workspace's page was lifted from the Workshop and renamed in one
  scripted pass (`ws-`/`workshop-` -> `av-`, `workshop:` topics -> the
  workspace's `w:<id>`; docs/client.md). The built bundles must carry no
  trace of the old names where they would matter: a class, an id, a custom
  property, a custom element, a storage key or a socket topic.

  Reads what `mix assets.build` wrote (bin/check builds the assets before
  the Elixir suite).
  """
  use ExUnit.Case, async: true

  @js "priv/static/assets/js/app.js"
  @css "priv/static/assets/css/app.css"

  # A class, id, custom property or element named `workshop-...` or
  # `ws-...` (`ws-` alone, not inside a longer name like `av-ws-btn`), and
  # a `workshop:` topic.
  @old [
    {~r/workshop-/i, "a workshop- name"},
    {~r/workshop:/i, "a workshop: topic"},
    {~r/(?<![A-Za-z0-9_-])ws-[a-z]/, "a ws- name"},
    {~r/\.ws(?![A-Za-z0-9_-])/, "the old page class .ws"}
  ]

  for {path, kind} <- [{@js, "script"}, {@css, "stylesheet"}] do
    test "the built #{kind} names nothing of the Workshop's" do
      assert File.exists?(unquote(path)), "#{unquote(path)} is missing: run mix assets.build"
      text = File.read!(unquote(path))

      for {pattern, what} <- @old do
        found = Regex.scan(~r/.{0,30}#{Regex.source(pattern)}.{0,30}/, text) |> Enum.take(5)
        assert found == [], "#{unquote(path)} has #{what}: #{inspect(found)}"
      end
    end
  end

  test "the workspace's topics are built from its id, and nothing else is joined" do
    js = File.read!("assets/js/workspace/workspace.js")
    assert js =~ "`${topic}:lobby`"
    assert js =~ "`${topic}:t:${threadId}`"
    assert js =~ ~S"/^w:[0-9A-Za-z-]{1,64}$/"
  end
end
