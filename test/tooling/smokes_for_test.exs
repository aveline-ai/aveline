defmodule Aveline.Tooling.SmokesForTest do
  @moduledoc """
  `bin/smokes-for`: which smokes a diff touches, by its four rules (a
  smoke's own folder, an id on a changed Elm line, a page with three of a
  smoke's ids, a shared file), and nothing for a change no smoke covers.
  In a scratch world (`Aveline.ToolingScratch`) whose one smoke selects
  #signin-email, #signin-send and #signin-code.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  alias Aveline.ToolingScratch, as: S

  @page """
  module Page.Login exposing (view)
  view = [ id "signin-email", id "signin-send", id "signin-code", text "Sign in" ]
  """

  setup do
    s = S.new!()
    S.write!(s, "assets/src/Page/Login.elm", @page)
    S.write!(s, "assets/src/Page/Other.elm", "module Page.Other exposing (view)\nview = id \"other-thing\"\n")
    S.commit!(s, "pages")
    S.git!(s.checkout, ["push", "-q", "origin", "v2"])
    %{s: s, base: S.head(s)}
  end

  defp smokes_for(s, base) do
    {out, 0} = S.run(s, "bin/smokes-for", ["-v", base])
    out |> String.split("\n", trim: true) |> Enum.reject(&String.starts_with?(&1, "  "))
  end

  test "a change no smoke covers touches none", %{s: s, base: base} do
    S.write!(s, "lib/aveline/thing.ex", "x")
    S.write!(s, "assets/src/Page/Other.elm", "module Page.Other exposing (view)\nview = id \"other-thing-2\"\n")
    S.write!(s, "docs/notes.md", "x")
    assert smokes_for(s, base) == []
  end

  test "1. the smoke's own folder", %{s: s, base: base} do
    S.write!(s, "playwright/test-signin/test.js", "// changed\n")
    assert smokes_for(s, base) == ["test-signin"]
  end

  test "2. a changed Elm line carrying an id the smoke selects", %{s: s, base: base} do
    S.write!(s, "assets/src/Ui/Thing.elm", "module Ui.Thing exposing (x)\nx = id \"signin-send\"\n")
    assert smokes_for(s, base) == ["test-signin"]
  end

  test "3. a page that holds three of the smoke's ids, whatever line changed", %{s: s, base: base} do
    S.write!(s, "assets/src/Page/Login.elm", @page <> "-- a layout change, no id on this line\n")
    assert smokes_for(s, base) == ["test-signin"]
  end

  test "4. a shared file", %{s: s, base: base} do
    for path <- ~w(assets/src/Main.elm assets/css/parts/03-shell.css assets/js/app.js lib/aveline_web/router.ex
                   lib/aveline/sign_in/rules.ex priv/repo/migrations/20261215000000_create_aveline.exs config/dev.exs
                   mix.lock playwright/lib/guard.js bin/check bin/smoke-dbs) do
      S.write!(s, path, "changed\n")
      assert smokes_for(s, base) == ["test-signin"], path
      File.rm!(Path.join(s.checkout, path))
    end

    S.write!(s, "playwright/lanes.txt", "# a new comment\n1 test-signin\n")
    assert smokes_for(s, base) == ["test-signin"]
  end

  test "5. the chat's server, the web edge or the client: test-chat", %{s: s} do
    S.write!(s, "playwright/lanes.txt", "1 test-signin\n1 test-chat\n")
    S.write!(s, "playwright/test-chat/test.js", "// the chat\n")
    S.commit!(s, "the chat's smoke")
    base = S.head(s)

    for path <-
          ~w(lib/aveline/chat/store.ex lib/aveline/cards/rules.ex lib/aveline_web/chat/reply.ex assets/src/Workspace/Page.elm) do
      S.write!(s, path, "x")
      assert "test-chat" in smokes_for(s, base), path
      S.git!(s.checkout, ["checkout", "-q", "--", "."])
      S.git!(s.checkout, ["clean", "-qfd"])
    end

    S.write!(s, "lib/aveline/thing.ex", "x")
    refute "test-chat" in smokes_for(s, base)
  end

  test "6. the docs' or queries' server, the web edge or the client: test-docs", %{s: s} do
    S.write!(s, "playwright/lanes.txt", "1 test-signin\n1 test-docs\n")
    S.write!(s, "playwright/test-docs/test.js", "// the docs\n")
    S.commit!(s, "the docs' smoke")
    base = S.head(s)

    for path <-
          ~w(lib/aveline/docs/rules.ex lib/aveline/queries.ex lib/aveline_web/x.ex assets/src/Workspace/DocsPane.elm) do
      S.write!(s, path, "x")
      assert "test-docs" in smokes_for(s, base), path
      S.git!(s.checkout, ["checkout", "-q", "--", "."])
      S.git!(s.checkout, ["clean", "-qfd"])
    end

    S.write!(s, "lib/aveline/chat/store.ex", "x")
    refute "test-docs" in smokes_for(s, base)
  end

  test "8. people's photos, the files, the web edge or the client: test-photos", %{s: s} do
    S.write!(s, "playwright/lanes.txt", "1 test-signin\n1 test-photos\n")
    S.write!(s, "playwright/test-photos/test.js", "// the photos\n")
    S.commit!(s, "the photos' smoke")
    base = S.head(s)

    for path <-
          ~w(lib/aveline/photos/jpeg.ex lib/aveline/photos.ex lib/aveline/files/store.ex lib/aveline_web/x.ex assets/src/Photo.elm) do
      S.write!(s, path, "x")
      assert "test-photos" in smokes_for(s, base), path
      S.git!(s.checkout, ["checkout", "-q", "--", "."])
      S.git!(s.checkout, ["clean", "-qfd"])
    end

    S.write!(s, "lib/aveline/chat/store.ex", "x")
    refute "test-photos" in smokes_for(s, base)
  end

  test "9. who is online, the channels, their client: test-online", %{s: s} do
    S.write!(s, "playwright/lanes.txt", "1 test-signin\n1 test-online\n")
    S.write!(s, "playwright/test-online/test.js", "// who is online\n")
    S.commit!(s, "the smoke of who is online")
    base = S.head(s)

    for path <-
          ~w(lib/aveline/online.ex lib/aveline/online/rules.ex lib/aveline_web/channels/me_channel.ex
             assets/js/workspace/workspace.js assets/src/Workspace/Online.elm assets/src/Ui/Person.elm) do
      S.write!(s, path, "x")
      assert "test-online" in smokes_for(s, base), path
      S.git!(s.checkout, ["checkout", "-q", "--", "."])
      S.git!(s.checkout, ["clean", "-qfd"])
    end

    S.write!(s, "assets/src/Photo.elm", "x")
    refute "test-online" in smokes_for(s, base)
  end

  test "10. the search, the Desk and what it is drawn with: test-search", %{s: s} do
    S.write!(s, "playwright/lanes.txt", "1 test-signin\n1 test-search\n")
    S.write!(s, "playwright/test-search/test.js", "// the Search Desk\n")
    S.commit!(s, "the smoke of the Search Desk")
    base = S.head(s)

    for path <-
          ~w(lib/aveline/search.ex lib/aveline/search/rules.ex lib/aveline/chat/store/message_search.ex
             lib/aveline/docs/search.ex assets/js/workspace/workspace.js assets/src/Workspace/Search/Desk.elm
             assets/src/Workspace/Page.elm assets/src/Ui/TwoPane.elm) do
      S.write!(s, path, "x")
      assert "test-search" in smokes_for(s, base), path
      S.git!(s.checkout, ["checkout", "-q", "--", "."])
      S.git!(s.checkout, ["clean", "-qfd"])
    end

    S.write!(s, "assets/src/Photo.elm", "x")
    refute "test-search" in smokes_for(s, base)
  end

  test "a smoke not in lanes.txt is never picked", %{s: s, base: base} do
    S.write!(s, "playwright/test-other/test.js", "page.click('#signin-email')\n")
    assert smokes_for(s, base) == []
  end
end
