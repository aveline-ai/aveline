---
name: diagnosing-bugs
description: Use when a bug, failing test, flaky test or performance regression has a cause that is not yet known, before proposing any fix. Covers building a loop that goes red on the bug, shrinking it, ranked hypotheses, the fix behind a regression test, and the report. Not for planned feature work or a change whose fix is already understood.
---

# Diagnosing bugs

Find the cause before you change the code. The order is: read the
evidence, build a loop that fails on this bug, shrink it, form
hypotheses, test them one at a time, fix the root cause behind a
regression test, clean up, report. Skip a step only when you can say
why, and say it in the report.

## 0. Read what you already have

- Read the whole error, warning and stack trace. Note file paths, line
  numbers, error codes and the first frame in this repo's own code.
- Check what changed recently: the diff, recent commits on the trunk,
  dependency and config changes, environment differences (your
  checkout, the gate's worktree, production).
- `docs/testing.md` says how to run a suite, start a server on a port
  of your own and get fresh databases; `AGENTS.md`, "Commands", has the
  lines.

Redact as you go. Write `<REDACTED>` in place of any secret in commands,
output or captured artifacts you show; pass credentials through
environment variables so they never appear in a command line; quote
only the lines of a log or request that carry the signal.

## 1. Build a feedback loop that goes red on this bug

This is most of the work. With a fast pass/fail signal for the bug,
every later step is mechanical; without one, reading code produces
guesses.

Ways to get one, cheapest first:

1. A failing unit test of the pure function that decides it. Rules
   here take data and return data (`AGENTS.md`, "Architecture"), so a
   bug in logic usually reproduces with one call and no database:
   prefer this to anything below whenever the bug lives in a decision.
2. A failing elm-test for a decoder, a route or an `update` step.
3. A door test through the router (`test/aveline_web/`), when the bug
   is in the wiring: who gets in, what is written, what is answered.
4. A script against a dev server on your own port and database (an
   HTTP request with a session or an agent key) asserting on the
   answer.
5. A browser smoke, or a few lines of Playwright with
   `playwright/lib/browser.js`, when only a browser shows it (layout,
   focus, the socket's timing).
6. A captured request or payload replayed through the code path.
7. A property or fuzz loop for "sometimes wrong": stop on the first
   failure, keep the seed (`mix test --seed N` reruns an order).
8. A differential loop: the same input through the old and the new
   commit, diffed.

Then tighten it:

- Faster: skip unrelated setup, narrow the test scope, reuse fixtures.
- Sharper: assert on the exact symptom, not "did not crash".
- Deterministic: pass the clock and the random value in (they are
  arguments here), use a database of your own, stub the network.

Non-deterministic bugs: aim for a higher reproduction rate, not a
perfect repro. Run the trigger many times; narrow timing windows; for
two requests at once use `Aveline.Concurrently.run/2` as the race tests
do. This machine is shared: a red that comes and goes with load is
reported with its evidence (the log, what else was running), not
hammered.

A flaky smoke: rerun it alone, on fresh databases, on the trunk's tip
before you suspect your diff. Red on the tip is an existing bug to
report with the log; green on the tip makes your change the suspect.
If a test waits a fixed time, suspect the wait first: wait for the
condition with a bound and a clear message instead (`bin/test-lint`;
`docs/testing.md`, "Test rules", names the two waits that have bitten:
a box not yet laid out, and a live message sent before the join was
answered).

The loop is ready when you can name one command, already run at least
once with its output shown, that:

- drives the real code path and asserts the reported symptom, so it can
  go red on this bug and green once fixed;
- gives the same verdict every run (or a stated, high failure rate);
- runs in seconds, not minutes;
- runs unattended.

If you cannot build one, stop and say so: list what you tried, and ask
for a redacted captured artifact (a log, a request, a recording with
timestamps) or leave to add temporary instrumentation. Do not
hypothesise without a loop.

## 2. Reproduce, then minimise

- Run the loop and watch it go red. Confirm it is the failure that was
  reported, not a nearby one; the wrong bug gets the wrong fix.
- Record the exact symptom (message, wrong value, timing) to check the
  fix against later.
- Shrink: remove inputs, callers, config, data and steps one at a time,
  rerunning after each cut. Stop when removing any remaining element
  turns the loop green. The minimal case narrows the hypotheses and
  becomes the regression test.

If the bug appeared between two known states, bisect instead of reading
history by hand. `git bisect start <bad> <good>` then `git bisect run
<script>`: the script exits 0 for good, 1 to 127 except 125 for bad,
and 125 for "cannot test this commit" (skipped); any other exit code
aborts the bisect. Do it in a worktree of your own, keep the script
outside the repository so checkouts do not change it, and if it patches
the tree to build, restore the tree before exiting. `--first-parent`
lands on the merge that brought the bug in (the trunk is merge commits:
`bin/merge`). `git bisect reset` returns you to where you started. For
a performance regression, measure a baseline first and bisect on the
measurement.

## 3. Find the root cause

- Compare with something that works: similar code in this codebase, or
  the reference you were following, read in full. List every
  difference, including ones that "cannot matter".
- When the error surfaces deep in a call chain, trace backward: what
  passed the bad value, and what passed it to that, until you reach
  where it was first produced. Fix there, not where it was noticed.
- Across parts (the Elm page, a port, the socket, a door, a store, the
  database), log what enters and leaves each boundary once, to find
  which part breaks before studying any one part. A door's steps are
  the natural boundaries: what was parsed, what was loaded, what was
  decided, what was written.

Write 3 to 5 ranked hypotheses before testing any; one hypothesis
anchors you on the first plausible idea. Each must be falsifiable: "If
X is the cause, then changing Y makes the bug disappear (or changing Z
makes it worse)." A hypothesis with no prediction is discarded or
sharpened. If a person is available, show them the ranked list: they
may know one is already ruled out. Do not wait for an answer to keep
working.

Test hypotheses one at a time, highest first, changing one variable per
run:

- Prefer a REPL (`iex -S mix` on a database of your own; `:sys.get_state/1`
  for a process); otherwise log at the boundary that separates two
  hypotheses, each line tagged with a unique prefix (`[DEBUG-a4f2]`) so
  cleanup is one search. Never log a message's body, a key or an email.
- If the test refutes the hypothesis, revert the probe and take the
  next one; do not stack changes.

## 4. Fix behind a regression test

1. Turn the minimal repro into a test at the cheapest level that
   reproduces the real bug (the `unit-tests-first` skill). If the bug
   was a rule deciding wrongly, it is a row in that rule's table. If
   the only seam available is too shallow to recreate what triggered
   the bug, do not write a test that would pass falsely: say that no
   correct seam exists. That is a finding about the design (often: a
   decision is tangled with its IO; the `pure-core` skill), and it goes
   in the report.
2. Run the test and watch it fail for the reported reason.
3. Make one change that addresses the root cause. No unrelated
   cleanups or refactors in the same change.
4. Watch the test pass, rerun the original un-minimised loop, then run
   `bin/check --changed`, and `bin/check` before you hand over.
5. Add a guard at a second layer only when the same bad value can
   arrive by another path you can name.

If a fix does not work, revert it and go back to section 3 with what
you learned. After about three failed fixes, especially when each one
exposes a new problem somewhere else, stop fixing: the design itself
may be wrong. Report that and discuss it before trying again.

If the cause seems truly external or timing-dependent, distrust that
first (it is often an investigation stopped early); if it holds, record
what you ruled out, add handling (a bounded retry, a timeout, a refusal
as data) and say so.

## 5. Clean up and report

Before calling it done:

- The original loop no longer reproduces the bug.
- The regression test passes, or the missing seam is written down.
- Every tagged debug log is gone (search for the prefix).
- Throwaway scripts are deleted; a server you started on your port is
  stopped by its PID (never `pkill`).

Report, in the pull request and to whoever asked: the symptom, the loop
command, the root cause (the hypothesis that held and the evidence that
confirmed it), the fix, the regression test (or why there is none), and
any design problem the investigation exposed.

## Do not

- Propose or apply a fix before you have a red loop and a root cause.
- Bundle several speculative changes into one run.
- Assume a red test outside your diff belongs to someone else; check
  the trunk's tip first.
- Replace a flaky wait with a longer sleep.
- Paste secrets, keys or full auth headers into output, tests or
  reports.
- Leave debug logging, scripts or servers you started behind you.

## What this is not

Not the testing reference (`docs/testing.md`) and not leave to touch
anything: ports, databases and what a shared machine allows are in
`AGENTS.md`, and they win.
