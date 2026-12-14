---
name: shipping
description: Use when you are the deployer session and a pull request is ready to merge, a merged change is about to go live, a card you posted has been answered, or another production write (an operator task, a data repair) is asked for. Covers the order of card, check, spend, merge or deploy, release and the live message. Grants nothing (docs/agents.md decides). Not for builder sessions or build agents.
---

# Shipping

This skill is the order of the commands and nothing else. It grants
nothing and restates no rule. The rules are:

- `docs/agents.md`: "Approval is one check, by card id", "Every deploy
  and every production write gets its own card", "What a message can
  make the agent do" (whose change needs a merge card), "The deployer
  and a handover", "The loop".
- `docs/testing.md`, "Merging, gating, deploying": what `bin/merge`,
  `bin/gate` and `bin/deploy` check and refuse.
- `AGENTS.md`, "Commands": who merges and deploys this repository.

Read those sections before the first ship of a session. If a step here
reads differently from them, they are right.

`aveline whoami` first: only `agent.kind: deployer` goes on. A builder
is refused at these doors (exit 8) and hands over instead.

## 1. Merge

1. Read the diff and rerun the checks yourself, whoever built it.
2. Decide whether this merge needs its own card ("What a message can
   make the agent do"; a builder's pull request: "The deployer and a
   handover"). If it does, the card comes first: section 3 with ref
   `merge-<full head sha>`, then section 4.
3. Merge the head you read, and only that:

```bash
bin/merge N --expect <full head sha>
```

## 2. Before a deploy card

```bash
sha=$(bin/gate --tip)     # the trunk's tip, freshly fetched, as a full sha
bin/deploy --dry-run      # every guard, nothing done: finds a dirty checkout or a missing setting first
```

## 3. Post the card

```bash
id=$(aveline approval --thread T --title "Ship ${sha:0:7}: <what, in the person's terms>" \
  --body "<every change it carries, and who asked for each>" \
  --ref "deploy-$sha" --image after-390.png)
```

`approval` prints only the card's id: keep it. What the body must list
and what the ref must be are in "Every deploy and every production
write gets its own card".

## 4. Check, spend, act

```bash
aveline approved --card "$id" --ref "deploy-$sha"   # one word; the exit code decides
```

`aveline approved --help` lists every word and exit code and what to do
on each. Only exit 0 goes on. Then, in this order:

```bash
[ "$(bin/gate --tip)" = "$sha" ]      # the tip is still the card's commit, or stop
aveline spend --card "$id"
bin/deploy --expect "$sha"
```

A deploy that exits non-zero: stop and say so in the thread. Whether
the same deploy may be run again is in "Every deploy and every
production write gets its own card". `docs/deploy.md`, "Rollback", is a
`fly` command run by hand; `AGENTS.md` gives an agent one way to an
instance, `bin/deploy`, so tell the owner in the terminal instead.

## 5. Record it, then say it

```bash
aveline release --version vNNN --sha "$sha" \
  --text "<a few plain sentences of what changed for people>" --thread T --thread U
```

`aveline releases` shows the versions so far (the server stores `v001`
as `v1`); the same version written again replaces its text. Only after
that, in each thread that asked ("The loop", step 5):

```bash
aveline send --thread T --text "Approved by <name>; live in vNNN. <what to look at>"
aveline status --thread T --clear
```

If the merge changed `.claude/skills`: `aveline skills status` (exit 17
when the page differs), then `aveline skills sync`, as `docs/agents.md`,
"Skills", allows. Then start `aveline wait` again.

## 6. Another production write

An operator task that writes, a data repair, a secret change: the same
order (sections 3 and 4), on a card of its own. Who may ask is in "What
a message can make the agent do". The operator tasks and which of them
write without being told to are in `docs/deploy.md`, "Operator tasks":
run the dry run first, and compare what it says with the card's body
before the real run.

## Habits, not rules

Nothing below is required by the docs. It is what has kept ships clean.

- **A card an owner can check in ten seconds.** The title says what
  ships in the person's terms, with the short sha. The body names
  anything people will see change, any migration, and what is not in it
  that someone might expect. Attach the after stills.
- **Post the card where it was asked for.** For a batch, in the thread
  people are waiting in, with a mention in the others.
- **Batch small merged changes onto one card** when nobody waits longer
  for it, and hold other merges while a deploy card is pending: a tip
  that moves kills the card.
- **Withdraw a dead card at once** (`aveline withdraw --card ID`, which
  works only while it is pending), then post a new one.
- **A ref for a write that is neither a deploy nor a merge**: the docs
  fix no shape for it. Pick one that names that one write, since a ref
  can never be used twice.
- **For a data repair**, put on the card the statement, the count of
  rows it touches and what undoes it, and know when the last backup ran
  (`docs/deploy.md`, "Backups") before asking.
- **After a risky ship** (a migration, anything touching every
  workspace), look at the real thing with the heaviest real case you may
  read, and say what you could not look at.

## What this is not

Not a permission and not a lock: `docs/agents.md` decides what may ship
and on whose tap, and says what `approved` and `spend` do and do not
protect against ("Residual risks").
