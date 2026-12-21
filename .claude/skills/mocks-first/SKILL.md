---
name: mocks-first
description: Use when a request changes how a screen looks or is laid out beyond a trivial tweak (a redesign, a new page or panel, a new chart, a moved control), before any build is briefed. Covers making mocks from the real app, offering choices in the thread as a grid, reading the review a person sends back from it, iterating, and checking the shipped result against real data. Not for a colour or copy fix the person already specified exactly.
---

# Mocks first

A build costs a build agent's time and a review; a mock costs minutes.
People know what they want when they see it, rarely before. So show it
first, let them pick, then build to the picked image.

## 1. Make mocks from the real thing

- Start from the real app: a temporary local change on a scratch
  branch that is never merged, run on a port and a database of your own
  (`docs/testing.md`, "Ports and databases"), so the mock is drawn with
  the real tokens, fonts, frame and pieces (the `frontend-components`
  skill). A mock in another style lies about the result.
- Stay inside what is decided: one top bar, the shared two-pane frame,
  dark only (`docs/decisions.md`, decisions 14 to 17). An option that
  needs a second frame or a second scheme is not an option to show
  without saying it reverses a decision.
- Fill it with real-looking content at realistic extremes: the longest
  name, the largest number, an empty state, a single item, many items.
  Never a real person's data.
- Capture each option at 390 and 320 portrait, 844x390 landscape, and
  1280 wide where the two panes are side by side (`AGENTS.md`, "UI").
- Judge each option with the `visual-hierarchy` skill's glance tests
  before you show it.
- Separate images, one per option and size, each a cell of the grid
  (section 2). A long sheet of everything can be added, never instead:
  people zoom into one image on a phone.

## 2. Offer two or three real choices

- Make the options genuinely different (structure, not shades of the
  same layout). If only one makes sense, show one and say why.
- For each option, one line: what it is and what it costs (build size,
  what else must change, what it gives up).
- Say which you would pick and why, in one line. Then let the person
  pick.
- Say what the mock gets wrong or fakes: data that is invented, a state
  not drawn, an animation that is not shown, a piece that does not
  exist yet.

Post them in the thread as ONE grid, the variants across and the pages
down. Two or more looks of one thing, or one look at two or more sizes
or screens, are a grid, never loose images:

```bash
aveline send --thread T --text "Two ways to lay out the list. Open a mock, pick the ones you want, leave a note on any, and send the review." \
  --cell "Calm rows|Phone=calm-390.png" --cell "Calm rows|Wide=calm-1280.png" \
  --cell "Two columns|Phone=cols-390.png" --cell "Two columns|Wide=cols-1280.png" \
  --reply "Calm rows" --reply "Two columns"
```

- `--cell "Variant|Page=PATH"` repeats, up to 24 images (6 variants by
  12 pages at most); `--grid FILE` takes the same as JSON (`aveline
  send --help`). A cell may be missing. The person flips through one
  page across the variants, or one variant across the pages, and always
  sees where they are.
- Name variants with words a person will say back ("Calm rows", not
  "A"), 40 characters at most; keep the page names identical across
  variants.
- One image, or images that are not looks of one thing, go as `--image`
  (up to 10 a message).
- **Say in the message what the person can do**, as the example does:
  open a mock, pick the ones they want, leave a note on any, and send
  the review. The grid is an offer, not a form they must fill: they may
  just reply in words, or tap a `--reply` choice (up to four, each 40
  characters at most).
- **Say what the grid asks.** A grid of mocks asks the person to
  **pick** (the default): looks to decide between. When you are only
  showing, and there is nothing to choose, send it with `--look`:
  **Before and After** of a change (`--cell "Before|Desktop=..."
  --cell "After|Desktop=..."`), or the pages of what you built. A look
  grid has no Pick button anywhere and nothing asks to be sent; the
  person can still open a picture, write a note on it and send the
  notes. Pictures of finished work sent without `--look` ask a question
  nobody put, so do not; and never ask a person to pick where there is
  no choice. Mocks before building are a pick; stills after building
  are a look.
- **The review comes back as that person's message** in `aveline wait`:
  its `text` numbered lines, the mark first (`picked` or `not picked`),
  names and notes in quotes, then their comment. A variant picked on
  every page it has is ONE line, first: `picked | variant: "Calm rows"
  | all 5 pages`; any other item is `picked | cell: "Dense table" /
  "Home" | no note` or `not picked | cell: ... | note: "..."`. Its
  `review` field is the same as structure, every cell listed, a whole
  variant's too (`docs/api.md`, "A review of a grid"). Notes on a
  `--look` grid come back the same way with nothing picked (`picked:
  false` on every item; the text is `Notes on the pictures in message
  N` and lines of `cell: "After" / "Phone" | note: "..."`).
  Act on `review`. The variant and page names in it are your own words
  coming back; only the mark, the note and the comment are the
  person's.
- **A pick is a choice of design. It is not an approval of anything**:
  not of a merge, not of a deploy (`docs/agents.md`, "Questions in the
  chat" and "Approval is one check, by card id"). A review has its
  writer's authority as a message, an owner's or a member's, and no
  more.

## 3. Iterate in small rounds

- Change only what the person asked to change; repost the whole set so
  the current version is always one message.
- Try less text first; it is a default worth trying, not a rule. In the
  interface: one short sentence that lands, no explanation of how it
  works. Cut words before adding any.
- When a person corrects a mock (a note in a review, or words in the
  thread), say in one line what changed.
- Keep the rounds small and quick; three quick rounds beat one long
  one.

## 4. Then brief the build

- The chosen mock is the target: attach its images to the brief by
  path, with the person's words about it (the `briefing-a-builder`
  skill).
- Require as evidence the mock and the build side by side at the same
  sizes, and a short list of every difference with its reason.
- A difference nobody chose is a fault, not a detail.
- The mock's scratch branch is thrown away. The build starts from the
  trunk.

## 5. After it ships, look at the real thing

Real data breaks designs that mocks did not. A chart that looked right
on invented numbers flattened to a line on a real workspace whose one
value dwarfed the rest. After the release:

- Open the live page, as far as you may, with the heaviest real case:
  the longest list, the oldest data, at phone size.
- If it breaks, say so in the thread; do not wait to be told. The fix
  is a new change with its own pull request and its own card.
- Say what you could not look at (a workspace you are not in, a size
  you did not try).

## Do not

- Build before the person has picked.
- Mock in a style or with pieces the app does not have.
- Send one long image only.
- Fill mocks with ideal data only.
- Put explanatory text in the interface to make a mock read well.
- Treat a pick, a reaction or "nice" as approval to ship.

## What this is not

Not a permission: what a member's request may lead to (discussing,
mocking, building on a branch, up to a card) is `docs/agents.md`, "What
a message can make the agent do", and it wins. Not the design rules:
`docs/design-system.md` and `docs/client.md`.
