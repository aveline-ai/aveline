defmodule Aveline.SkillsRulesTest do
  @moduledoc """
  The skills' pure rules (`Aveline.Skills.Rules`; docs/api.md, "Skills"),
  table-driven: who may do what, a skill's name, a commit, a manifest's
  paths, a sync's body in every shape it is refused in, what a sync does
  to what is held (added, changed, removed, unchanged, stale), what asking
  does, and the deployer's inbox.
  """
  use ExUnit.Case, async: true

  alias Aveline.Skills.{Command, Entry, Plan, Request, Rules}

  @commit String.duplicate("a", 40)

  defp sha(body), do: :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower)

  defp full(name, body, files \\ nil) do
    base = %{"name" => name, "sha256" => sha(body), "body" => body}
    if files, do: Map.put(base, "files", files), else: base
  end

  defp sync(skills), do: Rules.parse_sync(%{"commit" => @commit, "skills" => skills})

  describe "who" do
    test "any member reads and asks: every role at every action" do
      assert Rules.actions() == [:read, :ask]
      for role <- [:owner, :member], action <- Rules.actions(), do: assert(Rules.may(role, action) == :ok)
    end

    test "only the deployer syncs and hears a request" do
      assert Rules.may_sync("deployer") == :ok
      assert Rules.may_sync("builder") == {:error, :deployer_only}
      assert Rules.hears_requests?("deployer")
      refute Rules.hears_requests?("builder")
    end
  end

  describe "the caps" do
    test "as stated" do
      assert Rules.max_skills() == 200
      assert Rules.max_skill_bytes() == 256 * 1024
      assert Rules.max_files() == 200
      assert Rules.max_path_bytes() == 255
      assert Rules.max_sync_bytes() == 8_000_000
      assert Rules.max_file_size() == 9_007_199_254_740_991
      assert Rules.syncs_per_minute() == 30
      assert Rules.asks_per_minute() == 10
      assert Rules.ask_again_after_s() == 600
    end
  end

  describe "a skill's name" do
    @good ["a", "7", "pdf", "deploy-check", "a-b-c", "0day", "x--y", "a-", String.duplicate("a", 64)]
    @bad [
      "",
      "-a",
      "A",
      "Pdf",
      "a_b",
      "a b",
      "a.b",
      "a/b",
      "../a",
      "é",
      "a\n",
      "a\0",
      " a",
      String.duplicate("a", 65),
      nil,
      7,
      ["a"],
      %{"a" => 1},
      :a
    ]

    test "lowercase letters, digits and hyphens, a letter or digit first, 64 at most" do
      for name <- @good, do: assert(Rules.check_name(name) == {:ok, name}, inspect(name))
      for name <- @bad, do: assert(Rules.check_name(name) == {:error, :name}, inspect(name))
    end
  end

  describe "a commit" do
    test "a full sha, 40 or 64 lowercase hex, and nothing else" do
      for ok <- [@commit, String.duplicate("0123456789abcdef", 4), "0123456789abcdef0123456789abcdef01234567"] do
        assert Rules.check_commit(ok) == {:ok, ok}
      end

      for bad <- [
            "",
            "abc1234",
            String.duplicate("a", 39),
            String.duplicate("a", 41),
            String.duplicate("a", 63),
            String.duplicate("a", 65),
            String.duplicate("A", 40),
            String.duplicate("g", 40),
            @commit <> "\n",
            " " <> @commit,
            "HEAD",
            "main",
            nil,
            40,
            [@commit]
          ] do
        assert Rules.check_commit(bad) == {:error, {:invalid, :commit}}, inspect(bad)
      end
    end
  end

  describe "a sha256" do
    test "64 lowercase hex characters; the body's digest is written so" do
      assert Rules.sha256("") == "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
      assert Rules.check_sha256(Rules.sha256("x")) == {:ok, Rules.sha256("x")}

      for bad <- ["", String.duplicate("a", 63), String.duplicate("A", 64), String.duplicate("a", 65), nil, 1] do
        assert Rules.check_sha256(bad) == {:error, :sha256}, inspect(bad)
      end
    end
  end

  describe "a manifest's path" do
    @paths [
      {"scripts/run.py", :ok},
      {"a", :ok},
      {"a/b/c/d.txt", :ok},
      {"notes..md", :ok},
      {"...", :ok},
      {".hidden", :ok},
      {"dir/SKILL.md", :ok},
      {"skill.md", :ok},
      {"with space/é.md", :ok},
      {String.duplicate("a", 255), :ok},
      {"", :empty},
      {String.duplicate("a", 256), :too_long},
      {<<"a", 0xFF, "b">>, :not_utf8},
      {"a\0b", :nul},
      {"a\\b", :backslash},
      {"..\\..\\etc", :backslash},
      {"C:\\x", :backslash},
      {"a\nb", :controls},
      {"a\tb", :controls},
      {"a\u202Eb", :controls},
      {"a\u007Fb", :controls},
      {"/etc/passwd", :absolute},
      {"/", :absolute},
      {"..", :dots},
      {".", :dots},
      {"../x", :dots},
      {"a/../b", :dots},
      {"a/..", :dots},
      {"a/./b", :dots},
      {"a//b", :dots},
      {"a/", :dots},
      {"SKILL.md", :skill_md},
      {nil, :not_text},
      {7, :not_text},
      {["a"], :not_text}
    ]

    test "relative, forward slashes, plain text, no way out of the folder" do
      for {path, expected} <- @paths do
        want = if expected == :ok, do: {:ok, path}, else: {:error, expected}
        assert Rules.check_path(path) == want, inspect(path)
      end
    end
  end

  describe "a manifest" do
    test "a list of {path, size}, sorted by path; extra keys are let by" do
      assert Rules.check_files([]) == {:ok, []}

      assert Rules.check_files([
               %{"path" => "b.txt", "size" => 2, "mode" => "644"},
               %{"path" => "a/x", "size" => 0},
               %{"path" => "a.txt", "size" => Rules.max_file_size()}
             ]) ==
               {:ok,
                [
                  %{path: "a.txt", size: Rules.max_file_size()},
                  %{path: "a/x", size: 0},
                  %{path: "b.txt", size: 2}
                ]}
    end

    @bad_files [
      {nil, {:files, :shape}},
      {"a", {:files, :shape}},
      {%{"path" => "a", "size" => 1}, {:files, :shape}},
      {["a"], {:files, :shape}},
      {[%{"path" => "a"}], {:files, :shape}},
      {[%{"size" => 1}], {:files, :shape}},
      {[%{"path" => "a", "size" => -1}], {:files, :size}},
      {[%{"path" => "a", "size" => 1.5}], {:files, :size}},
      {[%{"path" => "a", "size" => "1"}], {:files, :size}},
      {[%{"path" => "a", "size" => nil}], {:files, :size}},
      {[%{"path" => "a", "size" => 9_007_199_254_740_992}], {:files, :size}},
      {[%{"path" => "a", "size" => 1}, %{"path" => "a", "size" => 2}], {:files, :twice}},
      {[%{"path" => "../a", "size" => 1}], {:path, :dots}},
      {[%{"path" => "/a", "size" => 1}], {:path, :absolute}},
      {[%{"path" => 5, "size" => 1}], {:path, :not_text}},
      {[%{"path" => "ok", "size" => 1}, %{"path" => "a\\b", "size" => 1}], {:path, :backslash}}
    ]

    test "every shape it is refused in" do
      for {files, reason} <- @bad_files, do: assert(Rules.check_files(files) == {:error, reason}, inspect(files))
    end

    test "200 files at most" do
      files = fn n -> for i <- 1..n, do: %{"path" => "f#{i}", "size" => i} end
      assert {:ok, kept} = Rules.check_files(files.(200))
      assert length(kept) == 200
      assert Rules.check_files(files.(201)) == {:error, {:files, {:too_many, 200}}}
    end
  end

  describe "a sync's body" do
    test "skills sent in full and named by sha256, back by name" do
      assert {:ok, %Command{commit: @commit, entries: [a, b, c]}} =
               sync([
                 full("b", "# B\n", [%{"path" => "z", "size" => 1}, %{"path" => "a", "size" => 2}]),
                 %{"name" => "c", "sha256" => sha("held")},
                 full("a", "")
               ])

      assert a == %Entry{name: "a", sha256: sha(""), content: {:sent, "", []}}

      assert b == %Entry{
               name: "b",
               sha256: sha("# B\n"),
               content: {:sent, "# B\n", [%{path: "a", size: 2}, %{path: "z", size: 1}]}
             }

      assert c == %Entry{name: "c", sha256: sha("held"), content: :held}
    end

    test "no skills is a sync too (it removes every one); a 64-hex commit" do
      assert sync([]) == {:ok, %Command{commit: @commit, entries: []}}
      commit = String.duplicate("b", 64)
      assert Rules.parse_sync(%{"commit" => commit, "skills" => []}) == {:ok, %Command{commit: commit, entries: []}}
    end

    test "what is no request at all" do
      for body <- [nil, "x", 1, [], [%{}]], do: assert(Rules.parse_sync(body) == {:error, :not_a_request})
    end

    @big String.duplicate("a", 256 * 1024 + 1)

    test "every refusal, as data" do
      held = %{"name" => "h", "sha256" => sha("h")}

      for {body, reason} <- [
            {%{}, {:invalid, :commit}},
            {%{"skills" => []}, {:invalid, :commit}},
            {%{"commit" => "abc", "skills" => []}, {:invalid, :commit}},
            {%{"commit" => @commit}, {:invalid, :skills, :missing}},
            {%{"commit" => @commit, "skills" => nil}, {:invalid, :skills, :missing}},
            {%{"commit" => @commit, "skills" => %{}}, {:invalid, :skills, :missing}},
            {%{"commit" => @commit, "skills" => "all"}, {:invalid, :skills, :missing}}
          ] do
        assert Rules.parse_sync(body) == {:error, reason}, inspect(body)
      end

      for {skills, reason} <- [
            {["a"], {:invalid, {:entry, 1}, :shape}},
            {[held, nil], {:invalid, {:entry, 2}, :shape}},
            {[held, [held]], {:invalid, {:entry, 2}, :shape}},
            {[%{}], {:invalid, {:entry, 1}, :name}},
            {[held, %{"name" => "Bad", "sha256" => sha("x")}], {:invalid, {:entry, 2}, :name}},
            {[%{"name" => "../x", "sha256" => sha("x")}], {:invalid, {:entry, 1}, :name}},
            {[%{"name" => 5}], {:invalid, {:entry, 1}, :name}},
            {[%{"name" => "a"}], {:invalid, {:skill, "a"}, :sha256}},
            {[%{"name" => "a", "sha256" => "abc"}], {:invalid, {:skill, "a"}, :sha256}},
            {[%{"name" => "a", "sha256" => String.upcase(sha("x"))}], {:invalid, {:skill, "a"}, :sha256}},
            {[held, held], {:invalid, {:skill, "h"}, :twice}},
            {[full("b", "1"), held, full("b", "2")], {:invalid, {:skill, "b"}, :twice}},
            {[%{"name" => "a", "sha256" => sha("x"), "body" => nil}], {:invalid, {:skill, "a"}, :body_not_text}},
            {[%{"name" => "a", "sha256" => sha("x"), "body" => 1}], {:invalid, {:skill, "a"}, :body_not_text}},
            {[%{"name" => "a", "sha256" => sha("x"), "body" => ["x"]}], {:invalid, {:skill, "a"}, :body_not_text}},
            {[full("a", @big)], {:invalid, {:skill, "a"}, {:too_big, 262_144}}},
            {[full("a", <<"caf", 0xE9>>)], {:invalid, {:skill, "a"}, :not_utf8}},
            {[full("a", "a\0b")], {:invalid, {:skill, "a"}, :nul}},
            {[%{"name" => "a", "sha256" => sha("x"), "body" => "y"}], {:invalid, {:skill, "a"}, :sha256_mismatch}},
            {[%{"name" => "a", "sha256" => sha("x"), "files" => []}], {:invalid, {:skill, "a"}, :files_without_body}},
            {[full("a", "x", nil) |> Map.put("files", nil)], {:invalid, {:skill, "a"}, {:files, :shape}}},
            {[full("a", "x", [%{"path" => "../up", "size" => 1}])], {:invalid, {:skill, "a"}, {:path, :dots}}},
            {[full("a", "x", [%{"path" => "/abs", "size" => 1}])], {:invalid, {:skill, "a"}, {:path, :absolute}}},
            {[full("a", "x", [%{"path" => "a\\b", "size" => 1}])], {:invalid, {:skill, "a"}, {:path, :backslash}}},
            {[full("a", "x", [%{"path" => "a\0", "size" => 1}])], {:invalid, {:skill, "a"}, {:path, :nul}}},
            {[full("a", "x", [%{"path" => "SKILL.md", "size" => 1}])], {:invalid, {:skill, "a"}, {:path, :skill_md}}},
            {[full("a", "x", [%{"path" => "f", "size" => -1}])], {:invalid, {:skill, "a"}, {:files, :size}}},
            {[full("a", "x", for(i <- 1..201, do: %{"path" => "f#{i}", "size" => 1}))],
             {:invalid, {:skill, "a"}, {:files, {:too_many, 200}}}}
          ] do
        assert sync(skills) == {:error, reason}, inspect(reason)
      end
    end

    test "a SKILL.md of exactly the cap passes; 200 skills pass and 201 do not" do
      body = String.duplicate("a", 256 * 1024)
      assert {:ok, %Command{entries: [%Entry{content: {:sent, ^body, []}}]}} = sync([full("a", body)])

      named = fn n -> for i <- 1..n, do: %{"name" => "s#{i}", "sha256" => sha("x")} end
      assert {:ok, %Command{entries: entries}} = sync(named.(200))
      assert length(entries) == 200
      assert sync(named.(201)) == {:error, {:invalid, :skills, {:too_many, 200}}}
    end

    test "nothing of the input becomes an atom" do
      name = "never-an-atom-#{System.unique_integer([:positive])}"
      key = "odd_key_#{System.unique_integer([:positive])}"
      assert {:ok, _} = sync([Map.put(full(name, "---\n#{key}: 1\nname: #{key}\n---\n"), key, key)])
      for word <- [name, key], do: assert_raise(ArgumentError, fn -> String.to_existing_atom(word) end)
    end
  end

  describe "what a sync does" do
    defp sent(name, body, files \\ []), do: %Entry{name: name, sha256: sha(body), content: {:sent, body, files}}
    defp named(name, body), do: %Entry{name: name, sha256: sha(body), content: :held}
    defp holds(pairs), do: Map.new(pairs, fn {name, body, files} -> {name, %{sha256: sha(body), files: files}} end)

    @one_file [%{path: "f", size: 1}]

    # {what is held, the entry, how it is judged}
    @judged [
      {nil, {:sent, "new", []}, :added},
      {nil, {:named, "new"}, :stale},
      {{"same", []}, {:sent, "same", []}, :unchanged},
      {{"same", @one_file}, {:sent, "same", @one_file}, :unchanged},
      {{"same", []}, {:named, "same"}, :unchanged},
      {{"same", @one_file}, {:named, "same"}, :unchanged},
      {{"old", []}, {:sent, "new", []}, :changed},
      {{"same", []}, {:sent, "same", @one_file}, :changed},
      {{"same", @one_file}, {:sent, "same", []}, :changed},
      {{"same", @one_file}, {:sent, "same", [%{path: "f", size: 2}]}, :changed},
      {{"old", []}, {:named, "new"}, :stale}
    ]

    test "every pairing of what is held with how a skill is named" do
      for {held, entry, verdict} <- @judged do
        held = if held, do: holds([{"s", elem(held, 0), elem(held, 1)}]), else: %{}

        entry =
          case entry do
            {:sent, body, files} -> sent("s", body, files)
            {:named, body} -> named("s", body)
          end

        want =
          case verdict do
            :added -> {:ok, %Plan{added: [entry], changed: [], removed: [], unchanged: []}}
            :changed -> {:ok, %Plan{added: [], changed: [entry], removed: [], unchanged: []}}
            :unchanged -> {:ok, %Plan{added: [], changed: [], removed: [], unchanged: ["s"]}}
            :stale -> {:error, {:conflict, {:stale, ["s"]}}}
          end

        assert Rules.plan(held, [entry]) == want, inspect({held, entry})
      end
    end

    test "a skill not named is removed; the plan sorts each into its own" do
      held = holds([{"keep", "k", []}, {"edit", "old", []}, {"gone", "g", []}, {"also-gone", "g", @one_file}])
      entries = [named("keep", "k"), sent("edit", "new"), sent("fresh", "f", @one_file)]

      assert Rules.plan(held, entries) ==
               {:ok,
                %Plan{
                  added: [sent("fresh", "f", @one_file)],
                  changed: [sent("edit", "new")],
                  removed: ["also-gone", "gone"],
                  unchanged: ["keep"]
                }}
    end

    test "naming nothing removes everything; nothing held and nothing named is an empty plan" do
      held = holds([{"a", "1", []}, {"b", "2", []}])
      assert Rules.plan(held, []) == {:ok, %Plan{added: [], changed: [], removed: ["a", "b"], unchanged: []}}
      assert Rules.plan(%{}, []) == {:ok, %Plan{added: [], changed: [], removed: [], unchanged: []}}
    end

    test "one stale name refuses the whole sync and every stale name is said" do
      held = holds([{"a", "1", []}, {"b", "2", []}])
      entries = [named("a", "not-1"), sent("b", "3"), named("c", "x"), sent("d", "4")]
      assert Rules.plan(held, entries) == {:error, {:conflict, {:stale, ["a", "c"]}}}
    end
  end

  describe "asking for a sync" do
    @now ~U[2026-12-14 12:00:00Z]
    defp pending(ago_s),
      do: %Request{id: 1, user_id: "u", name: "ana", role: :member, at: DateTime.add(@now, -ago_s, :second)}

    test "none pending: asked; a fresh one: the same request; an old one: asked again" do
      assert Rules.decide_ask(nil, @now) == :ask

      for {ago, verdict} <- [{0, :pending}, {1, :pending}, {599, :pending}, {600, :ask_again}, {86_400, :ask_again}] do
        assert Rules.decide_ask(pending(ago), @now) == verdict, "#{ago}s"
      end

      # A clock that ran back never makes a request old.
      assert Rules.decide_ask(pending(-30), @now) == :pending
    end
  end

  describe "the deployer's inbox" do
    defp request(id), do: %Request{id: id, user_id: "u", name: "ana", role: :owner, at: @now}

    test "the request takes its place among the messages by id; the limit cuts the newest" do
      m = fn id -> %{id: id} end

      assert Rules.inbox_lines([], nil, 100) == []
      assert Rules.inbox_lines([m.(3)], nil, 100) == [{:message, m.(3)}]
      assert Rules.inbox_lines([], request(5), 100) == [{:skills_sync, request(5)}]

      assert Rules.inbox_lines([m.(3), m.(9)], request(5), 100) ==
               [{:message, m.(3)}, {:skills_sync, request(5)}, {:message, m.(9)}]

      assert Rules.inbox_lines([m.(3), m.(9)], request(1), 100) |> Enum.map(&Rules.line_id/1) == [1, 3, 9]
      assert Rules.inbox_lines([m.(3), m.(9)], request(12), 2) == [{:message, m.(3)}, {:message, m.(9)}]
      assert Rules.inbox_lines([m.(3), m.(9)], request(5), 2) == [{:message, m.(3)}, {:skills_sync, request(5)}]
    end
  end
end
