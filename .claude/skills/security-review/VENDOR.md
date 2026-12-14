# Vendor notes: security-review

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/security-review/`
(`SKILL.md` and `elixir-phoenix.md`), MIT, Copyright (c) 2026 Arie
Milner (`LICENSE-workshop.txt` in the folder above). `SKILL.md` was
rewritten around this repository's doors and rules; `elixir-phoenix.md`
is the Workshop's reference file with three passages changed (below).

## Through the Workshop: third-party sources

- getsentry/skills, commit a582c51ee29d0f35e6ac321340796f77d43da733,
  Apache License 2.0, Copyright 2025 Functional Software, Inc. dba
  Sentry (`skills/find-bugs/SKILL.md` and `skills/security-review/`).
  The Workshop says **nothing was taken verbatim**: no sentence, table,
  code sample or grep pattern; ideas were restated with its own
  examples (report on the diff but research the codebase; three
  confidence levels; server-controlled values are not attacker input;
  say plainly when nothing is found).
- That upstream's `skills/security-review/` folder declares its
  reference material derived from the OWASP Cheat Sheet Series under
  CC BY-SA 4.0. The Workshop kept nothing OWASP-derived and copied
  nothing from that folder, precisely so that no share-alike condition
  attaches. This port added no upstream wording either: it was written
  from the Workshop's text and this repository's docs, without reading
  the upstream.
- The stack reference was written by the Workshop from primary docs
  (Phoenix, Plug, Plug.Crypto, Ecto, Req, Jason, the EEF Security WG's
  guide, elm/virtual-dom's source), fetched 2026-12-02; its `VENDOR.md`
  lists each page and the corrections made.

`LICENSE-upstream.txt` is the Workshop's file, byte for byte: the
Apache-2.0 text of getsentry/skills, kept by the Workshop as a
precaution in case a later edit imports wording. Apache-2.0 attribution
is not required for ideas; it is carried as a courtesy.

## What changed in this port

`SKILL.md`:

- Section 1 names what this repository promises (`AGENTS.md`,
  `docs/identity.md`, `docs/agents.md`, `docs/api.md`,
  `docs/queries.md`) as the standard a finding is measured against.
- Section 2 lists this product's callers (a member, an owner, the
  deployer's key, a builder's key) and its own nets (the door matrix,
  the SQL lint, the unknown answer).
- Added "Laundering" (words acted on as an owner's, text read as a
  command or an approval), the saved queries' connection as the SSRF
  case, agent keys, the Content-Security-Policy.
- SQL examples are raw SQL with numbered parameters, as the stores
  write it; the Ecto query-syntax notes stay in the reference file.
- Dropped: `Phoenix.Token` in the body (the reference file keeps it),
  the channel `join/3` code example (kept as a sentence).

`elixir-phoenix.md` (otherwise the Workshop's text):

- The opening says it is general stack knowledge and which docs win.
- elm/virtual-dom: the version here is 1.0.5 (`assets/elm.json`), so
  the 1.0.6 additions are not there.
- Dependencies: the audits are the ones `bin/check --all` runs.

## Checked against this repository (v2 at a20d4a3)

- The docs and sections named exist: `docs/api.md`, "What a member can
  infer" and "The shell's Content-Security-Policy"; `docs/identity.md`,
  "Rate limits"; `docs/agents.md`, "The door, and its budgets" and "All
  text is data".
- `lib/aveline/queries/address_rules.ex` and
  `lib/aveline/queries/dial.ex`: the dial resolves the host once,
  checks the resolved address and connects to that address.
- `Aveline.Chat.Image` decides a file's type by its bytes and refuses
  SVG and HTML (`lib/aveline/chat/image.ex`).
- `assets/elm.json`: elm/virtual-dom 1.0.5, indirect.
- `bin/check --all` runs `mix hex.audit` and `npm audit`
  (`docs/testing.md`).

## Not verified

- The reference file's statements about Phoenix, Plug, Ecto, Req and
  the BEAM are the Workshop's, checked by it against the docs of
  2026-12-02; the versions this repository pins in `mix.lock` were not
  compared against those pages for this port.
- The per-area lists in section 4 say what to check for. They are not
  an audit: this port did not verify that every existing door satisfies
  each line.
- The name collides with Claude Code's built-in `/security-review`
  command. Which one a session loads when both exist was not tested;
  if the built-in wins, rename this folder.
