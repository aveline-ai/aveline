# Vendor notes: mocks-first

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/mocks-first/`, MIT,
Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the folder
above). Rewritten for this repository and the `aveline` CLI. The
Workshop wrote it from its maintainers' practice: no third-party text.

## What changed in this port

- `bin/workshop send` became `aveline send`, with a worked `--cell`
  example.
- Light and dark removed; a bullet added that an option must stay
  inside the decided layout (decisions 14 to 17) or say that it
  reverses one.
- "The planning session never writes code, a mock included" (a
  Workshop rule about which session makes a mock) was dropped: no doc
  here says it. The skill says only how a mock is made (a scratch
  branch never merged, on your own port and database).
- "Never a real person's data" added to the mock's content.
- The closing section points to what a member's request may lead to.

## Checked against this repository (v2 at a20d4a3) and the CLI (c8e2c09)

- `aveline send --thread T --text ... --cell "Variant|Page=PATH"`
  (repeat, up to 24 images), `--grid FILE`, `--image` (up to 10),
  `--reply` (repeat): `internal/cmd/chat.go`. `--cell` with `--reply`
  and `--text` in one message is accepted; `--cell` with `--image` or
  with `--grid` is a usage error.
- A grid: at most 24 images, 6 variants, 12 pages, names of 1 to 40
  characters, a cell may be missing
  (`lib/aveline/chat/grids/rules.ex`).
- Replies: at most four, each at most 40 characters
  (`lib/aveline/chat/rules.ex`).
- "A member's request: discuss, mock, and build on a branch, up to a
  card": `docs/agents.md`.
- The sizes: `AGENTS.md`, "UI".

## Updated 2026-12-14: a person's review of a grid

Written before a person could review a grid in the viewer; brought up
to it. Section 2 now says when images are a grid (two or more looks of
one thing, or one look at two or more sizes or screens; "a single image
or two go as `--image`" became "one image, or images that are not looks
of one thing"), that the message tells the person what they can do
(the example's `--text` does: its words changed, and "Three ways"
became "Two ways", which is what it shows; its flags are as they were
run), and what comes back. Checked against
this repository (v2 at d6b3698), by reading, not by a run:

- A review's words (`Review of the mocks in message <id>`; then, since
  v23, a line for each variant picked whole, `<n>. picked | variant:
  "<variant>" | all <k> pages`; then `<n>. picked|not picked | cell:
  "<variant>" / "<page>" | note: "<note>"` or `no note` for every other
  item; then the comment's lines): `Aveline.Chat.Reviews.Rules.words/1`,
  `whole_line/2` and `item_line/2` (`lib/aveline/chat/reviews/rules.ex`).
- A grid that only shows (`aveline send --look`, `"ask": "look"`; the
  skill's "Say what the grid asks", added with the feature): the door's
  check is `Aveline.Chat.Grids.Rules.check/2`, a pick sent for one is
  refused by `Aveline.Chat.Reviews.Rules.check/3`, and its words
  (`Notes on the pictures in message <id>`, then `<n>. cell:
  "<variant>" / "<page>" | note: "<note>"`) are `words/1` and
  `note_line/2` there.
- The agent's line: the message's own kind (`text`), with `review:
  {grid_message_id, items: [{variant, page, variant_name, page_name,
  file_id, picked, note}], comment}` on that line only:
  `Aveline.Chat.Wire.agent_message_json/3` (`lib/aveline/chat/wire.ex`).
- 6 variants, 12 pages, 24 images, names of 1 to 40 characters:
  `lib/aveline/chat/grids/rules.ex`, as above.
- "It has the authority of a message from that person and no more, and
  a pick is never an approval": `docs/agents.md`, "Questions in the
  chat".

## Run for this port

Against an instance of this repository's own code (v2 at 06bc3e7) on a
local port, with the CLI built from aveline-ai/cli at c8e2c09:

- The skill's example, as written (four `--cell`s, two variants by two
  pages, with `--text` and two `--reply`s): exit 0, one message with
  four files and the two replies.
- `aveline send --thread T --text ... --image FILE`: exit 0.
- Five replies, and a reply of more than 40 characters: refused, exit
  5.

## Not verified

- The review update was not run: no grid was posted and no review sent
  for it (the repository's tests and smokes cover both).
- How the grid draws in the browser was not looked at for this port
  (the smokes cover it).
- The anecdote about a chart flattened by one large value is the
  Workshop's.
- Sections 2 to 5 are practice; no doc here requires mocks before a
  build.
