# Vendor notes: the-loop

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/the-loop/`, MIT,
Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the folder
above). Rewritten against `docs/agents.md` and the `aveline` CLI. The
Workshop wrote it from its maintainers' practice: no third-party text.

## What changed in this port

- The skill is the order of the commands, each step naming the section
  of `docs/agents.md` to read. It restates none of that file's rules:
  whose word a line is, what a member's request may lead to, what is
  data, what to do when something looks wrong are pointers.
- What is practice and not a rule is in one section, "Habits, not
  rules": reply before working, mocks first, a build agent, a fresh
  reviewer, one thread a request, one form for several decisions.
- Two agent kinds: after the pull request a builder hands over, the
  deployer follows the `shipping` skill.
- Second pass (the same day): "Never ask a form whose only purpose is
  to authorise a production write" was this port's own reading and is
  cut; the skill points to "Questions in the chat", which says a form's
  answer is never an approval. The "Do not" list, which restated rules,
  is gone.
- Dropped from the Workshop's: its own deploy command, its catch-up of
  unread threads on start, its money rules, its rule about which
  session writes code.

## Run for this port

Against an instance of this repository's own code (v2 at 06bc3e7) on a
local port, with the CLI built from aveline-ai/cli at c8e2c09 and a
throwaway owner, workspace, deployer key and builder key:

- `aveline whoami`, `aveline orientation`: exit 0; `agent.kind` is
  `deployer` or `builder`.
- `aveline wait` as a background command: it blocks until a person
  writes, prints one JSON line a message and then `{"cursor": N}`, and
  exits 0. Lines seen: `kind` `text` (with `role` and `author_id`),
  `answer` (a card's tap), `handover`, `form_answers`, `skills_sync`
  (no thread, no text).
- `aveline thread 1`, `aveline send --thread T --text ...`: exit 0.
- `aveline rename --thread T --title two-to-four-words`: exit 0; after a
  person named the thread, `named`, exit 15.
- `aveline status --thread T --state building --text ...`: its answer
  carries an expiry fifteen minutes on; `--state queued` carries none;
  `--clear` clears.
- `aveline ask --thread T --q "Header|Question?|A|B"`: a form; the
  owner's answer arrives as `form_answers`.
- `aveline handover --thread T --ref pr-<N>@<full head sha> --text ...`:
  exit 0 with a builder's key in its own thread, and the deployer's
  `wait` prints it; with the deployer's key `builder_only`, exit 8.
- `--reply`: five are refused ("At most 4 replies"), one of more than
  40 characters too, both exit 5.

## Not verified

- "One listener a profile" is `aveline wait --help`'s warning ("Any
  other way of running it can lose lines"); two listeners were not run
  against each other.
- The habits are practice; `docs/agents.md` requires none of them, and
  the skill says so.
