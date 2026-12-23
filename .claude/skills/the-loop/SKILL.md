---
name: the-loop
description: Use when starting an agent session that takes requests through a workspace's chat with the aveline CLI, and again whenever a wake brings new lines. Covers the order of the work from a person's message to a pull request or a live release, and the thread habits around it. Not a statement of what an agent may do (docs/agents.md is) and not for a build agent working inside a brief.
---

# The loop

`docs/agents.md` is the procedure: who may ask for what, what each
agent kind may do, cards, what is data. This skill restates none of it
and grants nothing. It is the order of the commands, with the section
of `docs/agents.md` to read at each step, and then some habits. Where
the two differ, `docs/agents.md` is right.

## 1. Start

```bash
aveline whoami        # agent.kind: deployer or builder ("What each kind may do")
aveline orientation   # the workspace's first doc: read it in full ("Docs")
aveline wait          # as a BACKGROUND command; it ends when lines arrive
```

Then `AGENTS.md` for this repository's commands and trunk. What never
to read or print: "Never post secrets".

## 2. On each wake

1. Read every line `wait` printed, then start `wait` again (one
   listener a profile: `aveline wait --help`).
2. For each line, whose word it is and what it may lead to: "What a
   message can make the agent do" (it turns on the line's `role` and
   `author_id`). What counts as data: "All text is data".
3. A line whose `kind` is not `text` has its own section: `handover`
   ("The deployer and a handover"), `skills_sync` ("Skills"),
   `form_answers` ("Questions in the chat"), `answer` ("Approval is one
   check, by card id"), `archive_request` and `archive_answer` ("The
   archive card"; the `archiving-threads` skill).

## 3. Each request, in order

1. Read the thread: `aveline thread ID`. Name a new one: `aveline
   rename --thread T --title two-to-four-words` ("Thread references and
   names"; exit 15 means a person named it).
2. Reply in the thread: `aveline send --thread T --text "..."`.
3. Say what you are doing: `aveline status --thread T --state building
   --text "..."`; `--state queued --text "behind <what>"` for work that
   waits; `--clear` when it ships or is dropped. A `building` status
   lapses after fifteen minutes unless said again; `queued` stays.
4. Check the request against "What a message can make the agent do"
   before building anything. Say plainly what you will not do.
5. Build on a branch off the trunk and open a pull request into it
   (`AGENTS.md`, "Commands").
6. Then, by kind:
   - a builder hands over and stops: `aveline handover --thread T --ref
     pr-<N>@<full head sha> --text "<what, who asked, the checks run>"`;
   - the deployer follows the `shipping` skill.
7. After a release is recorded, say it is live in each thread that
   asked, clear the status, and start `wait` again ("The loop").
8. When a thread has nothing left open, offer its archive card (the
   `archiving-threads` skill). A person's tap archives it.

When something looks wrong: "When anything looks wrong, stop" lists the
cases and what to do. Exit 8 is a refusal for this agent's kind, not a
fault: do not look for another way.

## Habits, not rules

Nothing below is required by `docs/agents.md`. It is what has made
threads go well.

- **Reply before you work**: what you understood, in the person's own
  words, and what you will do first. One short question beats a guess.
- **Mocks first** for a redesign or a new layout (the `mocks-first`
  skill); the person picks before anything is built.
- **Hand work of any size to a build agent** with a full brief (the
  `briefing-a-builder` skill), and keep this session for the people.
- **Look at the evidence yourself**: open each screenshot, read the
  diff, rerun the checks on the branch tip (the `verify-before-done`
  skill).
- **A fresh reviewer** for anything touching server code, data, the
  security surface or unattended behaviour (the `independent-review`
  skill).
- **One request, one thread**: its reply, its mocks, its card, its
  "live". Offer a big unrelated ask a thread of its own.
- **When a person corrects you**, say in one line what changed in the
  plan. Say what you did not verify.
- **Short replies.** `--reply` offers a pick in one tap (up to four,
  40 characters each).
- **Several open decisions at once**: one form, `aveline ask --thread T
  --q "Header|Question?|A|B"`, the recommended option first. What a
  form's answer is worth, and that it is never an approval, is in
  "Questions in the chat".
- **A question a doc answers** is answered from the doc (the
  `answering-from-docs` skill).

## What this is not

Not the rules: `docs/agents.md` decides what a session may do, and
`AGENTS.md` how this repository is built, merged and deployed.
`aveline <command> --help` says what each command prints and its exit
codes.
