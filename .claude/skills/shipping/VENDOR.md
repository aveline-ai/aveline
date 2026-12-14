# Vendor notes: shipping

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/shipping/`, with
"Another production write" drawn from `skills/production-data/`; both
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Rewritten against `docs/agents.md`, `docs/testing.md` and
this repository's `bin/` tools. The Workshop wrote both from its
maintainers' practice: no third-party text.

## What changed in this port

- The skill is the order of the commands. Every rule it used to restate
  (what a card must say, what approval is, one card one use, a ref
  retired for good, when a deploy may be rerun, what a member's request
  may lead to) is now a pointer to the section of `docs/agents.md` or
  `docs/testing.md` that holds it.
- The exit-code table is gone: `aveline approved --help` lists every
  word, its code and what to do, so the skill points there.
- What is practice and not a rule is in one section, "Habits, not
  rules": what makes a card easy to check, batching, holding merges,
  the ref for a write that is neither a deploy nor a merge, the backup,
  the look after a risky ship.
- The Workshop's `production-data` skill is not ported as a skill. Its
  migration parts went to `postgres-migrations`; its other production
  writes are section 6 and two habits here.
- Second pass (the same day): `AGENTS.md` used to say "Builders never
  merge and never deploy: the owner does", against `docs/agents.md`.
  That sentence was corrected in `AGENTS.md`, and the hedge the skill
  carried because of it is gone. "Rollback is an owner's call" was cut:
  the skill now says what the docs do, that the rollback is a `fly`
  command by hand and that `AGENTS.md` gives one way to an instance,
  `bin/deploy`.

## Run for this port

Against an instance of this repository's own code (v2 at 06bc3e7) on a
local port, with the CLI built from aveline-ai/cli at c8e2c09 and a
throwaway owner, workspace, deployer key and builder key:

- `aveline whoami`: `agent.kind` is `deployer` or `builder`.
- `bin/gate --tip`: prints the trunk's tip as a full sha, exit 0.
- `aveline approval --thread T --title ... --body ... --ref deploy-<sha>
  --image FILE`: prints only the card's id.
- `aveline approved --card ID --ref REF`: `pending` 10; `invalid` 12
  with another ref; after the owner's tap `approved` 0; after a spend
  `spent` 13; a withdrawn card `withdrawn` 14; a declined one
  `declined` 11. The inbox line for the tap has `kind: answer`.
- `aveline spend --card ID`: exit 0 once; a second is `spent`, exit 5.
- `aveline withdraw --card ID`: exit 0 while pending; an answered card
  is refused (`not_pending`, exit 5).
- A second card with a ref already used: `ref_taken`, exit 5. A ref of
  another shape (`repair-...`) is accepted.
- A builder's key at `approval` and at `skills status`: `deployer_only`,
  exit 8.
- `aveline release --version v001 --sha SHA --text ... --thread T
  --thread U`: recorded as `v1`; written again, the same release with
  the new text. `aveline releases` lists it.
- `aveline send --thread T --text ...`, `aveline status --thread T
  --clear`: exit 0.
- `aveline skills status`: exit 17 when the page differs, 0 when it
  does not. `aveline skills sync` from a clean checkout at the trunk's
  tip: 17 skills sent. From a checkout with an uncommitted change under
  `.claude/skills`: `skills_dirty`, exit 2, nothing sent.
- `bin/deploy --dry-run`: with no app named it refuses, exit 1. With a
  made-up app name and an untracked `fly.toml` made from the example it
  passes every guard, prints what it would do and exits 0; the same
  with `--expect <tip>`. Read first: the dry run ends before the lock,
  the gate and any `fly` command (it only checks that `fly` is on
  PATH).

## Read, not run

- `bin/merge` was not run (it merges). Its flags (`N`, `--expect SHA`,
  `--smokes`, `--no-smokes`) and its order are from `bin/merge --help`
  and `docs/testing.md`.
- `bin/deploy` without `--dry-run`, and a rerun after a transient
  failure, were not run.
- The operator tasks of section 6 were not run on a production
  instance; `mix aveline.sign_in_link`, `create_workspace` and
  `mint_deployer` were run locally with `--write`.

## Not verified

- The habits are practice, the Workshop's and this port's; no doc here
  requires them, and the skill says so.
