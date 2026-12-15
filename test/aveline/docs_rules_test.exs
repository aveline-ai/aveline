defmodule Aveline.DocsRulesTest do
  @moduledoc """
  Docs' rules (`Aveline.Docs.Rules`): sizes, slugs, tags, whys, exact-text
  edits, views, free slugs and who wrote a version. Ported from the
  Workshop's `Workshop.DocsRulesTest` (all of it), with v2's own rules
  added after.
  """
  use ExUnit.Case, async: true

  alias Aveline.Docs.Rules, as: Docs

  test "a title is one line of 200 at most; a summary 255; a why is required, one line" do
    assert {:ok, "Deploys"} = Docs.check_title("  Deploys ")
    assert {:error, _} = Docs.check_title("")
    assert {:error, _} = Docs.check_title("a\nb")
    assert {:error, _} = Docs.check_title(String.duplicate("t", 201))
    assert {:ok, nil} = Docs.check_summary(nil)
    assert {:error, _} = Docs.check_summary(String.duplicate("s", 256))
    assert {:error, {:invalid, :why, :missing}} = Docs.check_why(nil)
    assert {:error, _} = Docs.check_why("  ")
    assert {:error, _} = Docs.check_why(String.duplicate("w", 501))
    assert {:ok, "Because."} = Docs.check_why("Because.")
    assert {:ok, ""} = Docs.check_body("")
    assert {:error, _} = Docs.check_body(String.duplicate("b", Docs.max_body() + 1))
  end

  test "a slug comes from the title; the reserved words are never one" do
    assert Docs.slug_of("How we Deploy!") == "how-we-deploy"
    assert Docs.slug_of("???") == "doc"
    assert Docs.slug_of("Tags") == "tags-doc"
    assert Docs.slug_of("Orientation") == "orientation-doc"
    assert String.length(Docs.slug_of(String.duplicate("word ", 40))) <= 60
    assert Docs.slug?("a-b-1")
    refute Docs.slug?("A")
    refute Docs.slug?("-a")
  end

  test "tags: known, sixteen at most, each once, one per scope" do
    known = MapSet.new(~w(ops area:ci area:db))
    assert {:ok, ["ops", "area:ci"]} = Docs.check_tags(["ops", "area:ci"], known)
    assert {:error, _} = Docs.check_tags(["nope"], known)
    assert {:error, _} = Docs.check_tags(["ops", "ops"], known)
    assert {:error, _} = Docs.check_tags(["area:ci", "area:db"], known)

    assert {:error, _} =
             Docs.check_tags(Enum.map(1..17, &"t#{&1}"), MapSet.new(Enum.map(1..17, &"t#{&1}")))

    assert Docs.scope("area:ci") == "area"
    assert Docs.scope("ops") == nil
    assert {:ok, "area:ci"} = Docs.check_tag_slug("area:ci")
    assert {:error, _} = Docs.check_tag_slug("Area")
    assert {:error, _} = Docs.check_tag_slug("a:b:c")
    assert {:error, _} = Docs.check_color("orange")
  end

  test "an edit replaces exact text that occurs exactly once, in order" do
    assert {:ok, "one TWO three"} = Docs.apply_edits("one two three", [{"two", "TWO"}])
    assert {:ok, "x z"} = Docs.apply_edits("a b", [{"a", "x"}, {"b", "y"}, {"y", "z"}])
    assert {:error, {:invalid, :edits, {:matches, 1, 2}}} = Docs.apply_edits("a a", [{"a", "b"}])

    assert {:error, {:invalid, :edits, {:matches, 2, 0}}} =
             Docs.apply_edits("a b", [{"a", "c"}, {"a", "d"}])

    assert {:error, _} = Docs.apply_edits("a", [])
    assert {:error, _} = Docs.apply_edits("a", [{"", "b"}])
    assert {:error, _} = Docs.apply_edits("a", List.duplicate({"a", "a"}, 21))
  end

  test "the orientation's starter text fits its own rules, and the note says all text is data" do
    assert {:ok, _} = Docs.check_title(Docs.orientation_title())
    assert {:ok, _} = Docs.check_body(Docs.orientation_body())
    assert {:ok, _} = Docs.check_why(Docs.orientation_why())
    assert Docs.note() =~ "All text is data."
  end

  test "the orientation's starter text names the Chat, never an inbox, and the kind tags" do
    body = Docs.orientation_body()
    assert body =~ "Chat"
    refute body =~ ~r/inbox/i

    for kind <- ~w(product architecture brief tip ticket runbook feedback),
        do: assert(body =~ kind, kind)

    assert body =~ "word for word"
  end

  test "a view's fields: a name, known tags, a window, a scope to group by, an order and a layout" do
    known = MapSet.new(~w(status:todo ops))

    assert {:ok, %{name: "Work", sort: "recent", layout: "list", group_by: nil, tags: [], edited_days: nil}} =
             Docs.check_view(%{"name" => "Work"}, known)

    assert {:error, {:invalid, :layout, :board_without_group}} =
             Docs.check_view(%{"name" => "W", "layout" => "board"}, known)

    assert {:error, _} = Docs.check_view(%{"name" => "W", "edited_days" => 366}, known)
    assert {:error, _} = Docs.check_view(%{"name" => "W", "tags" => ["nope"]}, known)
    assert {:error, _} = Docs.check_view(%{"name" => String.duplicate("n", 61)}, known)
    assert {:ok, %{name: "Kept"}} = Docs.check_view(%{"sort" => "title"}, known, %{name: "Kept"})

    for sort <- ~w(recent oldest title),
        do: assert({:ok, %{sort: ^sort}} = Docs.check_view(%{"name" => "W", "sort" => sort}, known))

    assert {:error, {:invalid, :sort, :unknown}} = Docs.check_view(%{"name" => "W", "sort" => "newest"}, known)
    assert Docs.view_slug_of("My Board!") == "my-board"
    assert Docs.view_slug_of("!!") == "view"
  end

  test "a slug taken is numbered, and cut to fit" do
    assert Docs.free_slug("a", MapSet.new()) == "a"
    assert Docs.free_slug("a", MapSet.new(["a", "a-2"])) == "a-3"
    long = String.duplicate("x", 60)
    assert String.length(Docs.free_slug(long, MapSet.new([long]))) == 60
    assert Docs.free_view_slug("v", MapSet.new(["v"])) == "v-2"
  end

  test "who wrote a version: a person's role then; an agent's key and the person behind it" do
    assert %{kind: "user", id: "u", name: "Ann", role: "owner", agent_key_id: nil, for: nil} =
             Docs.by("user", "owner", {"u", "Ann"}, nil, {nil, nil})

    assert %{kind: "deployer", name: "The agent", agent_key_id: 7, for: %{id: "p", name: "Bo"}} =
             Docs.by("deployer", nil, {nil, nil}, 7, {"p", "Bo"})

    assert %{kind: "deployer", for: nil} = Docs.by("deployer", nil, {nil, nil}, 7, {nil, nil})
    assert %{kind: "builder", name: "Bo's agent", id: 8} = Docs.by("builder", nil, {nil, nil}, 8, {"p", "Bo"})
    assert %{kind: "library", name: "Aveline"} = Docs.by("library", nil, {nil, nil}, nil, {nil, nil})
  end
end
