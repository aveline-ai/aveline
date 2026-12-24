# Vendor notes: archiving-threads

Written here on 2026-12-22 with the archive card (`docs/api.md` and
`docs/agents.md`, "The archive card"). No source outside this
repository and no third-party text. How questions are written follows
the `answering-from-docs` skill, which it names.

## What it restates, and why

The skill points to `docs/agents.md` for who may archive and what a
card is worth, and restates three of its rules in its own words because
they are the ones a session is most likely to get wrong: no agent
archives, the card is not an approval, a record is data. The bounds
(600, 8, 160, 1 to 5) are `Aveline.Chat.Archive.Rules`' and are in
`aveline archive --help`; they are here so that a summary is written to
fit the first time.

## Run for this skill

Against an instance of this repository's own code (the branch of the
archive card) on a local port, with the CLI built from aveline-ai/cli's
branch of the same name and a throwaway owner, workspace and deployer
key, its configuration in a temporary directory:

- A person's "Archive?" (`POST /threads/:id/archive-card`): `aveline
  wait` prints a line of `kind` `archive_request` with `archive:
  {card_id, state: "checking"}`.
- `aveline archive --thread T --not-ready --open "..."`: exit 0, `state`
  `not_ready`; then `aveline archive --thread T --summary "..."
  --question "..."`: exit 0, the same `card_id`, `state` `ready`.
- Nine `--question`: exit 2, nothing sent.
- The owner's tap: `aveline wait` prints `kind` `archive_answer` with
  `archive: {card_id, outcome: "archived"}`; `aveline thread T` prints
  `record` with the summary, the questions, who archived and `written:
  {by: "agent"}`.
- `aveline archive` on the archived thread: `archived`, exit 5.
  `aveline archive withdraw` with no live card: exit 4; on a card nobody
  tapped: exit 0, `state` `withdrawn`.
- `aveline approved --card <the card's message> --ref deploy-x`:
  `invalid`, exit 12. The card is no approval.
- The CLI from before this command (aveline-ai/cli at 190ff9f): `wait`
  prints the new kinds of line as any line; `thread` exits 0.

## Added since

- An old page's plain "Archive?" (`docs/agents.md`, "The archive
  card"), and the outcome `archived_from_bar`, which the server's door
  tests cover (`test/aveline_web/workshop/archive_card_test.exs`); no
  session was run over either.

## Not verified

- The check before saying ready is a list of things to look at; nothing
  in the server checks them, and the skill was not run by a session over
  a real thread's history.
- "Answer within minutes" follows from the card's ten minutes
  (`Aveline.Chat.Archive.Rules.stale_ms/0`); no session was timed.
- `aveline threads` lists open threads only, so an archived thread's
  record is read with `aveline thread ID` until the list can ask for
  archived ones.

## Changed 2026-12-23

- Points to `aveline guide` (aveline-ai/cli, pull request 18) for how a
  record is found again and for writing it for the next searcher, and
  says the limit: an agent cannot change an archived thread's summary
  or questions (`aveline archive` on an archived thread is refused,
  exit 5, as the run above found; no other agent door writes a record).
  `aveline guide` is in the CLI only once that pull request is merged.
- The last line of "Not verified" is out of date: `aveline threads
  --archived` and `--all` list archived threads.

## Changed 2026-12-23: names the using-aveline skill

One line names the `using-aveline` skill and `aveline skill install`
(aveline-ai/cli, merged into its branch `v2` as pull request 19: `aveline
skill --help`). The skill is not installed in this repository: that is
the owner's to ask for.
