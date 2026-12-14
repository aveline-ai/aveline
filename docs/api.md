# The API

Every `/papi` answer is one envelope (`AvelineWeb.Envelope`):

    {"ok": true, ...payload}
    {"ok": false, "error": {"code": "...", "message": "..."}}

Writes are POSTs carrying the page's CSRF token in `x-csrf-token`; a stale
token is `403 {"code":"csrf"}`, which the client answers by asking
`/papi/me` for a fresh one and sending once more (`Api.send`).

## Pages (the Elm shell)

| path | what |
|---|---|
| `/` | home: your workspaces, or signing in; for a signed-in reader with a default workspace they still hold a role in, a `302` to `/w/<slug>` ("The default workspace", below) |
| `/new` | a new workspace |
| `/w/<slug>`, `/w/<slug>/...` | a workspace, behind the door |
| `/login/<token>` | the page a mailed link opens (reads, never spends) |
| `/invite/<token>` | a valid invite link's page (`<meta name="invite">`: the workspace's name and the reader's role); anything else the unknown page |
| `/invite/continue` | the join page of the invite this browser's session carries from a sign-in started on an invite's page (no token); none or one no longer valid: the unknown page |
| anything else | the unknown page: the shell, 404, `noindex`, no CSRF token |

## People's API (`/papi`, pipeline `:papi`)

| door | body | answer |
|---|---|---|
| `POST /papi/auth/start` | `{email, next?}` | `{}` always (docs/identity.md) |
| `POST /papi/auth/link` | `{token}` | `{next, new, csrf, user}` |
| `POST /papi/auth/code` | `{email, code}` | `{next, new, csrf, user}` |
| `POST /papi/auth/logout` | | `{csrf}` |
| `POST /papi/auth/logout-everywhere` | | `{csrf}`; every session of the account ends (`401 signed_out` for a stranger) |
| `GET /papi/me` | | `{csrf, user: null | {email, username, workspaces}}` (`no-store`) |
| `POST /papi/me/username` | `{username}` | `{user}` |
| `POST /papi/workspaces` | `{name, slug?}` | `{workspace: {id, slug, name, role: "owner", logo: null, default: false}}` |
| `POST /papi/me/default-workspace` | `{slug}` (`null`: none) | `{workspaces}` |

`workspaces` are `[{id, slug, name, role, logo, default}]`, role `owner`
or `member`, by name; `logo` is the workspace's logo's version or null
("A workspace's logo", below: a number, never bytes), `default` whether it
is the reader's default workspace. A workspace's slug is v1's rule (`[a-z0-9][a-z0-9-]*`, 1 to 60),
derived from the name when none is given, and never changes (a database
trigger refuses). A taken slug is `409 slug_taken`. An account makes at
most 20 workspaces (`422 workspace_cap`) and 5 an hour (`429
rate_limited`). A signed-out caller of
a door that needs an account is `401 signed_out`.

### The default workspace

A person may name one workspace as their default: the one a fresh load of
`/` opens (`users.default_workspace_id`; theirs alone, set on home's
list). `POST /papi/me/default-workspace {slug}` sets it, `{slug: null}`
clears it; the answer is their workspaces as they hold them now. The
door is `Aveline.Workspaces.set_default/3` (parse and decide in
`Aveline.Workspaces.Rules`): forgery-protected like every `/papi` write,
30 changes a minute an account (`429 rate_limited`), `401 signed_out`
for nobody. It names only a workspace the reader holds a role in right
now: any other slug (someone else's workspace, none, a body with no
slug) is the unknown answer, byte for byte, so the door says nothing
about which workspaces exist.

