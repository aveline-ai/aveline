---
name: verify-before-done
description: Use when you are about to report a task done, a bug fixed, tests passing, a check green or a pull request ready, and before you commit or hand work back. Covers what counts as evidence for each kind of claim and how to report what was not verified. Not for mid-exploration notes.
---

# Verify before done

A claim about the state of the work needs evidence from this session,
gathered on the tree you are about to hand over. No evidence, no claim.

## The check

Before you write "done", "fixed", "passes" or anything that means the
same:

1. Name the claim, and the command or observation that would prove it.
2. Run it now, on the final tree: after your last edit, in full.
3. Read the output. Note the exit status and the count of failures,
   skips and warnings. Do not skim for the word "passed".
4. Compare it with the claim. If it agrees, state the claim with the
   evidence. If it does not, state what is actually true.

Which checks a change needs is decided by `AGENTS.md` ("Commands") and
`docs/testing.md`, not here: `bin/check --changed` while you work,
`bin/check` before you hand over, `bin/check --all` before you push
when the brief asks for it, and the smokes `bin/smokes-for -v` names
when the diff touches a page. This skill only says a claim must rest on
having run them.

## What counts as evidence

| Claim | Evidence | Not evidence |
|---|---|---|
| Tests pass | `bin/check` run after the last edit: exit 0, every stage named in its output | An earlier run; `bin/check --changed` reported as the whole; "should pass" |
| It compiles clean | The compile stage now: exit 0 (warnings are errors here) | The formatter passing |
| Bug fixed | The original reproduction, run again, now behaves correctly | The code changed; the theory fits |
| A regression test guards the bug | It fails with the fix removed and passes with it restored | It passes once |
| A page fits and nothing moves | Stills you opened and looked at, at 390 and 320 portrait and 844x390 landscape (`AGENTS.md`, "UI") | Elm compiles; a smoke passed without looking |
| A browser flow works | The smoke run against a server started for it on your port and fresh databases, output read | A unit test of the door |
| Another workspace cannot reach it | The door's row in the door matrix, green | Reading the store and seeing `workspace_id` |
| Delegated work is done | The diff read, and the checks above run yourself | A subagent's report of success |
| Requirements met | Each item of the request or brief checked off against the result | The tests are green |

A typecheck proves the types line up, not that the behaviour is right.
A diff proves something changed, not that it is correct. A unit test of
a rule proves the rule, not that the door calls it.

## Regression tests

To show a test guards the bug: run it with the fix (pass), take the fix
out, run it (it must fail, for the reason you expect), put the fix back
(pass). Take the fix out with a temporary commit or a scratch copy,
never a stash: a stash is shared by every worktree of the repository,
and other sessions work in theirs. A test that was never seen failing
proves little.

## Reporting

- Quote the command and the result that matters ("`bin/check`: exit 0,
  <n> tests, 0 failures").
- Say plainly what you did not verify and why: a suite you did not run,
  a width you did not screenshot, a path you could not reproduce. "Not
  verified: X" is for what could not be run, never for a red you saw;
  silence about X is not a report.
- A failing check outside your change is still yours to report: run it
  alone on the trunk's tip and say what it did there.
- If a check is red, the work is not done. Report the failure, not a
  qualified success.

## Do not

- Say "done", "fixed" or "working" before running the check, including
  as a passing remark or in a commit message.
- Reuse a result from before your last edit.
- Pass on a subagent's or a tool's "success" without checking the
  result.
- Let "should", "probably" or "looks right" stand in for a result.
- Treat one check as another (the formatter for the compiler, the
  compiler for behaviour, the tests for the requirements).
- Narrow the run to the part that passes and report it as the whole.

## What this is not

Not the list of checks: `AGENTS.md` and `docs/testing.md` are. Not an
approval of anything: evidence makes a claim true, it never makes a
merge or a deploy allowed (`docs/agents.md`).
