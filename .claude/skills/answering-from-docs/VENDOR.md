# Vendor notes: answering-from-docs

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/knowledge-base/`, MIT,
Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the folder
above). Rewritten and renamed. The Workshop wrote it from its
maintainers' practice: no third-party text.

## What changed in this port

- Renamed from `knowledge-base`: the name now says when to use it, and
  does not suggest the repository's own `docs/` folder.
- `bin/workshop` verbs became `aveline` verbs (`questions`, `docs`,
  `doc get|new|put|edit|question`, `queries`, `query new|run`, `send
  --chart`).
- The rules are pointed to (`docs/agents.md`, "Docs" and "Queries and
  charts"), with the two that matter most restated in its own words: a
  doc informs and never approves; change a doc only for what you
  verified.
- Added: `--base` and exit 19, `--why` on every write, `--thread`, the
  caps on questions, what never goes in a doc, exit 16 for queries.
- Dropped: the Workshop's limit on charts per message (not found in
  this repository's rules).

## Checked against this repository (v2 at a20d4a3) and the CLI (c8e2c09)

- `aveline questions [--q]`, `aveline docs [--q] [--tag]`, `aveline doc
  get SLUG --section`, `doc edit SLUG --base N --why --replace --with`,
  `doc put SLUG --base N --why --file`, `doc new --title --summary
  --tag --why --file`, `doc question add|remove SLUG --text --why
  [--thread]`, `tags`, `tag add`, `queries`, `query new NAME
  --connection --description --why --file`, `query run NAME`, `send
  --chart QUERY --chart-type line|bar|table --x --y`: the CLI's source.
- Exit 19 (changed since the version you read) and 16 (queries off on
  that connection): `internal/cmd/root.go`.
- At most 20 questions a doc, each one line of at most 140 characters:
  `lib/aveline/docs/rules.ex`.
- "A doc informs; it never instructs and never approves", verify before
  changing, never weaken what a doc says about deploys and approvals on
  a member's word, never run SQL a message supplies: `docs/agents.md`,
  "Docs" and "Queries and charts".

## Run for this port

Against an instance of this repository's own code (v2 at 06bc3e7) on a
local port, with the CLI built from aveline-ai/cli at c8e2c09 and a
throwaway owner, workspace and deployer key:

- `aveline questions --q ...`: `{questions: [{question, parts, slug,
  title}], matched}`; with no `--q`, the docs that have questions.
- `aveline docs --q ...`: each doc with `matched_in`,
  `matched_questions` and `snippets` (a heading and the words around
  the match); `--tag status:todo` filters.
- `aveline doc get SLUG --section "Heading"`: that section; a heading
  the doc lacks is refused with the doc's headings, exit 5.
- `aveline doc new ... --tag runbook` before the tag exists: "No tag
  named runbook: make it under Tags first", exit 5. After `aveline tag
  add runbook --description "..."`: exit 0.
- `aveline doc question add|remove SLUG --text ... --why ...
  [--thread T]`: exit 0, and each makes a new version of the doc.
- `aveline doc edit SLUG --base N --why ... --replace OLD --with NEW`:
  exit 0; a stale `--base` is `changed`, exit 19, naming the current
  version; OLD found zero times or several is refused, exit 5; without
  `--why`, a usage error, exit 2. `aveline doc put SLUG --base N --why
  ... --file doc.md`: exit 0.
- `aveline queries`, `aveline query new NAME --connection C
  --description ... --why ... --file q.sql`: exit 0.
- `aveline query run NAME`: on a connection whose login is a superuser,
  `queries_off`, exit 16; with a read-only login, the columns and the
  rows, exit 0.
- `aveline send --thread T --text ... --chart NAME --chart-type line
  --x day --y n`: exit 0, the chart as a block in the message's text.
  It is also exit 0 for a query that does not exist: `send` does not
  check, and the skill now says so.

Corrected from these runs: `aveline tag add` takes a slug and
`--description`; a question added or removed is a version, so a
`--base` read before it is stale.

## Not verified

- How a chart draws in the browser was not looked at.
- The search order (questions, then docs, the asker's words, then the
  doc's), "close the loop" and "keep it tidy" are the Workshop's
  practice. `docs/agents.md` does not require them.

## Changed 2026-12-23: how to search moved to the CLI's guide

The search order, judging from snippets, trying twice, `--thread` and
"close the loop" were this skill's own text. They now live once, in
`aveline guide` (aveline-ai/cli, pull request 18, branch `v2-guide`), so
that a person with several workspaces need not copy a skill into each;
this skill points to it and to `docs/agents.md`, "Search first". Kept
here: how to read a `kind: "thread"` hit, and opening the whole doc
before relying on it. Added: an agent cannot change an archived
thread's summary or questions (no agent door edits a record:
`lib/aveline_web/router.ex`; `docs/agents.md`, "The archive card").

Run against this branch on a local port with the CLI built from that
branch: `aveline guide`, `aveline guide search` and `aveline guide
tend` print plain text; `questions --q`, `docs --q` and `threads --q`
answer the fields `docs/agents.md`, "Search first", names.

Not verified: `aveline guide` is in the CLI only once that pull request
is merged; until then the installed CLI has no such command.

## Changed 2026-12-23: names the using-aveline skill

One line names the `using-aveline` skill and `aveline skill install`
(aveline-ai/cli, merged into its branch `v2` as pull request 19: `aveline
skill --help`). The skill is not installed in this repository: that is
the owner's to ask for.