Arrival is the server's: `GET /` by a signed-in reader whose default is
among the workspaces they hold a role in answers `302` to `/w/<slug>`
(`Aveline.Workspaces.Rules.arrival/1`), so no list is painted first. The
default is read only beside the membership, so one that went stale (the
person was removed or left, the workspace was deleted) simply stops
applying: `/` is the list again, with no error and no word of the
workspace. Only a page load of `/` moves: going home inside the app (the
switcher's All workspaces) is no page load, so the list and New workspace
are always one tap away; a sign-in's Continue goes to its `next`, and to
the default only when that `next` is `/`. Signed out, `/` is as it was.

## A workspace's chat (`/papi/workspaces/<slug>/...`, pipeline `:papi_workspace`)

The chat is the Workshop's (lifted at 0.15.0): its people's JSON exactly,
with the prefix `/papi/workspaces/<slug>` where the Workshop had
`/papi/workshop`. The doors are `Aveline.Chat.People`'s (and
`Aveline.Releases`', `Aveline.Agents.Doors`'), their pure steps
`Aveline.Chat.Commands`'; the card's are `Aveline.Cards.Rules`'.

| door | body | answer |
|---|---|---|
| `GET /` (`?archived=1\|all&before=`) | | the overview: `{role, me, shortcuts, threads, more, people, skills, workspace}` |
| `POST /threads` | `{text, title?, client_ref?}` or multipart with `images[]` (4) | `{message, thread}` |
| `GET /threads/:id?before=` | | `{role, me, thread, shortcuts, messages, doc_events, more, people, reactions, pinned}` |
| `POST /threads/:id/messages` | as a new thread | `{message, thread}` |
| `POST /threads/:id/title` | `{title}` | `{thread}` (the thread's maker or an owner) |
| `POST /threads/:id/archive`, `/unarchive` | | `{}`, `{thread}` (the maker or an owner) |
| `POST /threads/:id/read` | `{message_id}` | `{}` |
| `POST /threads/:id/pin`, `/unpin` | | `{thread_id, pinned}` |
| `POST /threads/:id/forms/:form_id/answer` | `{answers: [{choices, other?} \| {skipped: true}]}` | `{message, answer}`: the form's message, now answered, and the answering one |
| `POST /messages/:id/answer` | `{answer: approve\|decline}` | `{card}`: **an owner only** (a member: the unknown answer) |
| `POST /messages/:id/react` | `{reaction}` | `{message_id, reactions}` |
| `GET /files/:id` | | the image (`private, immutable`, `nosniff`, sandboxed) |
| `GET /releases?before=` | | `{live, releases, more}` |
| `GET /bell?before=` | | `{unread, items, more}`; an item's `path` is `/w/<slug>/t/<id>` |
| `POST /bell/read` | `{items: [{subject, at_ms}]}` | `{unread}` |
| `GET /members` | | `{members: [{id, name, role, joined_at_ms, invited_by: {id, name} \| null}]}` by name |
| `GET /members/events` | | **owners**: `{events: [{kind: joined\|left\|removed\|promoted\|demoted, user: {id, name}, by: {id, name}, from_role, to_role, at_ms}]}`, newest first, 200 at most |
| `POST /members/:user_id/role` | `{role: owner\|member}` | **owners**: `{member, changed}`; `409 last_owner` if it would leave no owner |
| `DELETE /members/:user_id` | | **owners**: `{removed: user_id}`; `409 last_owner` |
| `POST /leave` | | anyone: `{left: true}`; the last owner `409 last_owner` |
| `GET /invites` | | **owners**: `{invite: {id, created_by: {id, name}, created_at_ms, expires_at_ms} \| null}` (never the token) |
| `POST /invites` | | **owners**: `{invite, link, token}`: a new link, shown once; the old one stops |
| `DELETE /invites` | | **owners**: `{invite: null, revoked}` |
| `POST /agents/deployer` | | **an owner only**: `{agent: {id, kind, suffix, minted_by, minted_at_ms}, key, revoked}`; the key is in this answer once, the old key revoked |

`GET /papi/workspaces/<slug>` is the chat's list (the Workshop's base
path), with the workspace itself as `workspace: {id, slug, name, role}`
in the same envelope: what the page's shell reads for the name and the
reader's role. (PR 1's `{workspace}`-only answer at this address is gone.)

