defmodule AvelineWeb.TitleTest do
  use ExUnit.Case, async: true

  alias AvelineWeb.Title

  # The owner's rule: inside a workspace the tab says the workspace's
  # name, then the section ("Oskol · Chat"); what is open in the section
  # is not in it. Every address of `Workspace.Route` (assets/src), by its
  # segments under /w/<slug>.
  @addresses [
    {[], "Oskol · Chat"},
    {["t", "12"], "Oskol · Chat"},
    {["releases"], "Oskol · Releases"},
    {["docs"], "Oskol · Docs"},
    {["docs", "tags"], "Oskol · Docs"},
    {["docs", "new"], "Oskol · Docs"},
    {["docs", "runbook"], "Oskol · Docs"},
    {["docs", "runbook", "v", "3"], "Oskol · Docs"},
    {["docs", "runbook", "history"], "Oskol · Docs"},
    {["docs", "runbook", "edit"], "Oskol · Docs"},
    {["docs", "views", "new"], "Oskol · Docs"},
    {["docs", "views", "open", "edit"], "Oskol · Docs"},
    {["docs", "queries"], "Oskol · Queries"},
    {["docs", "queries", "new"], "Oskol · Queries"},
    {["docs", "queries", "signups"], "Oskol · Queries"},
    {["docs", "queries", "signups", "edit"], "Oskol · Queries"},
    {["docs", "queries", "signups", "history"], "Oskol · Queries"},
    {["search"], "Oskol · Search"},
    {["team"], "Oskol · Team"},
    {["team", "0b6c-9f"], "Oskol · Team"},
    {["skills"], "Oskol · Skills"},
    {["skills", "db-migrations"], "Oskol · Skills"},
    {["settings"], "Oskol · Settings"},
    {["agent"], "Oskol · Settings"}
  ]

  test "a workspace's page: its name, then the section, at every address" do
    for {rest, title} <- @addresses do
      assert Title.workspace("Oskol", rest) == title, inspect(rest)
    end
  end

  test "every section has an address in the table" do
    sections = for {rest, _} <- @addresses, {:ok, section} = Title.section(rest), uniq: true, do: section
    assert Enum.sort(sections) == Enum.sort([:chat, :search, :releases, :docs, :queries, :team, :skills, :settings])
  end

  test "an address no section owns says only Aveline (the app says whether it is a page)" do
    for rest <- [
          ["nope"],
          ["anything", "below"],
          ["t"],
          ["t", "1", "2"],
          ["releases", "v1"],
          ["team", "a", "b"],
          ["skills", "a", "b"],
          ["search", "x"],
          ["settings", "x"],
          ["agent", "x"],
          ["knowledge"]
        ] do
      assert Title.workspace("Oskol", rest) == "Aveline", inspect(rest)
    end
  end

  test "the name is the workspace's, as written, and is not cut" do
    long = String.duplicate("N", 200)
    assert Title.workspace("Oskol Mining", []) == "Oskol Mining · Chat"
    assert Title.workspace(long, ["releases"]) == long <> " · Releases"
    assert Title.workspace("A · B <b>", ["team"]) == "A · B <b> · Team"
  end

  # The tab says the name with its first letter in upper case: the first
  # code point upper-cased when that is one code point, the rest as
  # written. The same rows as assets/tests/RouteTest.elm.
  @names [
    {"oskol", "Oskol"},
    {"aveline", "Aveline"},
    {"iOS club", "IOS club"},
    {"Oskol", "Oskol"},
    {"OSKOL", "OSKOL"},
    {"o", "O"},
    {"", ""},
    {"9 lives", "9 lives"},
    {"🚀 rockets", "🚀 rockets"},
    {"-dash", "-dash"},
    {" space", " space"},
    {"(paren)", "(paren)"},
    {"élan", "Élan"},
    {"e\u{301}lan", "E\u{301}lan"},
    {"ñu", "Ñu"},
    {"жук", "Жук"},
    {"ωmega", "Ωmega"},
    {"ǆ", "Ǆ"},
    {"ıstanbul", "Istanbul"},
    {"𐐨x", "𐐀x"},
    {"ßeta", "ßeta"},
    {"ŉ", "ŉ"},
    {"ﬁsh", "ﬁsh"},
    {"日本", "日本"}
  ]

  test "the name's first letter is in upper case, the rest as written" do
    for {name, said} <- @names do
      assert Title.workspace(name, []) == said <> " · Chat", inspect(name)
    end
  end

  test "outside a workspace the titles are as they were" do
    assert Title.home() == "Aveline"
    assert Title.new_workspace() == "New workspace · Aveline"
    assert Title.log_in() == "Log in · Aveline"
    assert Title.join("Oskol") == "Join Oskol · Aveline"
    assert Title.not_found() == "Not found · Aveline"
  end
end
