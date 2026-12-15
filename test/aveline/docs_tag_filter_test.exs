defmodule Aveline.DocsTagFilterTest do
  @moduledoc "What a list of tags asks (`Aveline.Docs.TagFilter`): any of a scope's, and every scope and plain tag."
  use ExUnit.Case, async: true

  alias Aveline.Docs.{Rules, TagFilter}

  test "one term a scope, one a tag without, in the order they come" do
    for {tags, expected} <- [
          {[], []},
          {["decision"], [{nil, ["decision"]}]},
          {["decision", "runbook"], [{nil, ["decision"]}, {nil, ["runbook"]}]},
          {["status:open", "status:done"], [{"status", ["status:open", "status:done"]}]},
          {["status:open", "decision", "area:api", "status:done"],
           [{"status", ["status:open", "status:done"]}, {nil, ["decision"]}, {"area", ["area:api"]}]},
          {["status", "status:open"], [{nil, ["status"]}, {"status", ["status:open"]}]},
          {["status:open", "status:open"], [{"status", ["status:open"]}]}
        ] do
      assert TagFilter.terms(tags) == expected, inspect(tags)
    end
  end

  test "as a condition: what each doc must carry at once, then an overlap a scope of several; two lists are both asked" do
    for {lists, first, expected} <- [
          {[[]], 1, {"true", []}},
          {[["decision", "area:api"]], 3, {"d.tags @> $3::text[]", [["decision", "area:api"]]}},
          {[["status:open", "status:done", "decision"]], 2,
           {"d.tags @> $2::text[] AND d.tags && $3::text[]", [["decision"], ["status:open", "status:done"]]}},
          {[["area:metrics"], ["area:web"]], 1, {"d.tags @> $1::text[]", [["area:metrics", "area:web"]]}},
          {[["status:open", "status:done"], ["status:open"]], 1,
           {"d.tags @> $1::text[] AND d.tags && $2::text[]", [["status:open"], ["status:open", "status:done"]]}}
        ] do
      assert TagFilter.sql(lists, first) == expected, inspect(lists)
    end
  end

  test "a view may ask for several of a scope; a doc still wears one" do
    known = MapSet.new(~w(status:open status:done decision))
    tags = ~w(status:open status:done decision)
    assert {:ok, %{tags: ^tags}} = Rules.check_view(%{"name" => "V", "tags" => tags}, known)
    assert Rules.check_tags(tags, known) == {:error, {:invalid, :tags, {:scope_twice, ["status:"]}}}

    assert Rules.check_view(%{"name" => "V", "tags" => ["nope"]}, known) ==
             {:error, {:invalid, :tags, {:unknown, ["nope"]}}}
  end
end