**The door.** `AvelineWeb.Plugs.WorkspaceDoor` runs before `accepts`,
forgery protection and the body: a signed-out reader, a non-member and a
slug that names nothing all get **the unknown answer**, `404
{"error":{"code":"not_found","message":"Nothing is here."},"ok":false}`,
byte for byte the answer of any `/papi` address that names nothing.
Inside, every id a request names is looked up in this workspace alone:
another workspace's thread, message, card, file or form is "not there",
and "not there" is the unknown answer too (`AvelineWeb.Chat.Reply`).
Bodies are read only past the door (`AvelineWeb.Plugs.Parsers` leaves
them unread; `AvelineWeb.Plugs.ChatBody` reads them: multipart up to 25
MB on the doors that take images, JSON alone elsewhere, `415` for a form
body sent to a JSON door). Pages under `/w/<slug>` do the same with the
unknown page.

Refusals keep the Workshop's codes and sentences: `422
validation_failed`, `409 answered | withdrawn | closed | named |
ref_taken | not_pending | not_approved | forms_open`, `429 rate_limited
| workshop_budget | upload_busy | forms_limited | images_unavailable`
(the last: an instance keeping files in a bucket could not store the
images just now, docs/deploy.md "File storage"; with `retry_after_s`
and `retry-after`), `403 deployer_only | builder_only |
not_your_thread` (an agent, never a stranger), `400 bad_request`. Each
is a reason in the code, said once by `Aveline.Chat.Refusal`
(`test/aveline/chat_refusal_test.exs` pins every one, byte for byte).

### Docs (`/papi/workspaces/<slug>/...` and `/api/workspaces/<slug>/agent/...`)

The Workshop's docs (lifted at 0.15.0), the same doors for people (any
member) and agents (both kinds), with the prefixes above. Every slug is
looked up in this workspace alone; another workspace's doc, tag or view
is the unknown answer, as one that names nothing.

| door | body | answer |
|---|---|---|
| `GET docs?q=&tag=&before=&prefix=` | | `{docs, more, answers}`; with `q` a search: each doc with `matched_in`, `matched_questions`, `snippets: [{heading, text, parts}]`, and `matched: all\|any` |
| `GET docs?view=&column=&offset=&q=&tag=` | | a view's docs: `{docs, more, count}` |
| `GET docs/:doc?v=&section=` | | `{doc}` (people: with `mentions` and `links`), or `{section}` |
| `GET docs/:doc/history?before=` | | `{doc: {slug, title, latest, orientation, deleted}, versions, more}` |
| `POST docs` | `{title, body, summary?, tags?, questions?, why, thread?}` | `{doc}` (`thread`: an agent's quiet line) |
| `POST docs/:doc` | `{base, why, title?, summary?, body?, tags?, questions?, thread?}` | `{doc}`; 409 `changed` with `current` |
| `POST docs/:doc/edit` | `{base, why, edits: [{replace, with}], thread?}` | `{doc}` |
| `POST docs/:doc/restore` | `{version, why}` | `{doc}` |
| `POST docs/:doc/questions` | `{add \| remove, why, base?, thread?}` | `{doc}` |
| `POST docs/:doc/delete`, `/undelete` | `{why}` | `{doc}` (never the orientation: 409) |
| `GET doc-questions?q=&offset=` | | `{questions, matched}`, or every question by doc `{docs, more}` |
| `GET doc-links` | | `{docs, views, queries}` for the composer's picker (`queries` is `[]` until PR 6) |
| `GET doc-tags`, `POST doc-tags`, `POST doc-tags/:tag`, `POST doc-tags/:tag/delete` | `{slug, description, color?, position?}` | `{tags}`, `{tag}`, `{tag}`, `{}` |
| `GET docs-board?view=&q=&tag=` | | `{view, columns: [{tag, description, color, count, docs, more}], tags_in_scope}` |
| `GET doc-views`, `POST doc-views`, `POST doc-views/:view`, `POST doc-views/:view/delete` | `{name, tags?, edited_days?, group_by?, sort?, layout?}` | `{views}`, `{view}`, `{view}`, `{}` |
| `GET orientation` (agents) | | `{note, doc}` |

Agents' answers carrying a doc's words have `note`. Every version
returns `by: {kind, id, name, role_at_write, agent_key_id, for}` (a
person and their role then; or an agent, its key and the person behind
it; or `library`, the starter orientation), `why` and `at_ms`; a tag and
a view return who changed them last (`by`, and a view's `who`). The
orientation is seeded per workspace on its first read. Search runs with
the Workshop's limits: 60 a minute a caller, two at a time a node
(`search_busy`), a 2 s statement timeout (`search_slow`), 200 characters.

**Docs in the chat.** A message's and a release's `#doc:<slug>` and
`#view:<slug>` resolve to `links: [{kind, key, title}]` against this
workspace's docs and views only (another workspace's slug stays words);
`#doc:` mentions are recorded for the doc's `mentions` (threads titled as
they are now, releases by version, both of this workspace). A doc written
by an agent with `thread` adds a quiet line, `doc_events` on
`GET threads/:id` and `doc_event` pushed on the thread's topic:
`{id, thread_id, after_id, doc: {slug, title}, change, why, by: {kind,
name, agent_key_id, for}, changes, at_ms, updated_ms}`.

