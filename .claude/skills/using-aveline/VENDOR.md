# Vendor notes: using-aveline

Not a Workshop skill and not written here. `SKILL.md` is written by
the `aveline` CLI (aveline-ai/cli, branch `v2`, at 296a789: skill
version 3, which adds the skills as a fourth place to search), by
running
`aveline skill install` at this repository's root on 2026-12-24. Its
text is the CLI's own: the same words as `aveline guide`, assembled
from one source in the CLI, the same for every project that uses
Aveline. No third-party text.

## Never edit it here

- **The file is the tool's bytes.** `aveline skill status` says
  `current` only while its text is, to the byte, the one the CLI
  released; any edit makes it `edited`, which the CLI then reports to
  every session (`aveline whoami`, `skill.tell`) and refuses to replace
  without `--force`.
- **To change its wording**, change it in the CLI (its
  `internal/cmd/guide.go`, with the version and checksum its tests
  ask for), then run `aveline skill install` here again and commit what
  it wrote. To update it after a CLI release, run that command again:
  an older version this tool wrote is replaced, the same one is left
  alone.
- This file (`VENDOR.md`) is this repository's own and is not the
  tool's: the installer writes `SKILL.md` and nothing else.

## Where it differs from the rules of this folder, and why

`.claude/skills/README.md` asks more of a skill written here than this
file meets, in one place, which is the CLI's to change and not ours:

- **Frontmatter.** It has `metadata:` (a `version` and a `checksum` of
  the rest of the file) after `name:` and `description:`. The page's
  reader takes the two keys and lets nested keys by
  (`lib/aveline/skills/frontmatter.ex`;
  `test/aveline/skills_frontmatter_test.exs` reads this very file).

It does meet the rest: it is 210 lines, the name is the folder's, the description is one
line of at most 400 characters that starts "Use when" and has no colon
followed by a space, it is plain ASCII with LF line ends, it holds no
address, no script and no symlink, and every command it names is the
CLI's (the CLI's own tests hold it to that).

## Checked against this repository

- `aveline skill status` at this root: `repo.state` is `current`
  (version 3), for the command's name `aveline` (the file states no
  other). Installed over version 2, which the tool read as `older`
  and replaced (`upgraded`, no `--force`); version 2 had replaced
  version 1 the same way.
- `Aveline.Skills.Frontmatter.parse/1` on the file: name
  `using-aveline`, the description whole, 7 lines of frontmatter, so
  the page renders from `# Using Aveline`.
- The Skills page, with this file synced to a local instance, at 1280
  and 390 wide (done for version 2; version 3 adds one paragraph in
  the same plain Markdown): it uses only what the page's renderer knows
  (fenced code, inline code, bold, lists of one level), so no command
  joins its neighbour and every list is whole.
- What it says of a search's fields and of `hint` is what
  `docs/agents.md`, "Search first", and `docs/api.md`, "A search's
  hint", say of this instance; what it says of `aveline skills --q`
  and `aveline skills get` is "The skills, a fourth place" there.
- This repository has no `.aveline` file, and the install added none.
