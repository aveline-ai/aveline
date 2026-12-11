defmodule Aveline.Tooling.MergeRefusalsTest do
  @moduledoc """
  `bin/merge`'s arguments and what it refuses: a head that is not the one
  named, a base that is not the trunk, a closed pull request, a conflict
  with the trunk, a red check, a head pushed during the check. Nothing
  refused is merged. (The merge itself: merge_test.exs.) GitHub is a fake `gh` (`Aveline.ToolingScratch`); the pull
  request's head is pushed to the scratch origin as refs/pull/N/head.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  alias Aveline.ToolingScratch, as: S

  setup do
    s = S.new!()
    %{s: s, facts: Path.join(s.root, "gh-facts")}
  end

  # A pull request: a branch off the trunk with `files` changed, pushed as
  # refs/pull/7/head; GitHub's facts about it. The checkout is back on v2.
  defp pull_request(ctx, files, opts \\ []) do
    s = ctx.s
    S.git!(s.checkout, ["checkout", "-q", "-b", "feature", "origin/v2"])
    Enum.each(files, fn {path, body} -> S.write!(s, path, body) end)
    head = S.commit!(s, "the change")
    S.git!(s.checkout, ["push", "-q", "origin", "feature", "#{head}:refs/pull/7/head"])
    S.git!(s.checkout, ["checkout", "-q", "v2"])
    facts!(ctx, head, Keyword.get(opts, :base, "v2"), Keyword.get(opts, :state, "OPEN"))
    head
  end

  defp facts!(ctx, head, base, state),
    do: File.write!(ctx.facts, Enum.join([head, base, "feature", state], "\t") <> "\n")

  defp merge(ctx, args, env \\ []), do: S.run(ctx.s, "bin/merge", args, [{"GH_FACTS", ctx.facts} | env])
  defp checks(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "check"))
  defp gh_merges(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "gh pr merge"))

  test "arguments: anything but N, --expect SHA, --smokes, --no-smokes exits 2 and asks GitHub nothing", ctx do
    for {args, says} <- [
          {[], "which pull request?"},
          {["seven"], "unknown argument 'seven'"},
          {["7", "8"], "one pull request at a time (7 and 8)"},
          {["7", "--expect"], "--expect needs a commit"},
          {["7", "--expect", "abc"], "full 40-character lowercase commit sha"},
          {["7", "--expect", String.duplicate("A", 40)], "full 40-character lowercase commit sha"},
          {["7", "--expect=" <> String.duplicate("a", 40), "--expect", String.duplicate("a", 40)],
           "--expect is given once"}
        ] do
      {out, 2} = merge(ctx, args)
      assert out =~ says, "#{inspect(args)}: #{out}"
    end

    {out, 0} = merge(ctx, ["--help"])
    assert out =~ "The only way a pull request enters the trunk"
    assert S.calls(ctx.s) == []
  end

  test "a head that is not the one named is refused before any check", ctx do
    pull_request(ctx, [{"lib/thing.ex", "x"}])
    other = String.duplicate("b", 40)
    {out, 1} = merge(ctx, ["7", "--expect", other])
    assert out =~ "#7's head is"
    assert out =~ "not #{other}"
    assert checks(ctx.s) == []
    assert gh_merges(ctx.s) == []
    refute File.exists?(Path.join(ctx.s.state, "merge-lock"))
  end

  test "a pull request into another branch, or not open, is refused", ctx do
    head = pull_request(ctx, [{"lib/thing.ex", "x"}], base: "main")
    {out, 1} = merge(ctx, ["7"])
    assert out =~ "#7 targets main: a pull request goes into v2"

    facts!(ctx, head, "v2", "CLOSED")
    {out, 1} = merge(ctx, ["7"])
    assert out =~ "#7 is CLOSED, not open"
    assert checks(ctx.s) == []
    assert gh_merges(ctx.s) == []
  end

  test "a red check merges nothing and records no pass", ctx do
    pull_request(ctx, [{"lib/thing.ex", "x"}])
    {out, 5} = merge(ctx, ["7"], [{"FAKE_CHECK_EXIT", "5"}])
    assert out =~ "FAILED its check"
    assert gh_merges(ctx.s) == []
    assert File.ls!(Path.join(ctx.s.state, "merge-pass")) == []
    refute File.exists?(Path.join(ctx.s.state, "merge-lock"))
  end

  test "a pull request that conflicts with the trunk is refused", ctx do
    pull_request(ctx, [{"README.md", "the branch's\n"}])
    S.write!(ctx.s, "README.md", "the trunk's\n")
    S.commit!(ctx.s, "the trunk moves")
    S.git!(ctx.s.checkout, ["push", "-q", "origin", "v2"])
    {out, 1} = merge(ctx, ["7"])
    assert out =~ "#7 does not merge cleanly with v2"
    assert checks(ctx.s) == []
    assert gh_merges(ctx.s) == []
  end

  test "a head pushed during the check is not merged", ctx do
    head = pull_request(ctx, [{"lib/thing.ex", "x"}])
    # GitHub's second answer names another head (the fake answers the file).
    moved = String.duplicate("c", 40)
    check = Path.join(ctx.s.checkout, "bin/check")

    File.write!(check, """
    #!/usr/bin/env bash
    echo "check $*" >>"$SCRATCH_CALLS"
    printf '%s\\tv2\\tfeature\\tOPEN\\n' #{moved} >"$GH_FACTS"
    """)

    S.commit!(ctx.s, "a check that moves the head")
    S.git!(ctx.s.checkout, ["push", "-q", "origin", "v2"])
    facts!(ctx, head, "v2", "OPEN")
    {out, 1} = merge(ctx, ["7"])
    assert out =~ "#7 changed during the check"
    assert gh_merges(ctx.s) == []
  end
end