### Connections and saved queries (docs/queries.md)

People under `/papi/workspaces/<slug>`, agents (both kinds) under
`/api/workspaces/<slug>/agent` for every door but the connections'
writes, which are an owner's in a browser (a member is told the address
is not there; agents have no such doors).

| door | body | answer |
|---|---|---|
| `GET connections` | | `{connections: [{name, description, host, port, database, queries, version, by, at_ms}]}`; owners also `url` (the template, with `<password>`), `why`, `has_password` |
| `POST connections` (owner) | `{name, description, url, password, why?}` | `{connection}`; 409 `taken`, `connections_key` |
| `POST connections/:name` (owner) | `{description?, url?, password?, why?}` | `{connection}`. A `url` that changes where or as whom it dials (host, port, database, user) or weakens `sslmode` needs `password` in the same request, else 422 ("give the password again") and nothing changes; any other edit keeps the saved password (or sets the one given). 409 `connections_key` for a password with no usable CLOAK_KEY |
| `POST connections/:name/password` (owner) | `{password, why?}` | `{connection}`; 409 `connections_key` |
| `POST connections/:name/delete` (owner) | `{why?}` | `{}`; 409 `in_use` while a query names it |
| `POST connections/:name/test` (owner) | | `{test: {reachable, tls, off, warnings, server, error}}` (`error`: a fixed sentence for each kind of failure, docs/queries.md, "What a failed dial says"); 409 `connections_key` |
| `GET queries` | | `{queries: [{name, description, connection, version, deleted, docs, by, at_ms}], off: null, warnings: []}` |
| `GET queries/:name?v=` | | `{query: {name, description, sql, connection, connection_gone, version, latest, deleted, why, by, at_ms}}` |
| `GET queries/:name/history?before=` | | `{query: {name, latest, deleted}, versions, more}` |
| `GET queries/:name/docs` | | `{docs: [{slug, title}]}` whose chart blocks name it |
| `POST queries` | `{name, description, connection, sql, why}` | `{query}`; 409 `taken` |
| `POST queries/:name` | `{base, why, description?, sql?, connection?}` | `{query}`; 409 `changed` |
| `POST queries/:name/restore` | `{version, why}` | `{query}` |
| `POST queries/:name/delete`, `/undelete` | `{why}` | `{query}` |
| `POST queries/:name/run` | `{fresh?}` | `{run: {name, version, connection, columns, rows, truncated, ms, at_ms}}` or `{run: {..., error, at_ms}}`; 409 `deleted`, `connection_gone`, `queries_off`, `connections_key` (no usable CLOAK_KEY, or a password it cannot read: docs/queries.md); 429 `queries_busy` (the node's two runs, or this workspace's one), `queries_limited` |

A password is never returned by any door. Agents' answers carrying a
query's SQL or rows have `note`. Every query version returns `by` as a
doc's does (who, role at write, the agent's key and for whom) and `why`;
a connection returns who changed it last (an owner) and why. A
`#query:<name>` reference resolves (as a link) to a current query of the
same workspace, and `doc-links` lists the workspace's queries.

### Who wrote it (traceability)

Every line says who wrote it, human or agent, in what role, and when:

