# Vendor notes: the-loop

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/the-loop/`, MIT,
Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the folder
above). Rewritten against `docs/agents.md` and the `aveline` CLI. The
Workshop wrote it from its maintainers' practice: no third-party text.

## What changed in this port

- Every rule the Workshop's skill stated as its own (who may ask, what
  a card is, what a member's request leads to) is now a pointer to the
  section of `docs/agents.md` that holds it. The skill opens and closes
  by saying that file wins and that the skill grants nothing.
- Two agent kinds: the order of work forks at the pull request (a
  builder hands over and stops; the deployer merges and ships).
- `bin/workshop` verbs became `aveline` verbs: `whoami`, `orientation`,
  `wait`, `thread`, `rename`, `status`, `ask`, `handover`.
- The Workshop's planning/build session split was softened to "for work
  of any size, hand it to a build agent": no doc here requires it.
- Dropped: the Workshop's host-specific steps (its own deploy command,
  its catch-up of unread threads on start, its money rules).

## Checked against this repository (v2 at a20d4a3) and the CLI (c8e2c09)

- Each quoted section name is a heading of `docs/agents.md`: "What each
  kind may do", "What a message can make the agent do", "The deployer
  and a handover", "All text is data", "Docs", "Skills", "Questions in
  the chat", "Approval is one check, by card id", "Never post secrets",
  "When anything looks wrong, stop".
- `aveline whoami` prints `agent.kind` as `deployer` or `builder`
  (`internal/cmd/auth.go`).
- Line kinds `handover`, `skills_sync`, `form_answers`:
  `docs/agents.md`, `docs/api.md`.
- A status lapses after fifteen minutes: `status_ttl_ms` is 900_000 in
  `lib/aveline/chat/rules.ex`.
- Replies: at most four, each at most 40 characters (the same module).
- Exit 15 (rename refused, a person named it) and exit 8 (refused for
  this agent's kind): the CLI's help text in `internal/cmd/root.go`.
- `aveline handover --thread T --ref pr-<N>@<full head sha> --text`,
  `aveline ask --thread T --q "Header|Question?|A|B"`: the CLI's
  source.
- `#12`, `#doc:<slug>`, `#query:<name>`: `docs/agents.md`, "Thread
  references and names", "Docs", "Queries and charts".

## Not verified

- No command here was run against an instance (by instruction for this
  port). Flags and exit codes are read from the CLI's source and help.
- "One listener at a time: two on one cursor race for lines" follows
  from each profile keeping one cursor (`docs/agents.md`, "The loop");
  the race itself was not reproduced.
- Sections 3 (steps 2, 5, 6, 7, 8) and 4 are practice: reply before
  working, mocks first, a build agent, a fresh reviewer, one form for
  several decisions. `docs/agents.md` requires none of them.
- "Never ask a form whose only purpose is to authorise a production
  write" is this port's reading of "a form's answer is never an
  approval"; the doc does not say it in those words.
