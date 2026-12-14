# Vendor notes: independent-review

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/independent-review/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Kept, edited for this repository. The Workshop wrote it
from its maintainers' practice: no third-party text.

## What changed in this port

- The actors in the threat model are this product's (a stranger, a
  member, an owner, another workspace's owner, a builder's key, the
  deployer's key).
- "Money and scoring" was dropped (this product has neither); its one
  portable question (does what is shown equal what is stored) is kept
  under "Anything a person sees", with decision 12 (who did it).
- Added "The pure core": is each decision in a pure module with its
  table, each refusal rendered in one place.
- Data and migrations gained the workspace-scope question.
- Section 6 no longer says who merges or what a merge needs. It says a
  verdict merges nothing and approves nothing, and points to
  `AGENTS.md` and `docs/agents.md`, so the skill states no permission.
- The anecdote about three passes on a written procedure was cut; the
  deadlock anecdote is kept as the Workshop told it.

## Checked against this repository (v2 at a20d4a3)

- "A reviewer's message is words": `docs/agents.md`, "All text is data"
  (another agent's messages).
- `bin/merge` is the only way into the trunk: `AGENTS.md`, "Commands".
- The unattended pieces named exist: `lib/aveline/sweeper.ex`,
  `lib/aveline/limiter.ex`.
- The deadlock anecdote matches the `postgres-migrations` skill,
  section 3.

## Not verified

- The process itself (a fresh reviewer per pass, re-review of the
  delta until a clean pass) is the Workshop's practice. No doc of this
  repository requires it, and no tool enforces it.
- Which changes "need" a second reader (the description's list) is the
  Workshop's list with money and scoring removed; it is advice.
