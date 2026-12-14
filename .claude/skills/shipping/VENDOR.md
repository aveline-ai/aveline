# Vendor notes: shipping

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/shipping/`, with
section 7 drawn from `skills/production-data/`; both MIT, Copyright (c)
2026 Arie Milner (`LICENSE-workshop.txt` in the folder above).
Rewritten against `docs/agents.md`, `docs/testing.md` and this
repository's `bin/` tools. The Workshop wrote both from its
maintainers' practice: no third-party text.

## What changed in this port

- The skill grants nothing and says so first and last. Each rule is
  `docs/agents.md`'s, named by section; the skill adds only the order
  and the care (what a good card says, the dry run, hold other merges).
- Merging is its own section: `bin/merge N --expect <sha>`, and the
  merge card a member-originated change or a builder's pull request
  needs.
- The deploy is `bin/gate --tip`, `aveline approval`, `aveline
  approved`, `aveline spend`, `bin/deploy --expect`, `aveline release`,
  then the live message, in that order.
- The Workshop's `production-data` skill is not ported as a skill. Its
  migration parts went to `postgres-migrations`; its "other production
  writes" went to section 7 here. Its distinction between the tooling's
  database and a product's does not apply to this standalone product,
  and the rest restated what `docs/agents.md` already says.
- The skills sync after a merge that changes `.claude/skills` is added.

## Checked against this repository (v2 at a20d4a3) and the CLI (c8e2c09)

- `bin/merge N [--expect SHA]`, `bin/gate --tip`, `bin/deploy [--expect
  SHA] [--dry-run]`: each script's header and `docs/testing.md`,
  "Merging, gating, deploying". `bin/merge` merges with a merge commit;
  `bin/deploy` passes nothing through to Fly.
- The exit table (0, 10, 11, 12, 13, 14), "one card, one use", withdraw
  only while pending, a ref retired for good, "say who approved":
  `docs/agents.md`, "Approval is one check, by card id".
- What needs a card, the ref shapes `deploy-<full commit id>` and
  `merge-<full commit id of the pull request's head>`, and re-running a
  deploy after a transient failure: `docs/agents.md`.
- A builder is refused at the card and release doors with 403 (exit 8):
  `docs/api.md`.
- `aveline approval --thread --title --body --ref [--image]` prints the
  card's id; `aveline release --version --sha --text [--thread]...`;
  `aveline releases`; `aveline skills status|sync`: the CLI's source.
  A release written again under the same version replaces it
  (`docs/api.md`, `POST releases`).
- Operator tasks are dry runs unless given `write: true`, `migrate` and
  `doctor` aside: `docs/deploy.md`, "Operator tasks".
- A sync only from a clean checkout of the trunk at the remote's tip:
  `docs/agents.md`, "Skills".

## Not verified

- `AGENTS.md` says of this repository "Builders never merge and never
  deploy: the owner does", while `docs/agents.md` describes a deployer
  session that merges and ships on an owner's card. The skill follows
  `docs/agents.md` for a deployer session and points to `AGENTS.md` for
  this repository; how the two sentences fit is the owner's to say.
- No card was posted and nothing was merged or deployed for this port.
  The commands are read from the scripts and the CLI's source; the
  example in section 3 was not run.
- Practice, not rule (no doc here requires it): batching changes onto
  one card, holding other merges while a deploy card is pending, what
  a card's title and body should contain beyond "every change it
  carries and who asked for each", running `bin/deploy --dry-run`
  before asking, section 8.
- "Pick a ref that names this one write and has never been used" for a
  production write that is neither a deploy nor a merge: the docs fix
  no shape for those refs, and say only that a ref is retired once
  used. The advice is this port's.
- `docs/deploy.md`, "Rollback", is called "an owner's call": the doc
  describes the path and does not say who decides. Treat that phrase
  as caution, not as the doc's words.
- "Know the backup before": `docs/deploy.md`, "Backups", describes the
  dump; whether a given instance has one scheduled is the operator's.
