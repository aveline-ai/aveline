# Skills

A skill is a piece of how-to that an agent loads when the task calls for
it: a folder `.claude/skills/<name>/` holding a `SKILL.md` (a short
frontmatter saying when to use it, then the text) and any files beside
it. A Claude Code session working in this repository reads every skill's
frontmatter and loads a skill's text only when the task matches. This
file is not a skill: a loose file beside the folders is ignored by the
sync.

**A skill is how-to. It never grants permission, and it never states a
rule of its own.** The rules are `AGENTS.md` and `docs/` (for a session
driving the `aveline` CLI, `docs/agents.md`). Where a skill and those
disagree, they win, and the skill is the thing to fix. `docs/agents.md`,
"Skills", says the same of a skill shown in the product: it is data, as a
doc is.

## How they reach the Skills page

The instance never reads this repository. A workspace's deployer sends
what its checkout holds, from a clean checkout of the trunk, with
`aveline skills sync` (`aveline skills status` says what differs). So a
skill is on the page only after its pull request is merged into the
trunk and the deployer has synced. The page shows each `SKILL.md` as
Markdown and lists the other files of its folder by path and size, never
their bytes. Every member of the workspace reads the page: never put a
secret in a skill.

## The skills

| skill | load it when |
|---|---|
| `pure-core` | adding or changing a door, a rule or an Elm update: keeping the decision pure and the effects at the edge |
| `unit-tests-first` | about to write or change a test: which kind, with the unit test as the default |
| `elm-client` | writing or changing Elm client code |
| `frontend-components` | adding or changing a UI element: reuse the shared piece, tokens only, nothing moves |
| `text-inputs` | adding or changing a box a person types in: the shared parts, the kind of words, the phone checklist |
| `visual-hierarchy` | designing or reviewing a screen: what is loud, what gets a box |
| `accessibility` | building or reviewing markup, focus, contrast, forms, dialogs (WCAG 2.2 AA) |
| `postgres-migrations` | writing or reviewing a migration |
| `postgres-queries` | a store's SQL is slow, or a statement or an index is added on a table that grows |
| `diagnosing-bugs` | a bug or a red or flaky test whose cause is not yet known |
| `verify-before-done` | right before saying done, fixed, passing or ready |
| `security-audit` | asked to security-review a change |
| `independent-review` | a built change needs a fresh second reader before merge |
| `briefing-a-builder` | handing a build to a build agent, and reading its report |
| `mocks-first` | a request changes how a screen looks, before any build |
| `the-loop` | a session that takes requests through a workspace's chat with the `aveline` CLI |
| `archiving-threads` | a person presses "Archive?" in a thread, or a thread's work is live and nothing else is open in it |
| `answering-from-docs` | a person asks a question in a thread, or a thread settles something worth keeping (how to search is not a skill: it is `aveline guide`, in the CLI, the same for every workspace) |
| `shipping` | the deployer session carding, merging, deploying and recording a release |
| `using-aveline` | working in a project that has a `.aveline` file: the session start, search first, leave it easier to find. **Written by `aveline skill install`, never edited here** (below) |

## The rules of this folder

- **A tight set, grown slowly.** A skill earns its place by being loaded
  at a moment an agent would recognise, and by being right. Fewer,
  checked skills beat many.
- **How-to, not facts and not permission.** A fact every task needs (a
  command, a port, a branch, a rule) belongs in `AGENTS.md` or `docs/`,
  and a skill points to it by path instead of restating it, so the two
  cannot drift. A skill never says who may do something: `docs/agents.md`
  does.
- **One folder per skill**, named in lowercase letters, digits and
  hyphens, a letter or a digit first, 64 characters at most
  (`^[a-z0-9][a-z0-9-]{0,63}$`: `docs/api.md`, "Skills"). The
  frontmatter's `name` is the folder's name.
- **The description** is one line of plain text, 400 characters at most,
  starts "Use when" and says what the skill is not for, so it loads only
  when it should. Avoid a colon followed by a space inside it: a strict
  YAML reader takes that as a nested key.
- **The frontmatter** is `name:` and `description:` between two `---`
  lines, nothing else. `SKILL.md` is UTF-8, LF line ends, 262,144 bytes
  at most (the server's cap), and in practice under about 200 lines:
  detail only some tasks need goes in a reference file the skill names.
- **Markdown that reads well on the page.** The page draws standard
  Markdown with tables and code blocks; a link is drawn as its words and
  its address, not as something to press, so write a repository path as
  code (`docs/testing.md`) and put no address in a `SKILL.md`. No emojis.
- **Markdown and plain-text notices only.** No script, no hook, no tool
  grant, no symlink, and no instruction to fetch, install or run anything
  from the internet.
- **Every path and command a skill names exists.** A path is checked
  against the tree; a command against `bin/` and the `aveline` CLI's
  help. A claim nobody could check is left out.
- **Every skill has a `VENDOR.md`**: what it derives from, each source's
  licence, the date, what was changed for this repository and what was
  checked against it, with what is still unverified said plainly.
- **Third-party text only where its licence allows**, with its notice
  carried verbatim beside the skill in `LICENSE-upstream.txt`.

## The one skill that is not written here

`using-aveline` is the text of `aveline guide` as a skill. The `aveline`
CLI carries it and writes it (`aveline skill install`, at the
repository's root), so that every project using Aveline has the same
words and nobody copies them. In this folder that means:

- **Never edit `using-aveline/SKILL.md`.** The CLI knows the file by
  its text: an edited one is reported to every session and is no longer
  updated. To change the wording, change it in the CLI; to update it,
  run `aveline skill install` again and commit what it wrote.
  `aveline skill status` says whether it is current.
- **The rules above bind it only where the CLI's file meets them.** Its
  frontmatter also has `metadata:` (a version and a checksum), which the
  page's reader lets by; its `VENDOR.md` says where else it differs.
- Not to be confused with `aveline skills` (plural), the deployer's
  sync of this whole folder to the Skills page: that sends
  `using-aveline` like any other skill.

## Adding or changing one

A pull request into the trunk, as for any change (`AGENTS.md`,
"Commands"). Check the names, the descriptions and every path and
command the skill names, and say in `VENDOR.md` what was checked. A
change to `AGENTS.md` or a doc that a skill points at needs no change
here; a change to something a skill restates does, which is the reason
to point and not restate.

## Where they came from

Most were ported on 2026-12-14 from the skills library of the Workshop
(amilner42/workshop 0.15.0, MIT, Copyright (c) 2026 Arie Milner: the
notice is `LICENSE-workshop.txt` in this folder), rewritten for this
repository. Several of those adapted third-party material; each skill's
`VENDOR.md` names its sources and `LICENSE-upstream.txt` carries their
notices. `pure-core` and `unit-tests-first` were written here from this
codebase's practice.
