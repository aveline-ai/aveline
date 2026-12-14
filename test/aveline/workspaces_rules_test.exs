defmodule Aveline.Workspaces.RulesTest do
  use ExUnit.Case, async: true

  alias Aveline.Workspaces.{NewWorkspace, Rules}

  test "a slug is derived from the name when none is typed" do
    assert Rules.parse_new(%{"name" => "  Acme Launch 2027! "}) ==
             {:ok, %NewWorkspace{name: "Acme Launch 2027!", slug: "acme-launch-2027"}}

    assert Rules.parse_new(%{"name" => "Acme", "slug" => ""}) == {:ok, %NewWorkspace{name: "Acme", slug: "acme"}}
    assert Rules.parse_new(%{"name" => "🙂🙂"}) == {:error, :slug_invalid}
  end

  test "a typed slug is checked as typed, lower-cased" do
    assert Rules.parse_new(%{"name" => "Acme", "slug" => "Acme-2"}) ==
             {:ok, %NewWorkspace{name: "Acme", slug: "acme-2"}}

    for bad <- ["-acme", "ac me", "acme_2", "é", String.duplicate("a", 61), 7] do
      assert Rules.parse_new(%{"name" => "Acme", "slug" => bad}) == {:error, :slug_invalid}, inspect(bad)
    end
  end

  test "v1's slug rule: [a-z0-9][a-z0-9-]*, 1 to 60" do
    for good <- ["a", "0", "acme", "acme-2", "a-", String.duplicate("a", 60)], do: assert(Rules.valid_slug?(good))
    for bad <- ["", "-a", "A", "a b", "a.b", String.duplicate("a", 61), nil], do: refute(Rules.valid_slug?(bad))
    assert Rules.derive_slug(String.duplicate("ab ", 40)) |> elem(1) |> String.length() <= 60
    assert Rules.derive_slug("--Hello, World--") == {:ok, "hello-world"}
  end

  test "a name is 1 to 80 printable characters" do
    assert Rules.parse_name("  x ") == {:ok, "x"}
    assert Rules.parse_name("   ") == {:error, :name_blank}
    assert Rules.parse_name(nil) == {:error, :name_blank}
    assert Rules.parse_name(String.duplicate("n", 81)) == {:error, :name_too_long}
    assert Rules.parse_name("a\u202Eb") == {:error, :name_unprintable}
  end

  test "roles are owner and member" do
    assert Rules.parse_role("owner") == {:ok, :owner}
    assert Rules.parse_role("member") == {:ok, :member}
    assert Rules.parse_role("admin") == {:error, :unknown_role}
    for role <- [:owner, :member], do: assert(Rules.parse_role(Rules.role_name(role)) == {:ok, role})
  end

  test "the door: a role enters; no role and no workspace are one answer" do
    assert Rules.door(:found, :owner) == {:enter, :owner}
    assert Rules.door(:found, :member) == {:enter, :member}
    assert Rules.door(:found, nil) == :unknown
    assert Rules.door(:none, nil) == :unknown
  end

  test "an account makes at most 20 workspaces, 5 an hour" do
    assert Rules.limits() == %{cap: 20, per_hour: 5}
    for n <- 0..19, do: assert(Rules.decide_create(n) == :create)
    for n <- [20, 21], do: assert(Rules.decide_create(n) == {:error, :workspace_cap})
    assert %{key: "workspaces:create:u1", limit: 5, window_s: 3_600} = Rules.creation_bucket("u1")
  end

  describe "a person's default workspace" do
    test "a request names a slug, or null to clear; anything else names nothing" do
      for {params, expected} <- [
            {%{"slug" => "acme"}, {:ok, {:set, "acme"}}},
            {%{"slug" => nil}, {:ok, :clear}},
            {%{"slug" => "Not A Slug"}, {:error, :not_found}},
            {%{"slug" => ""}, {:error, :not_found}},
            {%{"slug" => 7}, {:error, :not_found}},
            {%{"slug" => ["acme"]}, {:error, :not_found}},
            {%{}, {:error, :not_found}},
            {%{"id" => "acme"}, {:error, :not_found}},
            {nil, {:error, :not_found}}
          ] do
        assert Rules.parse_default(params) == expected, inspect(params)
      end
    end

    test "only a workspace the person holds a role in now; any other slug names nothing" do
      held = [{"acme", "id-a"}, {"beta", "id-b"}]

      for {wish, expected} <- [
            {{:set, "acme"}, {:ok, "id-a"}},
            {{:set, "beta"}, {:ok, "id-b"}},
            {{:set, "theirs"}, {:error, :not_found}},
            {:clear, {:ok, nil}}
          ] do
        assert Rules.decide_default(wish, held) == expected, inspect(wish)
      end

      assert Rules.decide_default({:set, "acme"}, []) == {:error, :not_found}
      assert Rules.decide_default(:clear, []) == {:ok, nil}
    end

    test "arrival: the default among the places held opens; none, or a default no longer held, is the list" do
      a = %{slug: "acme", default?: false}
      b = %{slug: "beta", default?: true}
      assert Rules.arrival([a, b]) == {:open, "beta"}
      assert Rules.arrival([a]) == :list
      assert Rules.arrival([]) == :list
    end

    test "thirty changes a minute per account" do
      assert %{key: "workspaces:default:u1", limit: 30, window_s: 60} = Rules.default_bucket("u1")
    end
  end
end
