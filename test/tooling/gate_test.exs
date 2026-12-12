defmodule Aveline.Tooling.GateTest do
  @moduledoc """
  `bin/gate`: the trunk's tip, the pass keyed by the tree (the same tree is
  never gated twice, a red run leaves no pass), and the refusals of a gate
  by hand. The real script in a scratch world (`Aveline.ToolingScratch`),
  in front of a fake bin/check.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  alias Aveline.ToolingScratch, as: S

  setup do
    %{s: S.new!()}
  end

  defp gate(s, args, env \\ []), do: S.run(s, "bin/gate", args, env)
  defp checks(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "check "))

  test "--tip prints origin's trunk, freshly fetched, as a full sha", %{s: s} do
    {out, 0} = gate(s, ["--tip"])
    assert String.trim(out) == S.head(s)

    # A commit pushed from elsewhere: --tip fetches it.
    other = Path.join(s.root, "other")
    S.git!(s.root, ["clone", "-q", "-b", "v2", s.origin, other])
    File.write!(Path.join(other, "README.md"), "moved\n")
    S.git!(other, ["commit", "-qam", "elsewhere"])
    S.git!(other, ["push", "-q", "origin", "v2"])
    moved = S.git!(other, ["rev-parse", "HEAD"]) |> String.trim()

    {out, 0} = gate(s, ["--tip"])
    assert String.trim(out) == moved
    assert String.length(moved) == 40
  end

  test "--tip fails when origin has no trunk", %{s: s} do
    S.git!(s.checkout, ["remote", "set-url", "origin", Path.join(s.root, "nowhere.git")])
    {out, 1} = gate(s, ["--tip"])
    assert out =~ "could not fetch origin/v2"
  end

  test "a pass is keyed by the tree: the same tree in a new commit is not gated again", %{s: s} do
    head = S.head(s)
    {_, 1} = gate(s, ["--check", head])

    {out, 0} = gate(s, ["--commit", head])
    assert out =~ "passed the full gate"
    assert checks(s) == ["check --browser PORT=4788 DB=aveline_gate TEST_DB=aveline_gate_test FRESH=1"]
    {_, 0} = gate(s, ["--check", head])
    tree = S.git!(s.checkout, ["rev-parse", "HEAD^{tree}"]) |> String.trim()
    assert File.exists?(Path.join([s.state, "pass", tree]))
    assert File.exists?(Path.join([s.state, "logs", head <> ".log"]))

    # An empty commit has the same tree: passed already, not run again.
    same = S.commit!(s, "nothing changed")
    S.git!(s.checkout, ["push", "-q", "origin", "v2"])
    {_, 0} = gate(s, ["--check", same])
    {out, 0} = gate(s, [])
    assert out =~ "already passed the full gate"
    assert length(checks(s)) == 1

    # A new tree is gated.
    S.write!(s, "README.md", "new\n")
    new = S.commit!(s, "a change")
    {_, 1} = gate(s, ["--check", new])
    {_, 0} = gate(s, ["--commit", new])
    assert length(checks(s)) == 2
  end

  test "GATE_PORT and GATE_DB name the gate's server and databases", %{s: s} do
    {_, 0} = gate(s, ["--commit", S.head(s)], [{"GATE_PORT", "4786"}, {"GATE_DB", "aveline_v2t_gate"}])
    assert checks(s) == ["check --browser PORT=4786 DB=aveline_v2t_gate TEST_DB=aveline_v2t_gate_test FRESH=1"]
  end

  test "a red gate records no pass, and a forced red rerun takes an earlier pass away", %{s: s} do
    head = S.head(s)
    {_, status} = gate(s, ["--commit", head], [{"FAKE_CHECK_EXIT", "3"}])
    assert status == 3
    {_, 1} = gate(s, ["--check", head])

    {_, 0} = gate(s, ["--commit", head])
    {_, 0} = gate(s, ["--check", head])
    {_, 3} = gate(s, ["--commit", head], [{"FAKE_CHECK_EXIT", "3"}, {"GATE_FORCE", "1"}])
    {_, 1} = gate(s, ["--check", head])

    # Each run's log is kept: the earlier ones moved aside.
    logs = File.ls!(Path.join(s.state, "logs")) |> Enum.sort()
    assert logs == Enum.sort([head <> ".log", head <> ".run1.log", head <> ".run2.log"])
    refute File.exists?(Path.join(s.state, "lock"))
  end

  test "the gate by hand refuses a dirty tree and a HEAD behind the trunk", %{s: s} do
    S.write!(s, "README.md", "dirty\n")
    {out, 1} = gate(s, [])
    assert out =~ "the working tree is not clean"

    S.git!(s.checkout, ["checkout", "-q", "README.md"])
    first = S.head(s)
    S.write!(s, "README.md", "ahead\n")
    S.commit!(s, "ahead")
    S.git!(s.checkout, ["push", "-q", "origin", "v2"])
    S.git!(s.checkout, ["checkout", "-q", "--detach", first])
    {out, 1} = gate(s, [])
    assert out =~ "is behind origin/v2"
    assert checks(s) == []
  end

  test "--check and --commit want a commit; anything else is refused", %{s: s} do
    {out, 1} = gate(s, ["--check", "nope"])
    assert out =~ "names no commit"
    {out, 1} = gate(s, ["--commit", "nope"])
    assert out =~ "names no commit"
    {out, 2} = gate(s, ["--bogus"])
    assert out =~ "unknown argument --bogus"
    {out, 0} = gate(s, ["--help"])
    assert out =~ "A pass is keyed by the tree"
  end
end
