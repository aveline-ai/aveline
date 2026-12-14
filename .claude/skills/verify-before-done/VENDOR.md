# Vendor notes: verify-before-done

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/verify-before-done/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Kept, lightly edited.

## Through the Workshop: third-party source

- obra/superpowers, `skills/verification-before-completion/SKILL.md`,
  commit 22f0b463e7a5e579904dd6211a520321035526f7, MIT, Copyright (c)
  2025 Jesse Vincent.

The Workshop took ideas restated in new words (evidence before a claim,
the four-step check, the claim / evidence / not-evidence table, red and
green for a regression test, not trusting a delegated success) and says
no sentence is verbatim, though a few short table cells and the table's
three-column shape are close. It treats the skill as a derivative and
carries the MIT notice; so does this port, in `LICENSE-upstream.txt`
(the Workshop's file, byte for byte).

## What changed in this port

- The checks are named: `bin/check --changed`, `bin/check`, `bin/check
  --all`, `bin/smokes-for -v`, and the three sizes for stills.
- Two rows added to the table: tenancy (the door matrix, not reading
  the store) and "a unit test of a rule proves the rule, not that the
  door calls it".
- The stash warning says why: a stash is shared by every worktree of a
  repository, and other sessions work in theirs.
- A closing line that evidence never makes a merge or a deploy allowed.

## Checked against this repository (v2 at a20d4a3)

- `bin/check`'s modes and what each runs: its header and
  `docs/testing.md`, "The suites". Compile warnings are errors.
- The sizes: `AGENTS.md`, "UI".
- The door matrix: `docs/testing.md`, "Tenancy".

## Not verified

- "`bin/check --all` before you push when the brief asks for it":
  `bin/check`'s header calls `--all` "what you run before you push";
  whether a given task needs it is the brief's to say.
- The Workshop notes its quieter tone was never measured against the
  upstream's insistence. Nor was this.
