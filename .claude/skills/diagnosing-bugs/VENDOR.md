# Vendor notes: diagnosing-bugs

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/diagnosing-bugs/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Kept, edited for this repository.

## Through the Workshop: third-party sources

The Workshop's skill merges two MIT works, almost entirely restated;
both notices travel in `LICENSE-upstream.txt` (the Workshop's file,
byte for byte):

- mattpocock/skills, `skills/engineering/diagnosing-bugs/`, commit
  fe3b143d813e0d9f0b22531e4e4c5f239745d643, MIT, Copyright (c) 2026
  Matt Pocock: the feedback loop as the central step, the ways to
  build one, the "ready" criteria, ranked falsifiable hypotheses, one
  variable per probe, tagged debug logs, a regression test only at a
  correct seam.
- obra/superpowers, `skills/systematic-debugging/`, commit
  22f0b463e7a5e579904dd6211a520321035526f7, MIT, Copyright (c) 2025
  Jesse Vincent: read the error first, compare with working code, trace
  a bad value backward, one fix at a time, question the design after
  about three failed fixes, wait for a condition instead of sleeping.

Near-verbatim fragments still here, both from the first source: the
hypothesis template ("If X is the cause, then changing Y makes the bug
disappear (or changing Z makes it worse)") and the tag example
`[DEBUG-a4f2]`. The `git bisect run` exit codes were checked by the
Workshop against git's documentation.

## What changed in this port

- The ways to build a loop are reordered and renamed for this
  codebase: a unit test of the pure function first, then elm-test, a
  door test, a script against a dev server, a smoke. The
  person-in-the-loop script and the throwaway harness were dropped.
- "The host's" commands became `bin/check --changed`, `bin/check`,
  `bin/test-lint`, `docs/testing.md`.
- Added: `Aveline.Concurrently.run/2` for races; the two waits
  `docs/testing.md` names; a door's steps as the boundaries to log at;
  never log a message's body, a key or an email; a worktree of your own
  for a bisect, and that the trunk is merge commits; stop a server by
  its PID.
- The `old`/`new` bisect terms were dropped for length.

## Checked against this repository (v2 at a20d4a3)

- `bin/check --changed`, `bin/check`, `bin/test-lint` as their headers
  describe them; `docs/testing.md`, "Test rules" (the `stableBox` and
  the join's answer).
- `test_support/concurrently.ex`; `playwright/lib/browser.js`.
- `bin/merge` merges with a merge commit (`gh pr merge --merge`), so
  `--first-parent` walks the pull requests.
- "Message bodies are never logged": `lib/aveline/chat/store.ex`.
- The clock and randomness are arguments: `AGENTS.md`, "No hidden
  inputs".

## Not verified

- No bug was diagnosed with this text in this repository; the Workshop
  says the same of its version. The order of the loop list is a
  judgement.
- `mix test --seed N` and `iex -S mix` are standard Mix; `iex` against
  a database of your own was not exercised for this port.
- `git bisect` facts are the Workshop's check against git's docs, not
  rerun here.
