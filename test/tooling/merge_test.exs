defmodule Aveline.Tooling.MergeTest do
  @moduledoc """
  `bin/merge` end to end: the pull request merged with the trunk in its own
  worktree, bin/check there, the smokes when the diff touches them (or as
  --smokes/--no-smokes say), a merged tree that passed not checked twice,
  then `gh pr merge --merge --match-head-commit` on the head it checked.
  (What it refuses: merge_refusals_test.exs.) GitHub is a fake `gh` (`Aveline.ToolingScratch`); the pull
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

  test "a change no smoke covers: bin/check on the merge, then merged on the head it checked", ctx do
    head = pull_request(ctx, [{"lib/thing.ex", "x"}])
    {out, 0} = merge(ctx, ["7", "--expect", head])
    assert out =~ "the diff touches no smoke"
    assert checks(ctx.s) == ["check  PORT= DB= TEST_DB=aveline_merge_test FRESH=1"]
    assert gh_merges(ctx.s) == ["gh pr merge 7 --merge --match-head-commit #{head}"]
    assert out =~ "#7 merged into v2"

    # What was checked is the pull request merged with the trunk.
    merged = Path.join(ctx.s.root, "aveline-gate-merge")
    assert File.read!(Path.join(merged, "lib/thing.ex")) == "x"
    assert S.git!(merged, ["rev-list", "--parents", "-n1", "HEAD"]) =~ head

    # The same merged tree again: passed already, not checked twice.
    {out, 0} = merge(ctx, ["7"])
    assert out =~ "already passed"
    assert length(checks(ctx.s)) == 1
  end

  test "a change a smoke covers: bin/check, then the smokes on the merge check's port", ctx do
    pull_request(ctx, [{"playwright/test-signin/test.js", ~s|page.click("#signin-email");\n|}])
    {out, 0} = merge(ctx, ["7"])
    assert out =~ "the diff touches test-signin"

    assert checks(ctx.s) == [
             "check  PORT= DB= TEST_DB=aveline_merge_test FRESH=1",
             "check --smokes PORT=4789 DB=aveline_merge TEST_DB= FRESH="
           ]
  end

  test "--smokes and --no-smokes override what the diff says", ctx do
    pull_request(ctx, [{"lib/thing.ex", "x"}])
    {_, 0} = merge(ctx, ["7", "--smokes"], [{"MERGE_PORT", "4787"}, {"MERGE_DB", "aveline_v2t_merge"}])
    assert List.last(checks(ctx.s)) == "check --smokes PORT=4787 DB=aveline_v2t_merge TEST_DB= FRESH="
  end
end