* a person's message: `author: {kind: "user", id, name, role}`, `role`
  their role in the workspace **at the moment they wrote** (stored),
  `at_ms`;
* an agent's: `author: {kind: "agent", id: null, name, role: null,
  agent_id}` as the Workshop's, plus v2's `agent_key_id` (the agent's row:
  the deployer has one too), `agent_kind` and `minted_by: {id, name} |
  null` (who minted its key; null for an operator's);
* a card: `card.answered_by`, v2's `answered_by_id` and `answered_role`
  (the role at the tap: an answer stands only on `owner`),
  `answered_at_ms`; its facts (`GET agent/approvals/:id`) also carry
  `posted_by` and `posted_at_ms`;
* a release: `recorded_by: {kind: "agent", name, agent_key_id,
  agent_kind, minted_by}` and the client's short `by: {kind, name}`
  (`kind` the agent's: `deployer` or `builder`).

### My agent (builders)

Under `/papi/workspaces/<slug>`, behind the workspace door (docs/agents.md,
"Builder agents"):

| door | body | answer |
|---|---|---|
| `GET /agents` | | `{me: {id, role, agent: {id, name, online, last_seen_ms, threads} \| null, route, request \| null}, deployer: {name, online, last_seen_ms}, requests, agents}`; `requests` (open: `{id, state, user, at_ms, decided_by}`) and `agents` (`{id, name, person, active, online, last_seen_ms, threads}`) are an owner's, empty for a member |
| `POST /agents/mine` | | an owner: `{agent: {id, name, suffix}, key}` (the key once); a member `409 ask_instead`; `409 has_agent`; `429 agent_budget` |
| `POST /agents/requests` | | a member: `{request}`; an owner `409 owner_adds`; `409 request_open`, `409 has_agent` |
| `POST /agents/requests/:id/approve`, `/decline` | | owners: `{request}`; `409 answered` |
| `POST /agents/reveal` | | `{agent, key}` (the key once); `409 not_approved`, `409 approver_gone` |
| `POST /agents/mine/revoke` | | `{revoked: agent_id}`; `409 no_agent` |
| `POST /agents/:id/revoke` | | its person or an owner: `{revoked: agent_id}` |
| `POST /agents/route` | `{route: auto\|mine\|main}` | `{route}` |
| `POST /threads/:id/agent` | `{to: mine\|main}` | its starter or an owner: `{message, thread}`; `409 already`; `422` no builder |

And for the account: `POST /papi/me/agents/revoke` ("Revoke my agent
keys", every workspace): `{revoked: n}`. The bell (`GET /bell`) carries
agent events as items of `kind: "agent"`, `subject: "agent:<id>"`, `path:
/w/<slug>/agent`; marking them read is `POST /bell/read` with those
subjects. An agent's line names its writer: `author.agent_id`,
`agent_kind`, `minted_by` and `for` (a builder's person).

### A workspace's logo

A workspace has at most one logo: the small square a page shows beside
its name (docs/client.md, "A workspace's tile"). People's doors only
(`Aveline.Workspaces.LogoDoors`; pure rules `Aveline.Workspaces.LogoRules`,
refusals `Aveline.Workspaces.LogoRefusal`): **no agent door reads or
writes it**, and the chat's `GET /files/:id` never serves it.

| door | who | body | answer |
|---|---|---|---|
| `GET /logo` | any member | | `{logo: version \| null, change: null \| {kind: "set"\|"removed", by: {id, name} \| null, role: "owner", at_ms}}` |
| `POST /logo` | an owner | multipart, one file `logo` | as `GET /logo` |
| `DELETE /logo` | an owner | | `{logo: null, change, removed}` (`removed` false: there was none) |
| `GET /logo/<version>` | any member | | the image |

A member at an owner's door gets the unknown answer; so does everyone
who may not see the workspace, at every one of them (the workspace door).
A member is turned away from the two owners' doors before anything is
spent on them (`AvelineWeb.Plugs.OwnersOnly`, after forgery protection):
no upload counted against their minute, no upload slot, no byte of the
body read, the same answer however often and whatever the body's type.
**The role is read again at the write**, in the change's transaction
under the workspace row's lock (`Aveline.Workspaces.Logos`; membership
changes take the same row): whoever was removed or demoted while their
upload arrived sets and removes nothing, gets the unknown answer, and
the object put for them is deleted. The record's `role` is the one read
there.

**What is accepted.** One file, 6 MB at most (a chat image's cap, judged
on disk before a byte is read into memory), and a PNG, JPEG or WebP **by
its bytes** (`Aveline.Chat.Image.sniff/1`, the chat's sniffer, with its
limits: no side past 12,000 px, 40 megapixels at most): never the file's
name or the type the browser declared. SVG, GIF, HTML and everything else
are `422` "A logo is a PNG, JPEG or WebP image."; too big is `422` "A logo
is 6 MB at most."; no file "Choose an image to upload."; more than one "A
workspace has one logo: send one image.". The image is stored as sent
(nothing is resized or re-encoded). The whole body is read no further
than 6.5 MB (the image and its multipart wrapping; the chat's doors read
25 MB): a longer one is the same "A logo is 6 MB at most." and nothing
of it is kept. A set is an upload as a chat image
is: it spends the account's minute of uploads (20) and an upload slot
before its body is read (`429`); the image door has its own minute (120 a
minute an account), as has remove (30).

**Where it lives.** The bytes are a `files` row no message holds
(`message_id` null), so they live where FILE_STORE says and the mover,
the sweep and the doctor see them as any file; `workspace_logos` is the
log of every change (who, their role at that moment, when), and its newest
row says what the logo is. A replaced or removed logo's file is deleted
(its object too); the row stays as the record.

**How it is served.** `GET /logo/<version>` answers only for the version
that is the logo now (the file's id; another workspace's, a replaced or
removed one, or anything that is no number is the unknown answer), with
the stored, sniffed type, `X-Content-Type-Options: nosniff`,
`Content-Security-Policy: default-src 'none'; sandbox`, and
`Cache-Control: private, max-age=31536000, immutable`: a version's bytes
never change, a new logo is a new address, and no shared cache keeps one.
A read that loses a race with a replace or a remove (the row read, the
object already deleted from the bucket) is the unknown answer too.
There is no public address: every fetch passes the session and the
membership. A page learns a workspace's version from its place (`logo`
in the shell's `me`, `/papi/me` and the overview's `workspace`), never by
asking per workspace; a change is told to the workspace's open pages as
the lobby's `activity` `{kind: "logo", logo: version | null}`.

### Members

A member at an owners' door, and a `:user_id` that names nobody in this
workspace, get the unknown answer (the door matrix's convention). Every
change is decided by `Aveline.Workspaces.MemberRules` inside one
transaction holding the workspace's row lock (the actor's role read
again there, the owners counted there), so two owners demoting each other
at once leave one owner. A removed (or departed) person meets the unknown
answer at their next request, their channels in the workspace leave at
once, and their builder keys there are revoked. A role change reaches the
person's open channels at once (`role`, below). Every change is a
`membership_events` row: who, by whom, from what to what, when.

### Invites (`/papi/invites/<token>`, pipeline `:papi_invite`)

| door | body | answer |
|---|---|---|
| `GET /papi/invites/<token>` | | `{invite: {workspace: {name}, role: null\|owner\|member}}` |
| `POST /papi/invites/<token>/accept` | | signed in: `{workspace: {id, slug, name, role}}`; signed out: `401 signed_out` |

`continue` in place of `<token>` (`GET /papi/invites/continue`, `POST
/papi/invites/continue/accept`) names the invite the session carries
after a sign-in from an invite's page (docs/identity.md, "Invites").

The invite door runs before forgery protection: a wrong, revoked or
expired token is the unknown answer, byte for byte.

### Live (`/socket`)

One socket, named by the session cookie (`AvelineWeb.UserSocket`), topics
`w:<workspace uuid>:lobby` and `w:<workspace uuid>:t:<thread id>`
(`AvelineWeb.WorkspaceChannel`), the Workshop's events: a thread pushes
`message`, `card`, `status`, `thread`, `reactions`, `typing`; the lobby
`activity`, and to the reader's own lobby `read`, `pinned`, `note`; every
channel of a person whose role here changed hears `role` `{role}` (or,
removed, leaves at once: `Aveline.Workspaces.Live`). The
only event sent up is `typing`. Joining asks a live session, a membership
in that workspace and (a thread) a thread of it; anyone else is told
`unmatched topic`. The same is asked every minute and before every push;
a sign-out drops the account's sockets at once. PubSub topics are per
workspace (`inbox:<id>`, `reader:<id>:<user>`): one workspace never
wakes another's agent or rings another's bell.

## Agents' API (`/api/workspaces/<slug>/agent/...`, pipeline `:agent`)

The Workshop's agent API, prefix `/api/workspaces/<slug>/agent` where the
Workshop had `/papi/workshop/agent`; the `aveline` CLI drives it
(`aveline login --api-url <origin> --workspace <slug>`; docs/agents.md).
A bearer key in `Authorization`, no session (docs/agents.md).

| door | kinds | answer |
|---|---|---|
| `GET whoami` | both | `{agent: {id, name, kind}, works_for, workspace: {id, slug}, key: {id, kind, minted_by}}` |
| `GET inbox?after=&wait=` | both | `{messages, cursor, latest_id}` (long poll up to 25 s) |
| `POST messages` | both | `{message, thread}` (JSON, or multipart with `images[]`: 10, 24 in a `grid`) |
| `PUT status` | both | `{status}` |
| `GET threads?before=`, `GET threads/:id?before=` | both | `{threads, more}`, `{thread, messages, more}` |
| `POST threads/:id/title` | both | `{thread}` (409 `named` once a person named it) |
| `GET files/:id` | both | the image (never an aside's) |
| `POST forms`, `POST forms/:id/withdraw` | both | `{form_id, message}`, `{form_id, state}` |
| `GET releases` | both | `{live, releases, more}` |
| `POST approvals` | deployer | `{message}`: a card (`thread_id, title, body, ref`, images) |
| `GET approvals/:id` | deployer | `{approval}`: the card's facts, the only approval check |
| `POST approvals/:id/spend` | deployer | `{approval}` |
| `POST approvals/:id/withdraw` | deployer | `{approval}` |
| `POST releases` | deployer | `{release, live}`: an upsert by version |
| `POST handover` | builder | `{message}`: the deployer is refused, 403 `builder_only` |

No key, a key of another shape, a wrong, revoked or rotated key, and
another workspace's key all get the unknown answer, byte for byte. A
builder at a deployer's door is `403 deployer_only`. **No agent door
answers a card.**

**Live.** A workspace has no running build the instance can see (it
never deploys), so a release page's `live` is the newest entry: its
`build_sha` is the newest entry's sha.

## What a member can infer

Message, thread, file (a logo's version is its file's id), card and release ids are **instance-wide
sequences** (bigserial), not per-workspace counters, and they are not
changed. A member who sees ids 41 and 57 in their workspace learns that
other rows were written in between, so that other workspaces exist and are
active on this instance; nothing more: not how many workspaces, which, who
is in them, or what they hold. Every id is checked against the caller's
workspace (another workspace's id is the unknown answer).

## The CLI handshake (`GET /api/heartbeat`)

No key, no session: `{ok, service: "aveline", version, min_cli}`. Every
agent's `whoami` carries the same as `server: {version, min_cli}`. The
`aveline` CLI refuses to run when it is older than `min_cli` (semver; a
pre-release such as `1.0.0-dev` is older than `1.0.0`), and warns once when
the server is older than it expects. `Aveline.ServerVersion` holds both.

## The shell's Content-Security-Policy

Every page (`AvelineWeb.Plugs.ContentSecurity`): `default-src 'self'`,
`script-src 'self'`, `style-src 'self'`, `img-src 'self' data: blob:`,
`font-src 'self'`, `connect-src 'self'` and this host's `ws:`/`wss:`,
`manifest-src 'self'`, `object-src 'none'`, `base-uri 'self'`,
`form-action 'self'`, `frame-ancestors 'none'`. The smokes fail on any
violation (playwright/lib/browser.js).
