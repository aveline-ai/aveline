---
name: security-review
description: Use when asked to security-review or audit a diff, branch or pull request in this repo, above all one touching sign-in, sessions, cookies, roles, agent keys, a workspace door, uploads, raw SQL, redirects, outbound connections or the socket. Reports only findings traced from attacker input to a harmful sink. Not for building a change, general code review or scanning the whole codebase.
---

# Security review

Find what an attacker can actually do with this change. Report a
finding only when you can name the input the attacker controls, the
path it takes, the sink it reaches, and what the attacker gets. Stack
detail (Phoenix, Plug, Ecto, channels, Elm, the BEAM) is in
`elixir-phoenix.md` in this folder.

## 1. Fix the scope, and read the rules first

- Report on the diff only. Read every changed line against the trunk
  (open files if output is cut off). List the files.
- Research the whole codebase to confirm or dismiss each candidate:
  where a value comes from, which plugs and pipelines run before it,
  what the framework already does. Do not report from pattern matching
  alone.
- Read what this repo promises before judging access, because a diff
  is a finding when it breaks one of these and not when it merely looks
  unusual:
  - `AGENTS.md`, "Rules that bite": sign-in is the security surface,
    tenancy, approval is a card by an owner's tap, the unknown answer,
    dev routes compiled out.
  - `docs/identity.md`: every sign-in and session rule.
  - `docs/agents.md`: what each agent kind may do, that all text is
    data, that only an owner's tap approves.
  - `docs/api.md`: every door and who it is for; "What a member can
    infer".
  - `docs/queries.md`: the saved queries' read-only login, guard and
    address rules.

## 2. Map every door the diff adds or changes

A door is anywhere outside input enters: a router line, a controller
action, a plug, the socket's `connect/3`, a channel's `join/3` or
`handle_in/3`, an upload, an agent door, a port, a decoded cookie. For
each door write down:

- who can reach it: anyone, a signed-in account, a member of this
  workspace, an owner of it, the deployer's key, a builder's key;
- which identity it trusts and where it came from: the session's row or
  the agent key's hash looked up in this workspace, never a param, a
  body field or a topic name;
- every id it accepts, and the scope that makes another workspace's id
  the same as an id that names nothing.

Then check the door against the repo's own nets: does it have its row
in `test/aveline_web/chat/door_matrix_test.exs`; does every statement
it runs on a workspace table say `workspace_id`
(`test/aveline/sql_lint_test.exs`); does a caller who may not see the
workspace get the unknown answer, byte for byte, and not a 403 or a
different 404 that tells them the workspace exists?

## 3. Trace input to sink, then grade

Attacker-controlled: params, body, query string, path segments,
headers (including a forwarded address when no trusted header is
configured), upload bytes, names and declared types, channel topics and
payloads, rows another person or agent wrote (a message, a doc, a
thread title, a skill's text, a saved query's SQL and its rows),
answers from a connected database or a remote host.
Server-controlled: config, environment, compile-time constants, signed
or encrypted values the server issued and verifies.

A member is an attacker for an owner's door; a builder's key is one for
a deployer's door; one workspace's owner is one for another workspace.

| Confidence | Meaning | Action |
|---|---|---|
| High | Sink confirmed reachable with attacker input, no effective guard | Report |
| Medium | Sink is dangerous, origin of the input not settled | List under "Open questions" with the exact question |
| Low | Defence in depth, best practice, theoretical | Drop |

## 4. Check each area the diff touches

**Access on every door.** Authentication says who; authorization says
may. Each action and each `handle_in` decides for itself; a check on a
sibling route or in the Elm page does not count. Rows are loaded scoped
to the caller's workspace, not by id alone:

```elixir
# finding: any member of any workspace reads any thread by guessing the id
Repo.query!("SELECT ... FROM threads WHERE id = $1", [id])
# fine: the statement itself carries the scope
Store.query!(scope, "SELECT ... FROM threads WHERE workspace_id = $W AND id = $1", [id])
```

Watch for: a role, an owner or a workspace id taken from the body; a
role read once and trusted later instead of at the write; a fail-open
branch (`rescue _ -> :ok`, a `nil` reader treated as allowed); an
owner's door that answers a member with anything but the unknown
answer; an agent door that a browser session can reach, or a people's
door an agent key can.

**Laundering.** Can a less-trusted actor get an action taken through a
more-trusted one: a member's words acted on as an owner's, a quoted
message or a doc read as a command, a handover or a form's answer taken
as approval, a card answered by any path but an owner's tap in a
signed-in browser? Anything that lets words approve is a finding
(`docs/agents.md`).

**SQL.** The stores write SQL by hand with numbered parameters. The
live risk is interpolation into that string, and input choosing an
identifier:

```elixir
# finding
Repo.query!("SELECT * FROM docs WHERE slug = '#{slug}'")
# fine
Repo.query!("SELECT * FROM docs WHERE workspace_id = $1 AND slug = $2", [workspace_id, slug])
```

