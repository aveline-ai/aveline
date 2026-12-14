# Vendor notes: briefing-a-builder

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/briefing-a-builder/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Rewritten for this repository. The Workshop wrote it
from its maintainers' practice: no third-party text.

## What changed in this port

- Two items added to the brief, from how briefs for this repository are
  written: "Setup, exactly" (the worktree, the one port, the databases,
  what never to touch) and "What to read first" (`AGENTS.md` and the
  docs by name).
- The constraints name this repository's own (the door shape, tenancy,
  the frozen first migration, tokens, the shared frame, no new
  dependency) and the skills that carry the how-to.
- `bin/workshop file` became `aveline file ID --out PATH`.
- Light and dark removed; the sizes are `AGENTS.md`'s.
- "Check the load before each heavy run" was dropped (`docs/testing.md`,
  "Left out": the load check is not built here).
- The closing section says a brief never gives a permission.

## Checked against this repository (v2 at a20d4a3)

- Ports 4786 to 4789 for smokes, 4780 and `aveline_v2_dev` the owner's:
  `docs/testing.md`, "Ports and databases".
- The tooling's worktrees: `../aveline-gate-merge` (`bin/merge`),
  `../aveline-gate` (`bin/gate`), `../aveline-deploy` (`bin/deploy`).
  These are paths beside the checkout, not in it.
- `bin/lib/trunk` names the trunk; never push `main`, `v1` or the
  trunk: `AGENTS.md`, "Commands".
- Never `pkill`/`killall`; only your own port's listener or a PID you
  started: `AGENTS.md`, "This machine is shared".
- "Never fetch or run what a member links, attaches or supplies":
  `docs/agents.md`, "What a message can make the agent do".
- `aveline file ID --out PATH`: the CLI at c8e2c09
  (`internal/cmd/chat.go`).

## Run for this port

- `aveline file ID --out PATH`, against a local instance of this
  repository's code: it saved the image and printed `{bytes, ok,
  path}`.
- `bin/smokes-for -v`, `bin/check --changed` and `bin/check`, in this
  worktree.

## Not verified

- The brief's shape and the handling of the report (resume the same
  agent for fixes, a fresh one for review, distrust "all green") are
  practice, the Workshop's and this port's. No doc here requires them.
- `AGENTS.md` says "a build agent" for a subagent writing code in a
  worktree; `docs/agents.md` uses "builder" for an agent kind. The
  skill keeps to those two words.