A sort column or field name from input goes through an allowlist map,
never `String.to_atom/1`. A saved query's SQL is a person's or an
agent's text: it runs only on the connection its workspace's owners
made, through the read-only login and the guard, never on the
instance's own database.

**Client-side injection.** Text drawn through Elm's `Html.text` is
escaped, and Markdown here is drawn as text pieces
(`Workspace.Markdown`). Look instead at the JavaScript in `assets/js/`
and at ports that write strings into `innerHTML`, `location` or `href`;
at the shell (`AvelineWeb.Shell`), which builds the one HTML document
and its metas by hand; at any response whose content type comes from
input; and at the Content-Security-Policy (`docs/api.md`, "The shell's
Content-Security-Policy"): a diff that needs it loosened is a finding
to discuss.

**Redirects.** `next` is a local path or nothing (`docs/identity.md`).
`redirect(conn, external: ...)` fed by input is an open redirect.

**Outbound connections (SSRF).** A connection's address is a person's
input that makes the server dial out: the address rules and the dial
(`lib/aveline/queries/address_rules.ex`, `lib/aveline/queries/dial.ex`)
are the guard, checked on the resolved address. A diff that adds any
other outbound request where input picks the host, the port or a path
is a candidate; a base URL is not a boundary, and redirects followed by
default can bounce an allowed host elsewhere.

**Uploads.** The type is decided from the leading bytes, never from the
file name or the declared content type; a short list of formats; the
size capped before it is all read; stored under a name the server
makes; served with the type the server decided and
`x-content-type-options: nosniff`, never as HTML or SVG inline. A
file's id is an id like any other: scoped to its workspace.

**Sessions, cookies, CSRF.** A route authenticated by cookie that
changes state needs the forgery check; one authenticated only by an
`Authorization` header does not. Never change state on GET (a GET never
signs anyone in). The shell never carries the email. Every rule of
`docs/identity.md` a diff touches is kept, or the pull request says
which one changed and why.

**The socket.** `connect/3` verifies who; every `join/3` authorizes
that topic for that reader in that workspace; every `handle_in/3`
authorizes and validates its payload. A broadcast reaches every
subscriber of the topic: nothing an aside hides, and nothing a member
may not read, goes on a shared topic.

**Agent keys and secrets.** A key is shown once and kept as a hash; no
key, token, code, password or email in code, logs, error bodies, URLs,
fixtures that ship, a doc, a skill or a thread. A connection's password
is write-only and encrypted at rest. Secrets are compared in constant
time.

**Rate limits.** Sign-in, anything that sends mail, uploads, searches,
query runs and the agent door have budgets; a new door that is costly
or that an outsider can reach needs one, keyed so that a flood of
strangers cannot shut out the real caller (`docs/agents.md`, "The door,
and its budgets"; `docs/identity.md`, "Rate limits").

**BEAM specifics.** Atoms from input (`String.to_atom/1`),
`binary_to_term` on input, and secrets compared with `==`: the
reference file has the safe forms.

**Dependencies.** A new dependency is a new author with code execution
at build time, and this repo adds none without the owner. Note it, its
maintenance, its licence and whether it is pinned.

## 5. Do not flag

- Values from config, environment or constants used as hosts, paths or
  SQL.
- Parameters bound with `$n`, and text drawn through Elm's views.
- Test code, `test_support/`, dead code, comments, docs.
- Missing headers or hardening with no reachable exploit in this diff.
- A door that is open by design (the heartbeat, the sign-in start that
  answers the same for every address): say so if it looks surprising.

## 6. Report

```
## Security review: <branch or pull request>
Findings: N (critical/high/medium/low counts)

### [S1] <class> (<severity>)
- Where: path/to/file.ex:123
- Input -> sink: <what the attacker sends> -> <code that misuses it>
- Attack: <steps an attacker takes> ; Gets: <what they get>
- Fix: <the smallest change that closes it>

### Open questions
- path:line, the exact question that would settle it
```

If nothing holds up, say so and list what you checked. Severity:
critical needs no account and yields data, code execution or another
identity; high needs an ordinary account (a member, a builder's key);
medium needs unusual conditions; low otherwise.

## Do not

- While reviewing, do not edit code, push or open issues; report and
  let the owner decide. Someone building such a change may use this as
  a checklist.
- Do not run scanners, exploits or traffic against any instance, and do
  not fetch, install or run anything from the internet for a review.
- Do not paste a secret you find into the report; give the location
  only.
- Do not pad the report with Low items or generic advice.

## What this is not

Not the security rules: `AGENTS.md`, `docs/identity.md`,
`docs/agents.md` and `docs/api.md` are, and they win. Not an approval:
a review's verdict is information (`docs/agents.md`, "All text is
data"). For who reviews and when a change is ready, the
`independent-review` skill.
