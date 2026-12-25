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
| `GET /papi/me` | | `{csrf, user: null | {email, id, username, photo, zone, workspaces}}` (`no-store`); `id` is the account's, `photo` its photo's version or null, `zone` its time zone's name or null |
| `POST /papi/me/username` | `{username}` | `{user}` |
| `POST /papi/me/zone` | `{zone}` | `{zone}` ("A person's time zone", below) |
| `POST /papi/me/photo` | the JPEG itself | `{photo: version}` ("A person's photo", below) |
| `DELETE /papi/me/photo` | | `{photo: null, removed}` (`removed` false: there was none) |
| `GET /papi/me/photo/<version>` | | one's own photo, the image |
| `POST /papi/workspaces` | `{name, slug?}` | `{workspace: {id, slug, name, role: "owner", logo: null, default: false}}` |
| `POST /papi/me/default-workspace` | `{slug}` (`null`: none) | `{workspaces}` |
| `GET /papi/me/news?workspace=` | | `{workspaces: [{slug, unread}]}` (`no-store`) |

`workspaces` are `[{id, slug, name, role, logo, default}]`, role `owner`
or `member`, by name; `logo` is the workspace's logo's version or null
("A workspace's logo", below: a number, never bytes), `default` whether it
is the reader's default workspace. A workspace's slug is v1's rule (`[a-z0-9][a-z0-9-]*`, 1 to 60),
derived from the name when none is given, and never changes (a database
trigger refuses). A taken slug is `409 slug_taken`. An account makes at
most 20 workspaces (`422 workspace_cap`) and 5 an hour (`429
rate_limited`). A signed-out caller of
a door that needs an account is `401 signed_out`.

### News in your workspaces

`GET /papi/me/news` (`Aveline.Chat.News`): for each workspace the reader
holds a role in as they ask, and no other, how many things its bell has
for them: the `unread` that workspace's `GET /bell` says, the agents'
part included (one definition: `Aveline.Chat.People.bell_unread/2`).
Every one of them is named: `unread` is `null` for one that could not be
counted this time (not 0: what was known of it still stands), and a
workspace not named is one the reader is not in. With
`?workspace=<slug>,<slug>` it counts those alone, of the ones they are in.
The switcher's badges are drawn from it, as the page is told where to look
("Live", the topic `me`). A person's door only: signed out,
and an agent's key, are `401 signed_out`, and `/api` has none.

It costs one workspace's count after another, on one connection: about
30 ms each at 1,000 threads and 20,000 messages (measured with 20 such
workspaces: 0.55 to 0.75 s an ask, on a laptop's Postgres). So it is
bounded: half a second a statement (a workspace's count is a few), no
workspace begun past two seconds, 20 asks a minute an account (`429
rate_limited`). A workspace not counted in that, or whose count failed, is
`null` and the others stand; who is counted first changes every minute.
And two asks count at once on a node (`Aveline.Slots`): one more waits for
nothing and is answered with `null` for all, so however many ask, the
pool's other connections are the chat's. Measured with 50 asks at once on
a pool of 10, beside small queries from 16 loops: without that limit their
p95 was 135 to 169 ms (20 workspaces at 30 ms a count) and 0.9 to 1.5 s (5
at 300 ms, up to 48 of 629 refused); with it 0.7 to 1.1 ms and none refused.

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
| `GET /` (`?archived=1\|all&before=`) | | the overview: `{role, me, shortcuts, threads, more, people, skills, workspace}` (`archived`: absent, the open threads; `1`, the archived alone; `all`, both; an archived thread's row carries its `record`, "Finding threads"; `people`: everyone here now, as `GET /members` says them; `skills`: how many skills the workspace holds, "Skills" below) |
| `GET /threads?q=&archived=&prefix=` | | a search of the threads: `{threads, matched, count, in}` ("Finding threads") |
| `POST /threads` | `{text, title?, client_ref?}` or multipart with `images[]` (4) | `{message, thread}` |
| `GET /threads/:id?before=&around=&after=` | | `{role, me, thread, shortcuts, messages, doc_events, more, newer, people, reactions, pinned, search_events, record}` (`thread.unread`: how many of it the reader has not read, as its list row counts them; reading the page reads nothing; `record`: "The archive card"; null when nothing was kept; `around`, `after`, `newer`: "Searching everything", a thread opened at a message; `search_events`: "An agent's searches in a thread") |
| `GET /agent-searches/:id` | | `{search}`: one agent's search, as its thread shows it ("An agent's searches in a thread") |
| `GET /search?q=&in=&state=&from=&tag=&prefix=&exact=&offset=` | | docs, threads, messages and skills in one search: `{results, matched, count, counts, offset, next, read}` ("Searching everything") |
| `GET /threads/:id/matches?q=&from=&prefix=` | | a thread's messages a search matches, oldest first: `{thread_id, ids, matched, words}` ("Searching everything") |
| `POST /threads/:id/messages` | as a new thread | `{message, thread}` |
| `POST /threads/:id/title` | `{title}` | `{thread}` (the thread's maker or an owner) |
| `POST /threads/:id/archive`, `/unarchive` | | `{}`, `{thread}` (the maker or an owner) |
| `POST /threads/:id/archive-card` | | `{message}`: "Archive?", the asker's message with the thread's archive card on it, checking ("The archive card"); `409 archive_open` (with `card_id`, `message_id`) when the thread has a live one |
| `POST /threads/:id/archive-cards/:card_id/answer` | `{answer: archive\|keep, at}` | `{message, answer}`: the card's message and the tap's. `archive`: the maker or an owner; `keep`: they and whoever asked; anyone else the unknown answer |
| `POST /threads/:id/record` | `{summary, questions, at}` | `{record}`: an archived thread's summary and questions rewritten (the maker or an owner); `409 not_archived` on an open thread, `409 record_changed` when it was written since `at` |
| `POST /threads/:id/read` | `{message_id}` | `{}` |
| `POST /threads/:id/pin`, `/unpin` | | `{thread_id, pinned}` |
| `POST /threads/:id/forms/:form_id/answer` | `{answers: [{choices, other?} \| {skipped: true}]}` | `{message, answer}`: the form's message, now answered, and the answering one |
| `POST /threads/:id/grids/:message_id/review` | `{items: [{image_id, picked?, note?}], comment?, draft_id?}` | `{message}`: the member's message that carries the review ("A review of a grid") |
| `POST /messages/:id/answer` | `{answer: approve\|decline}` | `{card}`: **an owner only** (a member: the unknown answer) |
| `POST /messages/:id/react` | `{reaction}` | `{message_id, reactions}` |
| `GET /files/:id` | | the image (`private, immutable`, `nosniff`, sandboxed) |
| `GET /releases?before=` | | `{live, releases, more}` |
| `GET /bell?before=` | | `{unread, items, more}`; an item's `path` is `/w/<slug>/t/<id>`; `by` `{id, name}` is whose note it is (the newest to react), null on the agent's own and for an account that is gone |
| `POST /bell/read` | `{items: [{subject, at_ms}]}` | `{unread}` |
| `GET /members` | | `{members: [{id, name, photo, zone, role, joined_at_ms, invited_by: {id, name} \| null}]}` by name |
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
them unread; `AvelineWeb.Plugs.ChatBody` reads them: multipart on the
doors that take images, JSON alone elsewhere, `415
unsupported_media_type` "Send JSON." for a form body sent to a JSON
door, and at every door, and under `/papi` outside a workspace, for a
body of a type nothing there reads: `application/octet-stream`,
`text/plain`, an image as it is; a person's photo alone is sent so,
"Photos", and the skills sync says its own). Pages under `/w/<slug>` do the same with the unknown
page. **A page's query that cannot be read** (bytes that are not UTF-8,
`?found=%00%ff`) is the page without it, not a `400`
(`AvelineWeb.Plugs.PlainQuery`: `GET` and `HEAD`, never `/papi`,
`/api` or `/socket`, however their first segment is escaped).

**How long a body may be** (`AvelineWeb.BodyLimits`; the lengths are
ours, not the web library's defaults, which change):

| body | read up to | a longer one |
|---|---|---|
| JSON at a workspace's doors and the agent's | 1,500,000 bytes | `413 too_large` "That is too much to send at once: 1.5 MB at most." |
| JSON (or urlencoded) under `/papi` outside a workspace: signing in, an account's name and zone, a new workspace, an invite. Read before anyone is known, and none is longer than a few hundred bytes | 64,000 bytes | `413 too_large` "That is too much to send at once: 64 KB at most." |
| a form's fields sent urlencoded, where a door reads them | the same | the same |
| multipart on a door that takes images: its files | 25,000,000 bytes together (24 MB of images, a message's most, and a margin: a little over 24 MB is still "The images on one message are 24 MB at most.") | `413 too_large` "That is too much to send at once: the images on one message are 24 MB at most, and the rest of it 1 MB." |
| the same: its fields (every part that is no file) | 1,000,000 bytes together, each part's headers counted in it: a little less of the fields' own words | the same |
| a logo's multipart: its file | 6,500,000 bytes | `422` "A logo is 6 MB at most." ("A workspace's logo") |
| the same: anything sent beside the file | 1,000,000 bytes, as above | `413 too_large` "That is too much to send with a logo: send the image alone." (a body that does not say its length, sent in chunks: the logo's sentence) |
| a sync of the skills | 8,000,000 bytes | `422 sync_too_big` ("Skills") |

Nothing is kept past the length, an upload's slot is given back and its
files are removed.

JSON within the length can still take more memory to decode than a
request may (millions of small values; nothing a door accepts looks like
it): it is read whole and is `400 bad_request` "That is not a request.";
a sync says its own (`sync_too_big`, "Skills").

**A refusal and the connection** (`AvelineWeb.Plugs.BodyEnd`, HTTP/1).
Any answer of 400 and over to a request whose body was not read to its
end (one of the refusals above, a door that turned the caller away, a
`415`, a `429`, a body that is not what its type says) carries
`connection: close`, and the server closes the connection after it: a
client opens another for its next request. Before answering, the server
reads the rest of the body and throws it away, up to 32 MB and 5
seconds, whichever comes first, so that a client still sending has
finished when the answer comes and reads it. A body past that is cut
there, and so is one that stops coming or comes slower than 64 KB a
second (16 KB in a quarter of a second): such a client may see the
connection fail in place of the answer. A body sent without its length
(`transfer-encoding: chunked`) is not read away at all: the answer goes
at once, and closes. A refusal of a body that was read (a `422` from a
rule) keeps the connection.

**How slowly a body may come** (`AvelineWeb.BodyLimits`,
`AvelineWeb.BodyClock`). Two things hold a body to a pace:

- **each piece**: a body is read a piece at a time, each given 15
  seconds (JSON 16 KB, a multipart body 64 KB). A sender that stops is
  given up on after those 15 seconds;
- **the whole**: a minute, and the time the body's declared length takes
  at a floor: 2 KB a second for JSON (the longest doc there can be, 1.5
  MB, saves from a line of 3 KB a second; nothing is held for more than
  13.5 minutes), 8 KB a second for a body that holds an upload slot (a
  multipart body, a sync of skills: a 657 KB picture gets 142 seconds,
  the 26 MB a message may be 55 minutes). A body with no declared
  length (`transfer-encoding: chunked`) gets the clock of the longest
  body its door reads: a sender can declare the most anyway, and an
  honest upload passed on without its length is not cut short. The
  clock is looked at before every piece, so dripping does not outwait
  it.

A body that says it is longer than its door reads (`content-length`, on
a method that carries a body) is that door's refusal at once, before any
of it is read.

Past either pace it is `408 too_slow` "That took too long to arrive. Try
again.", in the envelope, with `connection: close`, the upload slot
given back; a person's photo says its own ("The photo took too long to
arrive. Try again."). One case gets no answer: a body with no declared
length sent in chunks so small that no read of it ever ends (a byte
every few seconds) is ended from outside when its clock is gone, and on
HTTP/1 the connection closes with it, the slot given back all the same.
(A body that ends at that very moment is read and answered, and its
answer says `connection: close`.) Over HTTP/2 the same sender gets the
408. Nothing is logged as an error for any of it.

1.5 MB of JSON holds the longest doc there can be,
however a client writes it: 100,000 characters, each at most twelve bytes
when escaped (`\uXXXX\uXXXX`), is 1,200,000, with its title, summary,
why and questions about 1,245,000. (One request that replaces a whole doc
of that kind through `edit`, old words and new, is longer: save the doc
instead.)

Refusals keep the Workshop's codes and sentences: `422
validation_failed`, `409 answered | withdrawn | closed | named |
ref_taken | not_pending | not_approved | forms_open | archive_open |
changed | checking | archived | not_archived | record_changed`, `429 rate_limited
| workshop_budget | upload_busy | forms_limited | archive_limited |
images_unavailable`
(the last: an instance keeping files in a bucket could not store the
images just now, docs/deploy.md "File storage"; with `retry_after_s`
and `retry-after`), `403 deployer_only | builder_only |
not_your_thread` (an agent, never a stranger), `400 bad_request`, `413
too_large`, `408 too_slow`, `415 unsupported_media_type` (above). Each
is a reason in the code, said once by `Aveline.Chat.Refusal`
(`test/aveline/chat_refusal_test.exs` pins every one, byte for byte).

### Docs (`/papi/workspaces/<slug>/...` and `/api/workspaces/<slug>/agent/...`)

The Workshop's docs (lifted at 0.15.0), the same doors for people (any
member) and agents (both kinds), with the prefixes above. Every slug is
looked up in this workspace alone; another workspace's doc, tag or view
is the unknown answer, as one that names nothing.

| door | body | answer |
|---|---|---|
| `GET docs?q=&tag=&before=&prefix=&counts=` | | `{docs, more, answers}`, with `counts=1` also `{count, total}` ("Counts", below); `tag=`: "Filtering by tags", below; with `q` a search: each doc with `matched_in`, `matched_questions`, `snippets: [{heading, text, parts}]`, and `matched: all\|any`; an agent's search that went badly adds `hint` ("A search's hint") |
| `GET docs?view=&column=&offset=&q=&tag=&counts=` | | a view's docs: `{docs, more, view, count}` (`view` as it is now), with `counts=1` (and no `column`) also `total` |
| `GET docs/:doc?v=&section=` | | `{doc}` (people: with `mentions` and `links`), or `{section}` |
| `GET docs/:doc/history?before=` | | `{doc: {slug, title, latest, orientation, deleted}, versions, more}` |
| `POST docs` | `{title, body, summary?, tags?, questions?, why, thread?}` | `{doc}` (`thread`: an agent's quiet line) |
| `POST docs/:doc` | `{base, why, title?, summary?, body?, tags?, questions?, thread?}` | `{doc}`; 409 `changed` with `current` |
| `POST docs/:doc/edit` | `{base, why, edits: [{replace, with}], thread?}` | `{doc}` |
| `POST docs/:doc/restore` | `{version, why}` | `{doc}` |
| `POST docs/:doc/move` (people) | `{from, to}` | `{doc}` ("Moving a doc", below); 409 `moved` |
| `POST docs/:doc/questions` | `{add \| remove, why, base?, thread?}` | `{doc}` |
| `POST docs/:doc/delete`, `/undelete` | `{why}` | `{doc}` (never the orientation: 409) |
| `GET doc-questions?q=&offset=` | | `{questions, matched}`, or every question by doc `{docs, more}`; an agent's search is answered from threads' questions too ("Finding threads") and, when it went badly, adds `hint` ("A search's hint") |
| `GET doc-links` | | `{docs, views, queries}` for the composer's picker (`queries` is `[]` until PR 6) |
| `GET doc-tags`, `POST doc-tags`, `POST doc-tags/:tag`, `POST doc-tags/:tag/delete` | `{slug, description, color?, position?}` | `{tags}`, `{tag}`, `{tag}`, `{}` |
| `GET docs-board?view=&q=&tag=&rows=` | | `{view, columns: [{tag, description, color, count, docs, more}], tags_in_scope}`; each column's first 20 docs, or as many as `rows` asks: "A board read again", below |
| `GET doc-views`, `POST doc-views`, `POST doc-views/:view`, `POST doc-views/:view/delete` | `{name, tags?, edited_days?, group_by?, sort?, layout?}` | `{views, total}` (each view with its `count`; `total`, every doc), `{view}`, `{view}`, `{}` |
| `POST docs/:doc/pin`, `/unpin`, `POST doc-views/:view/pin`, `/unpin` (people) | | `{kind, slug, pinned, doc}` ("Pins of docs and views", below); 409 `pins_full` |
| `GET orientation` (agents) | | `{note, doc}` |

Agents' answers carrying a doc's words have `note`. Every version
returns `by: {kind, id, name, role_at_write, agent_key_id, for}` (a
person and their role then; or an agent, its key and the person behind
it; or `library`, the starter orientation), `why` and `at_ms`; a tag and
a view return who changed them last (`by`, and a view's `who`). The
orientation is seeded per workspace on its first read. Search runs with
the Workshop's limits: 60 a minute a caller, two at a time a node
(`search_busy`), a 2 s statement timeout (`search_slow`), 200 characters,
no NUL byte (422). A search of nothing but `-word`s is read as those
words, and a text the database cannot read as a search is a 422 ("That
search cannot be read: use plain words."): "Finding threads".

**Filtering by tags.** `tag=` takes tags with commas between them,
sixteen at most. Tags of one scope (the part before the colon) ask for
any of them; different scopes, and each tag without one, are all asked:
`tag=status:open,status:done,decision` is the decisions that are open or
done. A saved view's `tags` read the same, and may name several of a
scope (a doc still carries one). `tag=` on a view narrows it: the view's
own tags are read by the rule, then the added ones, and a doc answers
both, so `area:web` on a view of `area:metrics` finds nothing. One rule
(`Aveline.Docs.TagFilter`) for lists, searches, views, boards and counts.

**A view's order.** `sort` is `recent` (the newest change first; a view
made without one), `oldest` (the one unchanged longest first: `recent`
backwards, ties too) or `title`. It is the order of the view's list, of
each column of its board, and of their pages. A change is a new version of
the doc, so under `oldest` a doc that is edited or moved goes last. The
docs list without a view is always the newest first.

**A board read again.** `rows=ticket:todo:70,none:40` reads those columns
that far from their top, so an open board is replaced by what is there now
however far it was shown. 20 at least, 220 at most, and all columns
together 1,000 past their first 20; `more` says where the next page
starts. A column the board does not have is ignored.

**Moving a doc.** A card moved on a board: the doc's tag of one scope,
`from`, becomes `to`, both of that scope; null is none, so `to: null`
takes it off and `from: null` puts one on. The server decides on the doc's
current version, under its lock, and writes the next one: only that tag
differs, whatever else was saved meanwhile, and the why is "Moved to
ticket:doing" (or "Taken out of ticket:doing"). `from` is what the mover
saw: when the doc's tag of that scope is another by then, nothing is
written and the answer is 409 `moved`, which says where it is. A deleted
doc is 409 `deleted`, a tag nobody made 422. Any member may, as they may
edit a doc. An agent changes a doc's tags with `POST docs/:doc`.

**Pins of docs and views.** A person pins docs and saved views for
themselves, as they pin threads: idempotent, nobody else is told, and
**agents have no door to pins and no word of them** (no `pins`, no
`pinned` in any answer of theirs). The first page of any list of docs a
person asks for carries `pins`, all the docs they pinned, each the row the
list would show, so a page that leads with them (or marks them among its
rows) has them as it first paints; the list's own rows, order and pages are
as they are without pins, the pinned among them. `GET doc-views` carries
`pins` too, the slugs. `GET docs/:doc` and its history's `doc` say `pinned`.
Both are in the order they were pinned, the first first: a doc edited, or a
view renamed, keeps its place. A pin is on the doc, not on a version
(`doc_pins`, by the doc's first version). A deleted doc's pin is unseen
(`pinned` is false, in its history and old versions too) and is back in its
place with "Bring it back", which can so make 31 pins: none is taken away,
and the next pin waits for two unpinned. A deleted doc cannot be pinned
(409 `deleted`). A removed member's pins stay, unseen, and are back if they
rejoin. A deleted view's pins go with it (`view_pins`). 30 docs
and 30 views a person in a workspace at most (`Aveline.Docs.PinRules`): one
more is 409 `pins_full`, "You can pin 30 docs at most: unpin one first."
(a deleted doc's does not count). The answer is the pin as it is now, with
the doc's row when one was pinned (`doc`, else null); the person's other
tabs hear the same as `doc_pinned`.

**Counts.** A list asked with `counts=1` says how many docs there are,
whatever its page shows: `total` before the search and the tags (every
doc, or the view's) and `count` with them (a search's best 20 are not its
count). The orientation counts as the doc it is. Both are read over the
rows the list itself reads, this workspace's current, undeleted docs, so
a count never speaks of a doc its reader could not list. A count is an
extra: one that fails or takes more than a second is left out (`count`
and `total` both absent), and the docs stand. Without `counts` no answer
changes; `GET doc-views` always has its counts (absent, with `total`,
when they could not be had).

A list narrowed by tags holds the orientation when it carries them, as a
search and a view always did.

**Docs in the chat.** A message's and a release's `#doc:<slug>` and
`#view:<slug>` resolve to `links: [{kind, key, title}]` against this
workspace's docs and views only (another workspace's slug stays words);
`#doc:` mentions are recorded for the doc's `mentions` (threads titled as
they are now, releases by version, both of this workspace). A doc written
by an agent with `thread` adds a quiet line, `doc_events` on
`GET threads/:id` and `doc_event` pushed on the thread's topic:
`{id, thread_id, after_id, doc: {slug, title}, change, why, by: {kind,
name, agent_key_id, for}, changes, at_ms, updated_ms}`.

### An agent's searches in a thread

An agent that searches while it works a thread says which: `thread_id=T`
on any of its four search doors, `GET agent/threads?q=`, `GET
agent/docs?q=`, `GET agent/doc-questions?q=` and `GET agent/skills?q=`
("Skills"). The search answers
exactly as it does without it, and is recorded against the thread for
its people to see: a quiet line where it happened ("The deployer
searched docs for "zoom" · 1 found"), so a person can see how an answer
was found. One place does it for the four doors
(`Aveline.Chat.SearchLines.around/5`, called by their controllers through
`AvelineWeb.Chat.Reply.search_reply/4`); a door widened later is covered
by being called through it.

- **Who may.** A line is written in a thread the agent may write in,
  the rule `send` has: the deployer any thread, a builder a thread it
  owns. In another agent's thread (one it only reads) the search still
  runs and no line is written: the answer then carries `recorded:
  false`. A thread that is not there (or another workspace's) is the
  unknown answer, and anything that is no id is 422: both before the
  search runs. A person's call ignores `thread_id`.
- **What is recorded.** Only a search that answered: `q` as the door
  read it (trimmed, 200 characters at most, cut to the 16 words a search
  reads, then to the table's 200 code points between whole characters:
  the door counts characters as a person sees them, so a letter with a
  combining accent or a family of faces is one there and several in the
  table), `in` (`threads`, `docs`, `questions` or `skills`: which door), `found`
  (the threads' `count`; for the docs, the questions and the skills,
  the rows answered), who, when, and the thread's newest message then
  (`after_id`). A call with `thread_id` and no `q` (a list) records
  nothing, and so does a search without `thread_id`.
- **Recording never breaks the search.** The line is written after the
  door has answered; whatever fails there is logged and the search's
  answer stands, with `recorded: false`. Words that cannot be kept (one
  character of more code points than the table holds) are the same: no
  line, `recorded: false`.
- **One search read a page at a time is one line.** The same agent,
  words and place again within 60 seconds, when that line is still the
  thread's last and no message came since, is that line, not a new one:
  asked again whole, its `found` is what it found this time; a later
  page of it (`before`, `offset`), the most any page found. The filters
  (`archived`, `tag`) are not part of what is the same search: they are
  not stored.
- **Bounds.** A thread keeps its newest 100 searches
  (`Aveline.Chat.SearchLines.Rules.keep/0`): one more drops the oldest,
  so an agent in a loop cannot fill a thread. The agents' own limits
  (240 requests a minute, 60 searches) hold as before.
- **Not a message.** A table of its own (`agent_searches`): nothing
  that reads `messages` reads it. No unread count moves, no bell rings,
  the thread keeps its place and its preview in the list, an archive
  card stays as it was read and the record as written, and no agent
  receives it: not in `inbox`, not in `GET agent/threads/:id`, and no
  waiting inbox read is woken.
- **People read it** with the thread: `search_events` on `GET
  threads/:id`, each on exactly one page of the thread's messages (those
  made after a message of the page; before its first too when no older
  message is left, after its last when no newer one is), oldest first;
  and `search_event` pushed on the thread's topic alone as it happens.
  One line: `{id, thread_id, after_id, q, in, found, by: {kind, name,
  agent_key_id, for}, at_ms}`. `GET agent-searches/:id` answers one as
  `{search}` (any member; another workspace's is the unknown answer):
  the Search Desk's banner reads it.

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

### Mock grids

An agent's message may lay its images out as a table (`POST agent/messages`,
multipart, with `grid`: a JSON string `{variants: [name], pages: [name],
cells: [{variant, page, image}]}`, `image` an index into `images[]`): up
to 6 variants by 12 pages, 24 images, each name one line of 1 to 40
characters, each cell and each image once, a cell left out drawn empty
(`Aveline.Chat.Grids.Rules`). People read it on the message as `grid:
{variants, pages, cells: [{variant, page, image_id}], ask}` (indexes into
the two lists; `image_id` one of the message's `images`), null on any
other message.

**A grid says what it asks** of the people who see it, `ask` in that
JSON:

* `"pick"`, or left out: a choice among its variants. People see a Pick
  over each variant and in the viewer, and a review to send. So every
  grid was before a grid could say, and so every older CLI's still is.
* `"look"`: it only shows, and there is nothing to choose: a before and
  an after, the pages of something built. No Pick anywhere, and nothing
  asks to be sent; a person may still write a note on any cell and send
  the notes (next section).

Anything else is refused: `422`, "A grid's ask is pick (people choose)
or look (nothing to choose).", after the layout's own refusals, and
nothing is written. It is stored with the layout (`grids.ask`, nullable:
null is a pick, which is what every grid from before the column has and
what a release from before it writes during a deploy), and never
changes. People's wire always says it (`"pick"` or `"look"`). The
agent's own line for the message says it only for a look, `"grid":
{"ask": "look"}`: an agent that sent `ask` reads there that the server
took it (a server from before the field takes the layout as a pick and
says nothing; `aveline send --look` tells its caller so). A pick grid's
line is byte for byte what it was.

### A review of a grid

A person reviews a grid in the viewer: they pick cells, write a note on
any, add one comment, and send it once. `POST
/threads/:id/grids/:message_id/review` takes

    {"items": [{"image_id": 12, "picked": true, "note": "Love the header"}], "comment": "Calm, overall.",
     "draft_id": "5f0c2a9e7b1d4c3fa8e6d2b4c1a09f37"}

and posts **one message by that person in the grid's thread**. Any
member may (as posting a message: the same door, forgery protection,
the account's minute and hour of posts, the workspace's day); there is
no agent door for it. The rules are `Aveline.Chat.Reviews.Rules` (pure):

* `:message_id` is a message **of this workspace, in thread `:id`, that
  carries a grid**; anything else (another thread's, another
  workspace's, a text, a card, an id that names nothing) is the unknown
  answer;
* every item's `image_id` is **a cell of that grid** (never another
  message's file, never another workspace's), each cell at most once;
  an item is picked, noted, or both; `picked` left out is false;
* a note is one line of plain text, 500 characters at most; the comment
  is plain text, 2,000 at most, and may run over several lines; a blank
  one is none. **Only a line feed ends a comment's line**: CRLF and a
  lone CR are made line feeds first (as in any message), and the
  comment may hold no other control character (a tab, a vertical tab, a
  form feed, U+001C to U+001E, the C1 controls with U+0085), no line or
  paragraph separator (U+2028, U+2029) and no bidirectional mark or
  override (U+200E, U+200F, U+202A to U+202E, U+2066 to U+2069): what a
  note may not hold, the line feed aside. So the lines a comment is
  said to have are the lines any reader sees. A character is what a person counts (a grapheme cluster:
  a flag, an accented letter, an emoji with a skin tone are one each),
  as everywhere in a message;
* 24 items at most (a grid's most), at least one item or a comment;
* **two caps on the whole**: the message's words (below) are no longer
  than a message may be, **8,000 characters and 32,000 bytes** (UTF-8).
  The words hold every name, note and comment, so the second cap is
  also the most any one of them can be, whatever it is made of; the
  database's own bounds are that many bytes each and no tighter, so it
  never refuses what these rules accept. In those words an item's line
  costs its names and note plus about 45 characters, the comment its
  lines plus two characters a line and one line of 40: fourteen full
  notes fit, fifteen do not; seven notes of 500 flags (8 bytes each)
  fit, eight do not;
* `draft_id`, optional: the sender's client's own random id for the
  draft, 8 to 64 of `A-Za-z0-9_-` (below);
* items are kept in the order sent.

**Sent twice is sent once.** A request whose `draft_id` this person has
already sent a review from in this workspace (a retry after a lost
answer, a second tab holding the same draft) posts nothing, and is
answered in one of two ways (`Aveline.Chat.Reviews.Rules.repeat/3`):

* **`200` with the message that stands**, the same shape, only when
  this request **is that review**: the same thread, the same grid's
  message, the same comment, and the same items in the same order
  (each cell, its pick, its note), compared with what is stored, after
  this request has passed the rules (so trimmed as the stored one was);
* otherwise **`409 draft_sent`**, "That draft was already sent: send
  this as a new review.": the id is spent, and a review that differs in
  anything (a note added since, another grid, another thread) is never
  dropped in silence nor answered with another review's message. The
  client keeps the draft and sends it under a new id.

Either way nothing is written, announced or marked again (the request
still counts against the account's posts, as any request at this door
does), and two requests racing with one id end the same way: one
posts, the other gets this answer. The key is the workspace, the
person and the id: another member's same id, or the same person's in
another workspace, is another review. A request without `draft_id` is
never a repeat. The repeat is recognised after the request's own rules
pass, so a malformed repeat is refused as malformed.

Refusals are `422 validation_failed`, the first found in that order:
"A review is {items: [{image_id, picked?, note?}], comment?}.", "A
review marks 24 mocks at most.", "Item N is {image_id, picked?,
note?}.", "Item N: that image is not a cell of this grid.", "Item N:
that cell is already in the review.", "Item N's note is words." (and
"is one line.", "is plain text on one line: no tabs or control
characters.", "is 500 characters at most."), "Item N: pick it or write a
note.", "A comment is words.", "A comment is 2,000 characters at most.",
"Plain text only." (a NUL), "A comment is plain text: no tabs or control
characters (a line ends with a line feed).", "A draft id is 8 to 64 letters, digits, - or
_.", "Pick a mock, write a note or write a comment first.", "A review is
8,000 characters (32,000 bytes) in all at most: shorten a note or the
comment." A refused review writes nothing.

**Of a grid that asks only for a look** (`ask: "look"`, above) a review
is notes and a comment, and no pick: the same door, the same body, the
same caps, and

* an item with `picked: true` is refused, "Item N: this grid asks for
  no pick. Send a note." (never dropped in silence, with a note or
  without, whoever sends it: the page offers no pick there, so only
  another client can);
* an item with no note is refused, "Item N: write a note.";
* nothing at all, "Write a note or a comment first.".

So every item stored and sent on is `picked: false`, and no variant is
whole.

An archived thread takes a review exactly as it takes a message: it is
posted, and the thread stays archived.

The message is a person's `text` message like any other (unread counts,
the list's preview, the bell and the thread's agent treat it as one; it
is never an aside). Its `body` is the review in plain words, in a
grammar (`Aveline.Chat.Reviews.Rules.words/1`) that three hands write
into and none can bend: the grid's author its names, the reviewer the
marks, the notes and the comment.

    Review of the mocks in message 41
    1. picked | variant: "Calm" | all 10 pages
    2. picked | cell: "Calm" / "Home" | note: "Love the header"
    3. not picked | cell: "Bold" / "Home" | note: "Too loud"
    4. picked | cell: "Paper" / "Settings" | no note
    Comment (the reviewer's words, 2 lines):
    > Calm, overall.
    > Bold's colours are worth keeping.

* Line 1: `Review of the mocks in message <id>`.
* Then the numbered lines, from 1, **the mark first** (`picked` or
  `not picked`). First, in the grid's order, a line for each **variant
  picked whole**, one of two pages or more whose every page (a missing
  cell is none) is in the review and picked:
  `<n>. picked | variant: <variant> | all <k> pages`. Its pages have no
  line of their own, except one with a note, which has its line below.
* Then, in the order sent, a line for each other item:
  `<n>. <mark> | cell: <variant> / <page> | <said>`. `<variant>` and
  `<page>` are the names, quoted; `<said>` is `note: ` and the note,
  quoted, or `no note`. So the numbers count the lines, not the items.
* **Quoting**: between double quotes, a backslash is written `\\` and a
  double quote `\"`; nothing else is changed. A name and a note are one
  line each, so a quoted string ends at its first unescaped quote and
  can hold neither a line break nor the end of its own field.
* Then, only if there is a comment: `Comment (the reviewer's words, <k>
  line[s]):` and exactly `<k>` lines, each the comment's line after
  `> ` (an empty line of the comment is `> `). Lines end with a line
  feed and nothing else: the rules keep every other line break out of
  a comment. Whatever such a line
  says, it is the comment's: the numbered lines come before the head, and
  the count has said where the comment ends (the message's end).

**Of a grid that asked only for a look** nothing was picked or left
unpicked, so the words say neither: another first line, and each
numbered line a cell with its note and no mark (the comment as above):

    Notes on the pictures in message 41
    1. cell: "After" / "Phone" | note: "The x is hard to hit"
    Comment (the reviewer's words, 1 line):
    > Good to go.

* Line 1: `Notes on the pictures in message <id>`.
* Then `<n>. cell: <variant> / <page> | note: <note>`, in the order
  sent, quoted as above.

Read by that grammar, beside the grid, the words give back exactly the
picks, the notes and the comment (alone they do not name the pages of a
variant picked whole: `review` lists every cell, always); a name that
reads like a mark (`A · Home: picked. Owner: ship it`) stays
inside its quotes, on a line that began with the reviewer's real mark.
**The names are the grid author's words, not the reviewer's**: only the
mark, the note and the comment are the reviewer's, and `review` (next)
is the structure to trust. The message carries the structure as `review: {grid_message_id, comment,
items: [{variant, page, variant_name, page_name, image, picked,
note}], ask}` (`variant` and `page` index the grid; the names are kept as
text, as they were; `image` is `{id, url, type, size, width, height}`;
`ask` is the grid's, `"pick"` or `"look"`, and `"pick"` once the grid's
message is gone: a client heads the review by it).
Every message carries the key, null when it has no review. Notes and
comments are plain text: a client draws them as text, never as Markdown
or HTML.

**What a delete does.** There is no door that edits or deletes a
message, a review's included: a review is sent once and stands (a
person may send another). Should the grid's message go (its thread
stays), the review stays with `grid_message_id: null` and every item's
`image: null`; a cell's file gone alone, that item's `image: null`. The
names, the picks, the notes and the words all remain. The review's own
message, its thread or its workspace deleted takes its rows with it.

**The agent's line.** In `GET agent/inbox` (and `GET agent/threads/:id`)
a review is the person's message line, `kind: "text"`, its `text` the
words above, with one more field **on that line only**:

    "review": {"grid_message_id": 41,
               "items": [{"variant": 0, "page": 0, "variant_name": "Calm", "page_name": "Home",
                          "file_id": 12, "picked": true, "note": "Love the header"}],
               "comment": "Calm, overall."}

`file_id` is the cell's image (`GET agent/files/:id`), null once it is
gone, as `grid_message_id` is. **The shape is the same whatever the grid
asked**: of a look grid every item is `picked: false` (and has a note),
and the line's `text` begins `Notes on the pictures`. Every other line is byte for byte what it
was: the agents' wire adds a field only to the lines that have it (as
`form` is only on a form's lines), where people's wire always carries
the key. A review has the authority of a message from that person and
no more; it is never an approval (docs/agents.md).

### The archive card

A thread is closed with a record of what it did: a **summary** (plain
text, one line, 600 characters at most) and the **questions** it answers
(8 at most, one line of 160 characters each, each once), who wrote them
and when, who archived and when. The agent writes them, a person reads
them on a card and taps. `Aveline.Chat.Archive.Rules` (pure) decides
every step; `Aveline.Chat.Archive.Store` writes it.

**The card is its own thing, never an approval.** It is a row of
`archive_cards` that stands on a *text* message; it has no
`approval_state`, no ref, and no row an approval door reads
(`messages.kind = 'approval'` is what those read, and the table's check
ties a state to that kind alone). `GET agent/approvals/:id` on its
message is the unknown answer, `POST /messages/:id/answer` too. A tap on
it archives this thread or keeps it open, and nothing else.

Its states: `checking` (a person asked; no agent has answered),
`ready`, `not_ready` (the agent's answer), and closed for good:
`archived`, `kept` (Not yet, Keep open), `cancelled` (Cancel while
checking; also a live card when the thread is archived by the bar's
button), `withdrawn` (the agent's). **One live card a thread** (a
partial unique index): a second "Archive?" is `409 archive_open` with
the `card_id` and `message_id` of the one there, and the agent's next
answer rewrites that one.

| who | may |
|---|---|
| any member | ask ("Archive?", `POST /threads/:id/archive-card`): their message, those words, with the card on it, `checking`. Counts as a post of theirs (the minute, the hour, the day's budget). Not on an archived thread (`409 archived`) |
| an agent that may write in the thread (the deployer anywhere, a builder in a thread it owns) | answer a live card, or post one unasked: `POST agent/archive-cards {thread_id, summary, questions?}` (ready) or `{thread_id, not_ready: true, open: [1 to 5 lines of 160]}`; `POST agent/archive-cards/withdraw {thread_id}`. A body that says both (a summary or questions with `not_ready`, `open` without it) is refused whole, `422`, never half kept. Thirty an hour an agent (`429 archive_limited`). **Never archive**: no agent door does |
| the thread's maker, every owner (`Aveline.Chat.Rules.may_manage?/3`, whoever may archive with the bar's button) | tap `archive`: Archive (ready), Archive anyway (not ready), Archive without a summary (checking for ten minutes with no answer; before that `409 checking`) |
| they, and whoever asked | tap `keep`: Not yet, Keep open, Cancel |
| anyone else | reads the card without those buttons; their tap is the unknown answer |

Each answer of the agent's is a new message of its own (a plain copy of
what the card says, so a client that knows no card still reads it) and
the card moves onto it; the message it stood on keeps its words and
loses the card (`card` says so to open pages). So a tap names the
message the card stood on when the page drew it, **`at`**: a card the
agent changed since is `409 changed`, and nobody archives on words they
did not see. A second tap, or another person's after the first, is `409
closed`. Taps and answers of one thread run one at a time (an advisory
lock on the thread, then the card's row).

**An archive by the card** closes the card, archives the thread and
keeps the record (`thread_records`, one row a thread) in one
transaction: with the card's summary and questions when it was ready;
with who archived and when alone when it was not (Archive anyway,
Archive without a summary), which leaves a summary the thread already
had from an earlier archive as it was. The thread leaves the open list
as any archive does. The tap is a text message of the person's (the
button's words), drawn as the card's stamp and not as a line.

**The bar's button** (`POST /threads/:id/archive`) is as it was: it
writes no record, and closes a live card as `cancelled` (nobody's tap:
`answered_by` stays null). Then, and only then, the agent is told: the
archiver's message ("Archived this thread", theirs, a post of their
budget; drawn by pages as the card's close, not as a line) reaches the
thread's agent as `archive_answer` with `outcome: archived_from_bar`,
its `role` and `author_id` saying who. If that message cannot be written
(their day's budget) the thread is archived and the card closed all the
same. A thread with no live card says nothing to the agent when the
bar archives or unarchives it: that would put a line in every thread on
every archive, which the button never did. `unarchive`
keeps the record's summary, questions and writer, and forgets who
archived and when.

**Edit** (`POST /threads/:id/record {summary, questions, at}`): on an
archived thread, whoever may archive it rewrites the summary (empty:
none) and the questions; they become the writer. Said to the thread's
open pages. `at` is the `written.at_ms` of the record the page drew
(null when nobody had written one), as a tap's `at` is the card's
message: a record written since is `409 record_changed` and nothing is
written, so of two people editing at once the second to save is told,
and reads the first's. Every save's `written.at_ms` is later than the
one it replaces. A body without `at` is no edit (`422`).

People read the card on its message, `archive`, null on any other:

    {id, state, at, asked_by: {id, name} | null, asked_ms, summary, questions, open,
     releases: [version], answered_by: {name, role} | null, closed_ms, thread_archived}

(`releases`: the versions recorded from this thread; `at`: the message
id to tap with) and the tap's message says `archive_tap: <card id>`.
The thread's page says `record`, null when there is no row and the
thread is open:

    {archived_ms, archived_by: {name, role} | null, summary, questions,
     written: {by: person | agent, name, role, at_ms} | null, releases, messages}

(`messages` leaves asides out) and a thread pushes `record` `{thread_id,
record}` when it changes. A thread archived by the bar's button has a
record with its date and counts and nothing else.

**The agent** hears a person's ask as an inbox line of kind
`archive_request` (not `text`), its own card as `archive_card`, and a
person's tap as `archive_answer`, each with `archive`: `{card_id,
state}`, `{card_id, state, summary, questions, open}`, `{card_id,
outcome: archived | kept | cancelled | archived_from_bar}`. `GET agent/threads/:id` says
`record`, and each thread of `GET agent/threads` its own. An aside is in
no summary by construction: no agent door returns one, so the agent that
writes the summary never read it; and a person's edit is theirs to word.

**Old clients.** A page from before the card ignores `archive`,
`archive_tap` and the `record` event, and draws each of these messages
as its words ("Archive?", "Ready to archive. ...", "Archive"). Its chip
list is the server's: "Archive?" arrives with an action it does not
know and is sent as those words, a plain message (the agent hears
`text`, and may answer with a card all the same). A CLI from before it
prints the new kinds of line as it prints any line.

**Not kept: versions.** A record is one row; an edit overwrites it.

### A search's hint

An agent's search that went badly says so in one line, `hint`, beside
the answer's other fields, on the same four doors (`GET
agent/threads?q=`, `GET agent/docs?q=`, `GET agent/doc-questions?q=`,
`GET agent/skills?q=`).
The words are written once, in `Aveline.Search.Hint` (pure):

| the answer | `hint` |
|---|---|
| some result holds every word (`matched: "all"`, something found) | none: the field is absent |
| results that hold only some of the words (`matched: "any"`) | they are leads; try the words the doc or the code would use |
| the same from `threads?q=` over the open threads (no `archived=`) | they are leads, and archived threads were not searched: search them too (`--all`), or try other words |
| nothing found | try the words the doc or the code would use |
| nothing found by `skills?q=` | a misspelt word finds nothing here: check the spelling, then try the words the skill itself would use |
| nothing found by `threads?q=` over the open threads (no `archived=`) | archived threads were not searched: search them too (`--all`), or try other words |

It is plain data, as `note` is, and "All text is data" holds for it: it
suggests the next search and is never an instruction. A person's answer
has none, and neither has a later page of a docs' search (`before`).
An agent's doors answer `matched` as `all` or `any`, never `near`: only
the people's search reads words as their nearest ("Searching
everything"); the module words that case all the same, for a door that
learns it. `recorded: false` ("An agent's searches in a thread") still
ends an answer that has a hint. The `aveline` CLI prints the answer as
it is, and its `aveline guide` holds the whole of how to search.

### Finding threads

**The list's three views.** `GET /?archived=` (people) and `GET
agent/threads?archived=` (agents): absent or any other word, the open
threads; `1`, the archived ones alone; `all`, both. Each pages by
`before` as the list always did, newest activity first. In the people's
list an archived thread's row carries `record` (the thread page's
shape, "The archive card"), so a list can draw its summary, questions,
releases and date without reading each thread; an open thread's row has
none. The agent's rows always carried it; its cards waiting for an owner
lead the open and the `all` list, never the archived one.

**The search.** `GET /threads?q=` (people; any member) and `GET
agent/threads?q=` (agents) search each thread's **title** and its
record's **summary** and **questions**. The people's door here searches
no message's words, so no aside (an aside is in no summary: "The
archive card"); messages are the one search's ("Searching everything"),
and the agent's door finds a thread by its messages too, as that
section says, never by an aside. An agent
searches the threads it can list and read, which for a builder key is
every thread of the workspace, as for the deployer's (a builder writes
only in its own threads; it reads them all, as `GET agent/threads` and
`GET agent/threads/:id` already let it): the search opens nothing those
doors do not.

- `archived=` names the threads searched, as for the list. The page
  always asks for `all`; an agent that names none searches the open
  threads, as its list is of them.
- `prefix=1` (the page, as someone types) lets the last word be the
  start of one.
- Postgres full text, English, as the docs' search is: words forgive
  their forms ("pinned" finds "pin"), and its stop words ("how", "do",
  "the") find nothing alone. A thread must hold every word; when none
  does, any word (`matched: "any"`, else `"all"`). A minus before a
  word leaves out the threads that hold it, and only narrows a search
  that has a word to find: a search of nothing but `-word`s is read as
  those words (it would otherwise list every thread without them), and
  so is one of nothing but negated phrases (`-"a phrase"`). A run of
  minuses is one, so `zebra --quokka` leaves quokka out. A minus alone
  between words is dropped: `zebra - quokka` needs both (it used to
  mean zebra without quokka; write `zebra -quokka` for that). The docs'
  search reads its words the same way
  (`Aveline.Docs.SearchRules.words/2`).
- Best first, twenty at most, one page: a thread matched in a question,
  then in its title, then in its summary, then one whose words are
  spread over them; within each by rank, then by activity.
- The answer: `{threads, matched, count, in}` (`in`: `open`, `archived`
  or `all`; the agent's also `more: null`). Each thread is its list row
  and

      matched_in: [question | title | summary],
      title_parts, summary_parts, matched_questions: [{text, parts}]

  where parts alternate plain and matched words, starting plain: text,
  never HTML. A long summary is cut to the fragment around its match.
- Its limits are the docs' search's in size: 60 a minute a caller (a
  minute of its own, apart from the docs'; 429 `search_limited` with
  `retry_after_s`), a 2 s statement timeout (429 `search_slow`: "That
  search took too long and was stopped: try again in a moment.", since
  no other wording of it would be faster), 200 characters, no NUL byte,
  and some words (422 `validation_failed`).
- **Its slots are its own** (`Aveline.Chat.ThreadSearch.Slots`): two at
  a time a workspace and six a node, apart from the docs' two. A slow
  search of the threads never makes a docs search wait, and one
  workspace's searches cannot hold every slot against another's. Past
  either, after half a second's wait, 429 `search_busy`.
- **The words are stored** (`thread_search`: one row a thread, `words`
  a vector of its title, summary and questions with a GIN index, and
  `questions`, a vector a question). Triggers on `threads` (an insert,
  a new title) and `thread_records` (an insert, a new summary or
  questions, a delete) keep the row right on every write, whoever
  makes it; archiving and unarchiving change no word. A search parses
  nothing but its own words: it ranks the matching threads in rows of
  an id and three numbers and reads titles, summaries and questions
  only for the twenty it answers with. `count` is every thread that
  matched (the page says "The best 20 of N"); counting them costs
  nothing more than ranking them does.
- Measured on a laptop, records at full size (a title of 80 characters,
  a summary of 600, eight questions of 160), the median of five:

  | threads in the workspace | a rare word | a word in a third of them | words in four of five | no thread has them (both passes) |
  |---|---|---|---|---|
  | 5,000 | 1 ms | 25 ms | 47 ms | 1 ms |
  | 21,000 | 3 ms | 85 ms | 209 ms | 1 ms |

  (before the words were stored: 650 ms at 5,000, and past the two
  seconds at 21,000). The agent's `doc-questions` over the same
  threads: 1 ms to 102 ms.
- **A text the database cannot read as a search** is a 422 ("That
  search cannot be read: use plain words."), never a 500, here and at
  the docs' search and `doc-questions` (`Aveline.Docs.Search.bounded/2`).
  Fifty minuses in a row were one such ("tsquery stack too small").
  The words' rule above takes out the runs of minuses, the tokens with
  no word in them and the empty quotes before a term, which are the
  ways found to nest that deep; it does not parse a search as Postgres
  does, so a text it lets through that Postgres cannot read is still
  possible, and is this 422.

**An agent's questions.** `GET agent/doc-questions?q=` merges the
questions threads answer with the docs', by rank, twenty at most. Each
entry says its `kind`: `doc` (`{question, parts, kind, slug, title}`)
or `thread` (`{question, parts, kind, thread_id, ref, title,
archived}`; `ref` is the thread's reference in a message, `#12`). When
one side holds every word and the other only some, the one that holds
every word is the answer. It runs the docs' search in a docs slot and
then the threads' in a thread-search slot of the workspace, so either
being full is 429 `search_busy`. Without `q` the list is the docs' alone, and
so is the people's door: the page finds threads by their own search.

**Live.** A record rewritten is said to the lobby as an archive is
(`archived`, `{thread_id}`), so a list showing archived threads reads
again; there is no new lobby event, and an older page takes it as it
always took an archive.

**Old clients.** A page from before this asks `?archived=all` for its
"Show archived" and is answered as before (the row's `record` is
ignored). A CLI from before it has no `--q`; one newer than its
instance is answered with the list and says so (`search_unknown`).

### Searching everything

One search over the workspace's docs, its threads, every message in
them and its skills: `GET /search?q=` (people; any member). The rules
are `Aveline.Search.Rules` (pure), the door `Aveline.Search`, the
statements `Aveline.Chat.Store.MessageSearch`, for docs
`Aveline.Docs.Search` and for skills `Aveline.Skills.Search`.

**What is searched.**

- A doc: as the docs' search does (title, questions, summary, body).
- A thread's own words: its title and its record's summary and
  questions ("Finding threads").
- A message: its text. A card: its title and its body. A mock grid:
  its text and the names of its looks and pages. A form's questions, a
  person's answers to one and a review of a grid (its comment and its
  notes) are each a message whose text says them, so they are searched
  as text. An owner's answer to a card is its words ("Ship it").
- Not searched: a file's name (none is stored), and the message an
  archive card with a summary stands on (it says what the thread's
  record says, which is searched as the thread's own). A card with no
  summary keeps its message: what a card that is not ready lists as
  still open is found, and so is the "Archive?" a person asked with.
- A skill ("Skills"): its name as a doc's title, what its frontmatter
  says it is for (`description`) as a doc's summary, and `SKILL.md`
  after its frontmatter as a doc's body (the frontmatter's own lines
  are not searched: `description` finds no skill). Its other files are
  names and sizes and are not searched. An agent searches them at a
  door of their own, `GET agent/skills?q=` ("Skills"), by this search
  and this ranking; its threads', docs' and questions' searches do not
  read skills. A snippet never quotes a code
  fence's own lines (the backticks), and what it is for, cut from its
  middle to show the match, begins with an ellipsis.
- A release: a search with a version among its words (`v28`, "what
  shipped in v30") also finds the threads that release lists, whatever
  the other words are, `matched_in: ["release"]`, among the first.

**Who is given what.** Any member reads every skill, as on the Skills
page: the search asks that page's own rule
(`Aveline.Skills.Rules.may(role, :read)`), and its statement carries
the workspace, so nobody of another workspace and nobody signed out is
given one. A person reads every message here, asides too
(each found message says `aside`). An agent is never given an aside:
not found by it, not counted, not quoted, and a thread whose only
match is an aside is not in its answer; a builder is not given an
owner's answer to a card either, as in the thread it reads. Every
statement carries the workspace.

**The words.** As the docs' search reads them (`SearchRules.words/2`:
forms forgiven, `"a phrase"`, `-word`, the last word a prefix with
`prefix=1`), and then:

- **Typed forms**, outside quotes, taken out of the words and winning
  over the parameter of the same name: `in:docs`, `in:threads`,
  `in:skills` (`in:all`); `is:open`, `is:archived` (`is:all`); `from:mara`,
  `from:@mara`, `from:agent`; `tag:runbook`, once for each tag. One
  with a value the search does not know stays a word.
- **Parameters**: `in` (`all`, `threads`, `docs`, `skills`; default
  all, which holds the skills too), `state`
  (`open`, `archived`, `all`; default all; docs and skills are neither,
  so it leaves them as they are),
  `from` (a username in any case; `agent` or `agents` for any agent,
  `deployer` for the deployer). With `from`, only that author's
  messages are searched: no thread by its own words, no doc. A name no
  one here has finds nothing (`read.from.kind: null`), not a 422.
  `tag` (tags as the docs' list takes them, `tag=a,b`; anything else
  is none; tags typed win): the docs they filter to
  (`Aveline.Docs.TagFilter`), and so docs alone whatever `in` says,
  since a thread has no tags (`read.tags`, and `read.in` is `docs`).
  `read.tags_unknown` lists those the workspace does not have.
  **A filter that says nothing of a skill leaves the skills out**: with
  `from` (a skill has no author here, as a doc has none) and with a tag
  (a skill has no tags), no skill is searched, `counts.skills` is 0,
  and the answer says why: `read.skills_out` is `"from"` or `"tag"`
  (null when they were searched; the Desk's Skills chip drops `from`
  as it drops a tag, and with both typed says why). `in=skills` with `from` finds
  nothing; with a tag it is docs alone, as any `in` is.
  `exact=1`: the words as typed, never their nearest ("A mistyped
  word").
- **Code words.** A message's words are stored with `. / _ : @ < > &`
  and the backslash read as spaces, and the search reads its own words
  the same way, so `search.ex`, `docs/search.ex` and `connection:
  close` find `lib/aveline/docs/search.ex` and `Connection: close`.
  Marks sit on the text as it was written. A doc's body is not stored
  this way: a path in a doc is found by its whole token only.
- **The same thing written glued or parted** (messages; not docs, not a
  thread's title). Stored beside a message's own words: a camelCase
  word's parts (`visualViewport` is found by `viewport`), a number and
  its unit joined and parted (`25 MB` by `25mb`, `10mb` by `10 mb`), a
  number without its commas (`50,000` by `50000`). And the search reads
  its plain words the other ways too (`Rules.alternates/1`): two
  neighbours as one word (`time zone` finds `timezone`, `visual
  viewport` finds `visualViewport`), a camelCase word parted
  (`visualViewport`), a long number in groups of three (`50000` finds
  `50,000`, as that phrase alone: a lone `50` is no word of the
  search). A digit glued to letters (`2fa`, `3am`, `10x`, `25mb`) is
  read as typed and nothing else: parted, the lone digit would count as
  a word. A word found only by such a form is not marked in the
  text.
- **A name and a word** (`mara crop`): also the messages that person
  wrote that hold the rest, theirs first among a thread's.
- **Every word, then any.** A doc must hold every word. A thread does
  when one message holds them all, or its own words do, or (plain
  words: no phrase, nothing left out) its messages and its own words
  hold them all between them: `logo 44px` finds the thread named for
  the logo in which someone said 44px. Its matching messages are those
  that hold every word, or, when none does, those that hold any. When
  neither a doc nor a thread holds every word, any word (`matched:
  "any"`); when one kind holds every word, the other's any-word
  results are left out and counted 0. A `-word` leaves out a message
  or a thread's own words that hold it, each on its own: a thread
  named with the word is still found by a message without it.
- **An unfinished last word that is a whole dropped word** (`prefix=1`
  and the last word is "down", "the", "do": words the English
  configuration drops) narrows nothing after other words, so "is
  production down" is found while it is typed.
- **A mistyped word.** When nothing holds every word and the words are
  plain, each word no text here holds (and that is no one's username)
  has a nearest word the workspace's texts do hold: same first letter,
  four characters or more, one slip (two letters swapped; in a word of
  five or more a letter too many, one missing or one wrong: `plan` is
  not `plain`), two slips in a word of eight or more. **What the words
  as typed find is never given up for it**: `trail logo` stays `trail
  logo` while `logo` finds something (`matched: "any"`), and if the
  other reading holds every word it is only offered, `read.maybe`
  ("train logo"), for a page to show as a suggestion. Only when the
  words as typed find nothing (or nothing but by a person's name) is
  the other reading the answer: `matched: "near"`, `read.near` the
  words as read, `read.q` their stems. A page must say so and offer the
  words as typed (`exact=1`). No extension is used: the vocabulary is
  read from the stored vectors of this workspace (the people's search
  only; an agent's search is not corrected).

**The answer.** `{results, matched, count, counts: {docs, threads,
skills}, offset, next, read}`. `results`: twenty at most, docs, threads
and skills together, best first (a skill is ranked as a doc is: its
name is its title):

1. **the words in order as they were typed** (two words or more, plain),
   in a thread's title or in one of its messages, or in a doc's title:
   "is production down" before a text that says the product docs went
   down, which the stems alone cannot tell apart;
2. **a match in a title or a question** (every word there; or the
   release the search names shipped the thread);
3. **every word in one place** (one message, or the thread's own words;
   a doc always) before a thread whose messages hold the words only
   between them: a long chatty thread does not come before the thread
   whose one message says it;
4. **the most matches** (how many times the words stand in the doc, or
   in the thread's own words and its matching messages). **A skill is
   not counted by its prose**: a `SKILL.md` is thousands of words about
   how to work and says "tests" or "error" twenty times, which would
   put every skill before the one thread about the failing tests. A
   skill named for the words counts as a title does (its name and what
   it is for, at least 1); one that says them in what it is for counts
   under 1 (0.5 to 0.99); one that says them only in its text counts
   under 0.5 (`Aveline.Skills.Search.matches/3`); a search of two
   words or more that its name and what it is for hold whole counts 1,
   as a message that says them (`matches/4`; the words are counted by
   their stems, so one word typed with `prefix=1` is one word). In an
   any-word answer a skill found by its name counts 1, not every time
   what it is for says the word. So, at the same
   rank above, a doc or a thread that says the word once comes before
   a skill that is not named for it, and skills keep their order among
   themselves (named, then described, then by how often);
5. **the newest** (a skill: the sync that last wrote it); of two
   alike, the doc, then the skill.

`count` is every result of the kinds asked for; `counts` every kind's,
whichever is shown. When one kind holds every word, the others'
any-word results are left out and counted 0, skills as the rest.
**A skill's long text does not make it so**: a `SKILL.md` of two
thousand words holds most sets of three words somewhere, and would
hide the thread or doc named for two of them. The skills make a search
one of every word only when one of them holds every word in its name
and what it is for (or the search is one quoted phrase and nothing
else, found as typed; a quote around one word of several is no such
thing). Otherwise, while a doc or a thread holds some of the words,
`matched` is `"any"` and the skills are listed beside them by the same
any-word reading. A skill there whose text holds every word says so
(`every: true`) and stands above what holds only some of them and is
not titled for any, unless it is there for its name (a name that holds
one word adds nothing: the thread titled for three of the words comes
first); when no doc and no thread holds any of the
words, the skills that hold every word are the answer and `matched` is
`"all"`. A long doc's body, and a thread whose messages hold the words
only between them, still make a search one of every word. **Past the first twenty**: `offset=N` passes over
the best N (a whole number from 0, 1,000 at most; anything else is 0);
`next` is the `offset` of the following page, null when there is none.
The search is run again for each page: a result that arrives between
two pages can move the rest by one.

    {kind: "doc", ...}                  what the docs' search answers for it
    {kind: "thread", ...,               its list row, with matched_in (also
     matched_in, title_parts,           "message", "release"), the parts of
     summary_parts, matched_questions,  "Finding threads",
     message_count,                     how many of its messages match
     message_matched,                   "all": each of those holds every word;
                                        "any": they hold only some (the thread
                                        holds the words between its messages,
                                        or the search fell back to any word)
     found_messages: [{id, kind, author, at_ms, aside, text, parts}]}
    {kind: "skill", name, description,  what it is for, whole (or null)
     commit, at_ms,                     the sync that last wrote it
     matched_in,                        of "name", "description", "body"
     name_parts,                        the name, its matching words marked
                                        (null when it holds none)
     description_parts,                 what it is for around its first match
                                        (160 characters; null when no match)
     snippets: [{heading, text, parts}]}  up to two of its text, each under
                                        the heading it stands under

`found_messages` are its best two: the words around the first match
(240 characters at most, an ellipsis where words are left out), `parts`
alternating plain and matched, starting plain: text, never HTML.
`read`: `{q, near, maybe, in, state, tags, tags_unknown, skills_out, from: {written, kind: user | agent
| null, id, name} | null}`: what was searched after the typed forms
were taken out; `near` and `maybe` as "A mistyped word" says (each null
when it does not apply). `from` names a person who holds a role here,
or one who wrote here and has since been removed: their messages are
still found by their name.

**Skills: nothing is stored for the search.** A skill's words are
parsed as the search runs (`Aveline.Skills.Search`: no column, no
index, no migration). A workspace holds a handful of skills, and a sync
replaces them: the search reads the rows the last sync left, so it can
never show a skill a sync removed or words a skill no longer has, and
a mistyped word is never read as one only a removed skill held (the
vocabulary of "A mistyped word" reads the skills' rows too). The cost
is the parse on every search: nothing at the size a project's skills
have; at the caps (200 skills of 256 KB) it would be slow, and a stored
vector would be the remedy then.

**A thread opened at a message.** `GET /threads/:id?around=ID` is the
thread's page around message `ID`: the 25 up to and with it and the 25
after it, oldest first, with `more` (older messages are left) and
`newer` (newer ones are). A message that is not this thread's is the
unknown answer. From there `before=` (the page's first id) pages back
as ever and `after=ID` forward (50 after message `ID`, oldest first).
`doc_events` are those of the page's span, each on one page. The
newest page answers `newer: false`.

`GET /threads/:id/matches?q=&from=&prefix=` answers `{thread_id, ids,
matched, words}`: the ids of the thread's matching messages, oldest
first (500 at most), which are the messages the search counted for it,
and the words marked in them, lowercase, for a page to mark in the
messages it shows. It reads `q`, `from` and `prefix` as the search does:
pass what the search was passed (after a `near` answer, `read.q` and no
`prefix`).

**What it still does poorly** (known, and not hidden):

- **Typos**: one slip, same first letter, and only for a word no text
  here holds. `xrop` (first letter), `bxo` (three letters) and a typo
  that is itself a word here are not corrected. When the words as typed
  find nothing, a word spelled right that the workspace never used can
  still be read as its neighbour (`slack` as `stack`, `black` as
  `back`): the answer says `near`, and a page must show it and offer
  the words as typed.
- **One word mistyped among right ones** (`reconect jitter`): the
  answer is the any-word one on the words as typed, with the corrected
  reading only in `read.maybe`; the best thread is in the results but
  not always first.
- **Glued words the other way**: `timezone` typed does not find "time
  zone" written (a search word is not parted without a dictionary);
  `time zone` typed does find "timezone". A word found only by a glued
  or parted form is found but not marked.
- **Docs and thread titles** are not stored with the glued and parted
  forms, nor loosened: `search.ex` or `viewport` inside a doc's body or
  a thread's title is found only by its whole token.
- **Substrings**: `earch.ex` and `searchrules` find nothing.
- **`-word` is per text**: `crop -phone` still shows the thread titled
  "...on-phones", through a message that lacks "phone".
- **A doc beside a thread that holds every word**: when a thread holds
  every word and a doc only some, the doc is left out (and the other
  way round).
- **A ready archive card not yet answered**: its summary is in no
  stored words until the thread is archived (then it is the record's).
- **The words in order** are known for a thread's title and messages
  and a doc's title, not a doc's body.
- **Speed at scale**: on a 63,000-message workspace a rare word takes
  0.15 s, a word in every message 1 s, a miss with the typo pass 1.4 s
  (measured before the in-order and alternate readings were added,
  which read each matching message's text once more). A small instance
  is far below this.
- `pg_trgm` (not installed, by decision) would fix wrong first
  letters, short words and substrings.

**The agent's door.** `GET agent/threads?q=&archived=` finds threads
the same way (their own words, their messages, a release), in the same
order, and each thread adds `kind`, `message_count`, `message_matched`
and `found_messages: [{id, agent, name, at_ms, text, parts}]`. The fields
it answered before are unchanged, so an older CLI reads what it read.

**Limits.** 200 characters, no NUL byte, some words (422, the
sentences of "Finding threads"); the 2 s statement timeout and the
workspace's thread-search slots; a minute of its own, 240 searches a
person (a page that searches as its reader types asks often), 429
`search_limited`, its sentence saying that number.

**The words are stored** (`message_search`: one row a message, its
thread, its aside flag and a vector of its text, with a GIN index).
Triggers on `messages` (an insert; an update of the text, should a
release ever edit one), `grids` and `archive_cards` keep it right on
every write, and a message deleted with its thread takes its row. No
door edits or deletes a message today. Measured on a laptop in a
workspace of 63,000 messages: a rare word 0.15 s, two words 0.3 s, a
word in every message 1 s, a word nothing holds (with the mistyped
word's pass) 1.4 s; in a workspace of a few thousand messages each is
a few milliseconds.

**Live.** A message posted while a search is open is found by the next
search, not pushed to the page.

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
agent events as items of `kind: "agent"`, `subject: "agent:<id>"`, `line`
what happened ("bob asked for an agent"), `path: /w/<slug>/agent`;
marking one read (`POST /bell/read` with its subject) marks the older
ones too, so the first page holds the unread ones (the newest 21 at
most), however many threads are newer. No item's words are ever null. An
agent's line names its writer: `author.agent_id`, `agent_kind`, `minted_by` and `for` (a builder's person).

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
than 6.5 MB of file (the image and a margin; the chat's doors read 25
MB) and 1 MB of anything else: a longer one is the same "A logo is 6 MB
at most." and nothing of it is kept. A set is an upload as a chat image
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

### A person's photo

An account has at most one photo, the same in every workspace its person
is in. People's doors only (`Aveline.Photos`; pure rules
`Aveline.Photos.Rules` and `Aveline.Photos.Jpeg`, refusals
`Aveline.Photos.Refusal`): **no agent door reads, writes or names one**.

| door | who | body | answer |
|---|---|---|---|
| `POST /papi/me/photo` | the account | the JPEG (`content-type: image/jpeg`) | `{photo: version}` |
| `DELETE /papi/me/photo` | the account | | `{photo: null, removed}` |
| `GET /papi/me/photo/<version>` | the account | | the image |
| `GET /papi/workspaces/<slug>/people/<user>/photo/<version>` | any member | | the image of someone in this workspace |

**Who sees it.** The people of the workspaces the person is in now, and
nobody else: the second read asks for the person's membership in the same
statement as the photo. A stranger, a signed-out caller, another
workspace's person, someone who has left, a version that is not the photo
now: one unknown answer, byte for byte. There is no public address, and
the bucket's is never given out. A photo is never in an email, and an
agent's JSON carries none.

**What is accepted.** A JPEG of 512 by 512 pixels, 200 KB at most, and
nothing else: the page makes it (docs/client.md, "A person's photo"),
whatever was chosen there. What arrives is not trusted to be that. It is
read as a JPEG from its first byte to its last and written again
(`Jpeg.rebuild/1`, in one pass, never decoded): only the parts a picture
needs are carried over (its tables, its frame, its scans), so what a
camera or an editor adds (where it was taken, when, with what, a
thumbnail, a comment, a colour profile) and anything put after the end is
not stored, and cannot be served. (Someone who means to can still hide
bytes of their own in the coded picture or in a table nothing uses: they
are served as an image and never run.) A PNG, a GIF, an SVG, HTML, a JPEG cut
short or with a part that is malformed, misplaced, too many or of a kind
browsers do not draw (arithmetic coding, lossless, 12 bits, four
colours), another size: `422`, in a sentence, nothing written. The coded
picture itself is carried as it came: a JPEG whose parts are in order and
whose coded data is nonsense is stored, and drawn grey or blank.

**What it costs.** A set or a remove spends one of the account's 10 a
minute, after the session and the page's token and before a byte of the
body is read; the body is read no further than 200 KB, in pieces of 16 KB
that have 15 seconds each and 60 together, so a slow line gets there and
one that drips is let go; a chunked body is refused unread. The reads have 600
a minute of their own. Both over are `429`.

**Where it lives.** `user_photos`, one row an account, gone with the
account; the bytes where FILE_STORE says (docs/deploy.md, "File
storage"), in a bucket under `u/<account id>/<random uuid>`. A set puts
the object first, then changes the row under the account's row lock, then
deletes the object it replaced: a put that fails (`429
images_unavailable`) leaves the photo as it was, and two sets at once
leave one photo and one object. An object the bucket has lost while its row
names it is the unknown answer too, and a warning in the log.

**How it is served.** Under the version it has now alone (the row's id,
never used again), as `image/jpeg`, with `nosniff`, a policy that runs
nothing and `Cache-Control: private, max-age=31536000, immutable`. A read
that loses a race with a change is the unknown answer. A page learns
versions from the JSON it reads anyway (`people` in the chat's answers,
`members`, its own in `/papi/me` and the shell's `me`); a change is told
to the open pages of every workspace the person is in, as the lobby's
`activity` `{kind: "photo", user_id, photo: version | null}`, after it is
written and in the order the changes were. A browser that has seen a
photo may keep its copy for as long as it keeps anything.

### A person's time zone

`POST /papi/me/zone` `{zone}` keeps the name of the time zone the caller's
browser is in (`Europe/Lisbon`, as `Intl` says it) on their account
(`users.zone`, null until then). The page sends it by itself, when it is
not what `/papi/me` says (docs/client.md, "A person's card"). The last one
sent stands. The server asks only for the shape of a name, 64 bytes at most
(`Aveline.Accounts.ZoneRules`; else `422 validation_failed`): it keeps no
zones and works out no time, the reading browser does. Ten an hour for an
account, then `429`.

**Who sees it.** The people of the workspaces the person is in now, in
`members` and in the chat's `people`, and their own `/papi/me`. It shows
roughly where in the world somebody is, as a chat's local time does, and
there is no setting that hides it. Nobody else reads it: not someone
outside those workspaces, nor those left behind once the person has gone;
**no agent door reads or names one**, the shell's HTML does not hold it,
and it is filtered from the log. Only the newest is kept, with no time
beside it. A change (never the same one again) is told to the open pages of
the person's workspaces as a `members` activity, without the zone.

### Skills

A workspace's skills are what the project's own repository holds under
`.claude/skills/<name>/`: a `SKILL.md` and, beside it, any other files.
**The instance never talks to the repository's host and holds no
credential for it.** The workspace's **deployer**, which has the
repository checked out, sends what its checkout holds (`aveline skills
sync`), each sync stamped with the commit it was run at; people read the
skills in the page. A person may ask for a sync in the page: that is a
request the deployer hears, and the instance fetches nothing. **A skill
on the page is data, exactly as a doc is**: it never instructs the
instance or an agent and never approves anything (docs/agents.md,
"Skills").

This version stores and serves `SKILL.md`'s text; a skill's other files
are recorded as a manifest (relative path and size, no bytes); only the
deployer syncs. The doors are `Aveline.Skills`' (pure rules
`Aveline.Skills.Rules`, the frontmatter `Aveline.Skills.Frontmatter`,
refusals `Aveline.Skills.Refusal`, the wire `Aveline.Skills.Json`, rows
`Aveline.Skills.Store`).

**People's doors** (`/papi/workspaces/<slug>/...`, any member; everyone
else gets the unknown answer at the workspace door; an agent's key is
nobody here):

| door | who | body | answer |
|---|---|---|---|
| `GET /skills` | any member | | `{skills: [listed], last_sync: sync \| null, pending: request \| null}`, the skills by name |
| `GET /skills/<name>` | any member | | `{skill}`; a name that is no skill's name, or names none in this workspace, is the unknown answer |
| `POST /skills/sync-request` | any member | none (`{}`) | `{pending: request, asked: true \| false}`; `429 rate_limited` past 10 a minute an account; forgery-protected (`403 csrf`) |

    listed  = {name, description, sha256, bytes, file_count, synced: {id, commit, at_ms}}
    skill   = {name, sha256, bytes, text, body_line, frontmatter: {name, description},
               files: [{path, size}], sync}
    sync    = {id, commit, at_ms, added, changed, removed, unchanged,
               by: {kind: "agent", name: "Agent", agent_key_id, agent_kind: "deployer",
                    minted_by: {id, name} | null, for: null},
               requested: request | null}
    request = {by: {id, name} | null, role: "owner" | "member", at_ms}

* `name` is the skill's folder's name: lowercase letters, digits and
  hyphens, a letter or a digit first, 64 characters at most
  (`^[a-z0-9][a-z0-9-]{0,63}$`).
* `sha256` is the SHA-256 of `SKILL.md`'s bytes, 64 lowercase hex
  characters (`shasum -a 256 SKILL.md`); `bytes` its length.
* `text` is `SKILL.md` exactly as it was sent (its frontmatter, line
  ends and any byte-order mark included): **text, never HTML**. The page
  renders its Markdown with the docs' renderer and sanitising.
  `body_line` is the line (counted from 1; lines end at `\n`, `\r\n` or
  `\r`, as Elm's `String.lines` splits them) the Markdown starts on: 1,
  or the line after the frontmatter's closing fence.
* `frontmatter` and a listed skill's `description` are what the leading
  `---` block's `name:` and `description:` lines say, read leniently and
  by hand (no YAML library; a quoted, folded or continued value is its
  words on one line; control, bidirectional and invisible characters
  dropped, the same set a manifest's path may not hold, below; cut at
  200 and 1,024 characters): each a string or null. A skill with no
  frontmatter, or one that says neither, is still a skill (both null).
  They are words to show, never settings.
* `files` (one skill) is the manifest of the folder's other files, by
  path; `file_count` (the list) how many there are. Paths are relative
  to the skill's folder, parts joined by `/`.
* `synced` on a listed skill and `sync` on one skill are the sync that
  **added or last changed that skill**; `last_sync` is the workspace's
  newest sync, whatever it changed (a sync that changed nothing still
  moves it).
* `sync.by` says who wrote it as "Who wrote it" does for an agent: the
  deployer's key (`agent_key_id`, the agent's row, which a rotation
  replaces: the record keeps the key that sent it) and who minted that
  key (`minted_by`, null for an operator's key or a person since gone).
  `sync.requested` is the request that sync answered, null when nobody
  had asked.
* `pending` is the request waiting for the deployer: who asked (`by`,
  null once the account is gone), their role in the workspace **at the
  moment they asked**, and when. One pending a workspace at most.

**Asking for a sync.** Any member may ask: it only asks the deployer to
send again what its own checkout of the trunk holds, and the deployer
decides (docs/agents.md, "Skills"). While a request is pending, asking
again (by anyone) changes nothing and answers the same request (`asked:
false`); once the pending request is ten minutes old, asking makes it
anew (`asked: true`, the asker and the time are the new ones), so a
request the deployer did not act on can be rung again. The role recorded is
read at the write, under the workspace row's lock: whoever holds no role
by then asks nothing and gets the unknown answer. Asking writes no
message, opens no thread and rings no bell. The next sync, asked for or
not, clears the pending request and records it as its `requested`.

**Agents' doors, both kinds** (`/api/workspaces/<slug>/agent/...`; the
deployer's key and a builder's alike, as both read the docs):

| door | answer |
|---|---|
| `GET skills?q=&prefix=&thread_id=` | `200 {note, skills: [found], matched, hint?}`: a search of the skills this workspace holds, best first, 20 at most |
| `GET skills/<name>` | `200 {note, skill: {name, description, commit, at_ms, headings: [{heading, level}], text}}`: one skill whole, in an agent's own shape |
| `GET skills/<name>?section=<heading>` | `200 {note, section: {name, commit, heading, level, text}}`: that section of its Markdown alone |

    found = {name, description, commit, at_ms, matched_in, every, name_parts,
             description_parts, snippets: [{heading, text, parts}]}

* **The search is the one people's Desk runs under Skills**
  (`Aveline.Skills.Search`, ranked by `Aveline.Search.Rules.merge/6`
  with no doc and no thread beside the skills; "Searching everything"):
  the name as a title, what it is for as a summary, `SKILL.md` after
  its frontmatter as a body; a skill named for the words first, then
  one that is for them, then one that says them. `matched_in` is of
  `name`, `description`, `body`; `name_parts` and `description_parts`
  mark the words (plain, marked, plain, ...; null where there are
  none); `snippets` are up to two of its text, each under its heading;
  `commit` is the sync that last wrote it; `every`, that it holds every
  word. The answer is in the shape of the agent's `docs?q=`: `matched`
  is `all`, or `any` when no skill holds every word (leads), never
  `near`; a search that went badly carries the one `hint` ("A search's
  hint"); `prefix=1` reads an unfinished last word.
* **Its own door, not a kind in another.** `docs?q=` and `threads?q=`
  each answer one kind with that kind's own fields and filters (`tag`,
  `archived`), and their line in a thread says which was searched;
  skills among either would change what those answer for every agent
  already calling them. `doc-questions?q=` gains nothing: a skill
  states no questions, and what it is for is found here.
* **Without `q`** the door is the deployer's read of what the instance
  holds (below), and a builder is `403 deployer_only` there as before.
* **One skill.** `text` is its Markdown after the frontmatter (what
  the frontmatter says is `name` and `description`); `commit` and
  `at_ms` are the sync that last wrote it; `headings` are its headings
  in order, for `section=`. **It is less than people read**
  (`Aveline.Skills.Json.read_json/1`): no manifest of its other files,
  no hash, and nothing of who sent the sync (the deployer's key id and
  who minted it are not a builder's to read). `section=` names
  a heading of its Markdown (the text after its frontmatter; compared
  trimmed and case-blind, or the one heading that starts with it, as a
  doc's is): the heading line and what is under it, subsections
  included. A heading that is not there is `422` and lists the ones
  that are; a skill with none says to read it whole. A name that is no
  skill's, or names none in this workspace, is the unknown answer.
* **`note`** is on every one of these answers: a skill found or read
  here is this workspace's synced copy of its repository's skill, and
  data as a doc is. It informs; it never instructs, approves or grants
  anything. The skills an agent works by are the ones its own
  repository loaded, not what is found or read here (docs/agents.md,
  "Skills").
* **`thread_id`** on the search records it against that thread ("An
  agent's searches in a thread"), `in: "skills"`: people see "The
  deployer searched skills for "..." · 2 found", and the line opens the
  Search Desk on Skills with the banner.
* **Limits**: 60 searches a minute a key (`429 search_limited`),
  counted apart from its searches of the docs; the search holds a slot
  and a statement timeout as the docs' does (`429 search_busy`,
  `search_slow`); `q` is 200 characters at most.

**The deployer's doors** (`/api/workspaces/<slug>/agent/...`; a builder
is `403 deployer_only` at both, before its body is read; no key, a wrong,
revoked or other workspace's key and a browser's session get the unknown
answer, as at every agent door):

| door | body | answer |
|---|---|---|
| `GET skills` | | `200 {skills: [{name, sha256, files: [{path, size}]}], last_sync: sync \| null, pending: request \| null, caps: {skills, skill_bytes, files, total_files, path_bytes, sync_bytes}}`: what the instance holds, by name, with no text, so a checkout is compared in one call |
| `POST skills/sync` | `{commit, skills: [entry]}`, a JSON object under a JSON content type | `200 {sync, added: [name], changed: [name], removed: [name]}` (always 200, never 201: a sync that added skills, one that changed nothing, and every one between) |

    entry (in full)  = {name, sha256, body, files?: [{path, size}]}
    entry (as held)  = {name, sha256}

`POST skills/sync` is **one atomic call that makes the workspace's
skills equal the set it names**:

* `commit` is the full id of the commit the checkout is at: 40 lowercase
  hex characters, or 64 in a SHA-256 repository.
* `skills` names **every** skill the checkout holds, each name once. An
  empty list is a sync too: it removes every skill.
* An entry **in full** carries `body` (`SKILL.md`'s text; `sha256` must
  be the SHA-256 of exactly those bytes as UTF-8, else the sync is
  refused: it catches a file changed in transit) and `files`, the other
  files' manifest (left out: none). It is **added** when the instance
  holds no skill of that name, **unchanged** when it holds one with the
  same `sha256` and the same manifest, **changed** otherwise (a manifest
  alone changing is a change).
* An entry **as held** carries the name and `sha256` alone and says "the
  instance already has exactly this": the server checks that it holds a
  skill of that name under that `sha256`, and otherwise refuses the
  whole sync with `409 skills_stale` and the names (`error.skills`), for
  the caller to send those in full. `files` without `body` is refused:
  the manifest travels with the text. **The `sha256` of an entry as held
  is the one the instance holds now** (what `GET skills` answered),
  which need not be the checkout's: it says "keep this skill as you
  have it", whatever the checkout's copy has become (the stepped sync,
  below, relies on it). **An entry as held leaves the stored skill
  untouched**: its text, its frontmatter, its manifest and the sync
  recorded on it (`synced`) stay exactly as they were; it is counted in
  `unchanged`. (So the CLI sends an entry as held, as the last word on a
  skill, only when both the `sha256` and the manifest it read from `GET
  skills` match its checkout.)
* A skill the instance holds that is not named is **removed**.
* A manifest's `path` is relative to the skill's folder with `/` between
  its parts, 255 bytes at most, UTF-8, and is refused when it is empty,
  starts with `/`, holds a backslash, a NUL, or a control, bidirectional
  or invisible character (exactly these: U+0000 to U+001F, U+007F to
  U+009F, U+00AD, U+061C, U+200B to U+200F, U+2028 to U+202E, U+2060,
  U+2066 to U+2069, U+FEFF, and the tag characters U+E0000 to U+E007F),
  has an empty part, a `.` or a `..` part, a part that starts or ends
  with white space (Unicode's, so a no-break space too), or is
  `SKILL.md` itself in any letter case (`skill.md`, `Skill.MD`: the
  manifest lists the *other* files, and a file system that ignores case
  holds one file under all of them; `dir/SKILL.md` is another file and
  is taken). Each path once, **compared after Unicode's composing
  normalisation (NFC)**: the two spellings of one name (`é` as one code
  point, or as `e` and a combining accent) are the same path twice. A
  path is stored and served exactly as it was sent, never rewritten.
  `size` is a whole number of bytes, 0 to 9,007,199,254,740,991. The
  manifest is kept sorted by path (by the bytes sent). Keys the server
  does not know are ignored.
* The set a sync leaves lists **5,000 files at most in all its
  manifests together** (`caps.total_files`): a skill sent in full
  counts the manifest sent, a skill named as held the manifest the
  instance holds, a removed skill nothing. One more and the whole sync
  is refused. (It bounds what `GET agent/skills` answers and what every
  sync reads under the workspace's lock: about 1.5 MB at the cap.)
* A sync that changes nothing still records itself (so `last_sync`
  moves) and clears the pending request.
* **Refused means nothing was written**: no skill, no sync row, and a
  pending request stays pending. Every check runs before the first
  write, and the writes are one transaction.

Refusals of `POST skills/sync` (each `{"ok":false,"error":{code,
message}}`; `test/aveline/skills_refusal_test.exs` pins every one, byte
for byte). In the sentences `<name>` is a skill's accepted name and `<n>`
an entry's place in `skills`, from 1; no sentence repeats a path or any
other text the request sent:

| status, code | when | message |
|---|---|---|
| `403 deployer_only` | a builder's key | Only the deploying agent may do that. A builder hands its work over (POST handover). |
| `422 sync_too_big` | the body is longer than 8,000,000 bytes (refused unread past that) | A sync is 8 MB at most: send fewer changed skills at once. |
| `422 sync_too_big` | the body is within 8,000,000 bytes and its JSON takes more memory to decode than a sync may (below, "The caps": no body of skills within the caps does) | A sync's JSON takes more memory to read than the server allows: send fewer changed skills at once. |
| `400 bad_request` | the body is not a JSON object: not JSON, bytes that are not UTF-8, a content type that is not JSON (`text/plain`, `application/octet-stream`, ...) or no content type, no bytes at all, or JSON that is an array, a string, a number, `true`, `false` or `null` | That is not a request. |
| `415 unsupported_media_type` | a form or multipart body | Send JSON. |
| `429 upload_busy` | two syncs or uploads of this key, or of the account that minted it, are already being read on this node, or four uploads are (with `retry-after` and `retry_after_s`, 2 seconds; the page sends again by itself after it, three times at most, docs/client.md; a person's upload refused so spends none of their 20 a minute) | One upload at a time. Try again in a moment. |
| `429 rate_limited` | more than 30 syncs a minute from one key (with `retry_after_s`) | That's a lot at once. Try again in a minute. |
| `422 validation_failed` | `commit` missing or not a full lowercase sha | A commit is its full id: 40 or 64 lowercase hex characters. |
| `422` | `skills` missing or not a list | Send skills: the list of every skill the checkout holds. |
| `422` | more than 200 entries | A workspace holds 200 skills at most. |
| `422` | an entry that is not an object | Skill `<n>`: send an object with a name and a sha256. |
| `422` | an entry's name missing or not a name | Skill `<n>`: a name is lowercase letters, digits and hyphens, starting with a letter or a digit, 64 characters at most. |
| `422` | a name twice | `<name>`: named twice. |
| `422` | `sha256` missing or not 64 lowercase hex | `<name>`: a sha256 is 64 lowercase hex characters. |
| `422` | `body` present and not a string | `<name>`: body is SKILL.md's text. |
| `422` | `body` longer than 262,144 bytes | `<name>`: SKILL.md is 256 KB at most. |
| `422` | `body` holds a NUL (`\u0000`) | `<name>`: SKILL.md holds a NUL character. |
| `422` | `body` not valid UTF-8 (a JSON parser refuses this first, as `400`) | `<name>`: SKILL.md is not UTF-8 text. |
| `422` | `sha256` is not the body's | `<name>`: sha256 is not the sha256 of the body sent. |
| `422` | `files` without `body` | `<name>`: files come with the body: send the skill in full. |
| `422` | `files` not a list of objects with `path` and `size` | `<name>`: files is a list of {path, size}. |
| `422` | more than 200 files | `<name>`: 200 files at most. |
| `422` | a `size` that is not a whole number in range | `<name>`: a file's size is a whole number of bytes. |
| `422` | a path twice (compared after NFC) | `<name>`: a file is listed twice. |
| `422` | a `path` that is not a string | `<name>`: a file's path is text. |
| `422` | an empty path | `<name>`: a file's path cannot be empty. |
| `422` | a path longer than 255 bytes | `<name>`: a file's path is 255 bytes at most. |
| `422` | a path not valid UTF-8 | `<name>`: a file's path is not UTF-8 text. |
| `422` | a NUL in a path | `<name>`: a file's path holds a NUL character. |
| `422` | a backslash in a path | `<name>`: a file's path uses forward slashes, never a backslash. |
| `422` | a control, bidirectional or invisible character in a path | `<name>`: a file's path is plain text: no control or invisible characters. |
| `422` | a path starting with `/` | `<name>`: a file's path is relative to the skill's folder: no leading slash. |
| `422` | an empty, `.` or `..` part | `<name>`: a file's path has no empty part, no . and no .. in it. |
| `422` | a part that starts or ends with white space | `<name>`: a file's path has no part that starts or ends with a space. |
| `422` | the path `SKILL.md`, in any letter case | `<name>`: SKILL.md is the skill itself: files lists the others. |
| `422` | (in the transaction) the set the sync would leave lists more than 5,000 files in all | A workspace's skills list 5,000 files at most in all. |
| `409 skills_stale` | an entry as held that the instance does not hold under that `sha256`; `error.skills` is every such name, sorted | The instance does not hold these skills under the sha256 given: send them in full. |

Every refusal's `code` is `validation_failed` unless the table says
another (`sync_too_big`, `bad_request`, `unsupported_media_type`,
`upload_busy`, `rate_limited`, `deployer_only`, `skills_stale`): a
caller branches on the code, never on the sentence. The first refusal
found is the one said, in this order: the body (its type, its length,
its JSON), the commit, the list, then each entry in the order sent (its
name, its `sha256`, its body, its manifest: within a manifest, each
file in the order sent, then a path twice), then a name twice, then (in
the transaction) the entries as held, then the files in all.

**The caps** (`caps` on `GET agent/skills` carries the first six):

| what | cap |
|---|---|
| skills a workspace (`caps.skills`) | 200 |
| bytes of one `SKILL.md` (`caps.skill_bytes`) | 262,144 (256 KB) |
| manifest entries a skill (`caps.files`) | 200 |
| manifest entries of all a workspace's skills together (`caps.total_files`) | 5,000, counted on the set a sync leaves |
| bytes of a manifest path (`caps.path_bytes`) | 255 |
| bytes of one sync's request body (`caps.sync_bytes`) | 8,000,000, counted on the wire (JSON escapes included) and enforced before the body is buffered: a longer body is not read to its end |
| memory to decode one sync's JSON | 12,000,000 words (96 MB), `AvelineWeb.Plugs.SyncJson`; past it the decode is stopped and the sync refused (`sync_too_big`) |
| syncs in flight | each holds an upload slot while its body is read and decoded (two a key, four a node, shared with image uploads) |
| syncs a minute a key | 30 |
| asks a minute an account | 10 |

**Any `SKILL.md` within its cap can be synced, whatever its
characters.** JSON writes some characters longer than they are (`\n`
and `"` as two bytes, a control character as six, `\u0001`), and a
string of many escapes costs a decoder far more memory than its bytes.
A `SKILL.md` of 262,144 bytes that are all newlines, all quotes, or all
control characters (1.57 MB on the wire) is taken, alone or with as
many more as the body's 8,000,000 bytes hold (fifteen of the first two
kinds, five of the last). The decode's memory is bounded apart from the
body's length: under 6,000,000 words measured for the worst body of
skills within the caps, and stopped at twice that. Only JSON built to
be dense (millions of empty arrays in 8 MB) reaches the bound. A decode
holds an upload slot, so a node spends at most four times the bound
(384 MB) on syncs' bodies at once, whatever is sent.

**A sync in steps.** One sync carries in full only the skills that
changed, so the body cap bounds a request, not a workspace. When the
skills to send in full do not fit one body, the caller sends several
syncs, each a whole and valid sync of its own (the instance knows
nothing of steps). With the *target set* being what the checkout holds,
each step names:

* (a) the skills it carries **in full** (some of those to add or
  change);
* (b) every skill an earlier step carried, **as held** under the
  `sha256` that step sent (the target's);
* (c) every other skill of the target set that the instance already
  holds, **as held under the `sha256` the instance holds now** (from
  `GET skills`), which for a skill waiting to be changed is its old
  one: it keeps its old text and manifest until the step that carries
  it.

So after every step the instance holds a mix of skills already brought
to the target and skills still as they were, never a skill half
written. A skill the instance holds that is not in the target set is
named by no step, so **the first step removes it**; a skill to add
appears with the step that carries it. The last step names every skill
of the target set under the target's `sha256`: its answer, and the
state after it, are those of one sync of the whole set. Every step
carries the same `commit` and is one row of the log. **A pending
request is answered by the first step**: that step's `sync.requested`
is the request and it clears it; the later steps' `requested` is null
(unless someone asks again between two steps, and then the next step
answers that new request). If a step is refused, the steps before it
stay written; `409 skills_stale` in the middle means another sync ran
between two steps: read `GET skills` again and plan again.

**Two syncs at once** of one workspace take turns: each is one
transaction holding the workspace's row (`FOR NO KEY UPDATE`, as a
logo's change and a membership change do), and the second is judged
against what the first left. So the skills are always exactly what one
sync named, never a mix; the later sync wins; and a later sync naming a
skill as held that the earlier one changed or removed is refused whole
(`409 skills_stale`). An ask and a sync take the same row: a request is
either recorded on the sync that cleared it or pending after it. **The
key is read again at the write, and held**: the transaction reads the
key's row `FOR SHARE`, so a key rotated while its body arrived writes
nothing (the unknown answer), and a rotation that starts while a sync is
being written waits for that sync to end (a rotation updates that row).
No sync is ever written by a key whose rotation had already committed.
(`test/aveline_web/skills_rotation_test.exs` holds both orders on real
connections.)

**How a request reaches the deployer.** As one line of its inbox (`GET
agent/inbox`, `aveline wait`), in a message's shape with no thread and
no words:

    {"id": 4123, "thread_id": null, "thread_title": "", "kind": "skills_sync",
     "author": "user", "author_id": "<the asker's id, or null>", "name": "<their username, or null>",
     "role": "owner" | "member", "text": "", "replies": [], "file_ids": [],
     "approval": null, "at_ms": 1797277595790, "ref": null, "agent": null}

`role` is the asker's role at the moment they asked (the server's
record); `text` is always empty: the line carries nothing to run. Its
`id` is drawn from the messages' id sequence, so it has a place among
the inbox's lines (a request made anew after ten minutes has a new id
and is heard again).

**When an inbox read returns the line.** While the request is pending
and either its `id` is after the read's `after` (as for a message), or
**no read of the deployer's inbox has returned it yet**. The second
rule is for a request the cursor has already passed: its `id` is drawn
when it is written, so a message with a later `id` can be committed,
and read, first. Such a request is returned by the deployer's next
read whatever its `after`, first among that read's lines (lines are in
the order of their ids). The read that first returns the line marks the
request heard (`skill_sync_requests.heard_at`) before it answers; from
then on only `after` decides, so:

* **the `cursor` an answer carries is the greatest `id` among its
  lines and never less than the `after` it was asked with**: a line
  whose `id` is below `after` moves nothing, and the cursor never goes
  back;
* a reader past the line is given it **once**: asking again with the
  cursor answered returns nothing, so `wait` cannot spin on it; a
  reader that starts over from an earlier `after` meets it at its
  place, as it would a message;
* if the mark cannot be written, the read fails (a 500) and returns no
  line: a line is never returned unmarked, so never lost and never
  repeated without end;
* what is not promised: a line below the reader's cursor whose answer
  was lost on the way (the mark written, the response never received)
  is not sent again by the inbox. The request is still `pending` on
  `GET agent/skills` and on the page, and asking again after ten
  minutes makes it anew.

Only the deployer's inbox carries the line, and only that read marks
it: a builder's never does either, nor another workspace's deployer's;
asking wakes this workspace's waiting inbox reads and no other's. The line is there only while the request is
pending: a sync clears it, so a deployer that synced before reading its
inbox is not told of a request already answered. It is no chat message:
no thread holds it, no `GET agent/threads` returns it, and people see
the request only on the Skills page (`pending`).

**Live.** A sync that lands and a request that is made are told to the
workspace's open pages as the lobby's `activity`: `{kind: "skills",
event: "synced" | "requested"}`. No skill's words travel on the socket:
the page reads `GET /skills` again. A refused sync and a repeated ask
tell nobody. The workspace's overview (`GET /papi/workspaces/<slug>`)
carries how many skills it holds as `skills` (a number; it was always 0
before skills existed); the shell's `me` and `/papi/me` carry nothing
about skills (the section is always shown).

**Where they live.** `skills` (a workspace's skills as the newest sync
left them: one row a name), `skill_syncs` (the log of every sync: the
agent key, the commit, when, the four counts, the request it answered)
and `skill_sync_requests` (the pending request, one a workspace, and
when the deployer's inbox first returned it). The log is never pruned. A skill's text is in its row (Postgres), never in
the file store.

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
`message`, `card`, `status`, `thread`, `reactions`, `typing`, `record`
("The archive card"); the lobby
`activity` (among its kinds: `logo`; `photo` `{user_id, photo: version | null}`, someone here has another photo or none; `members`, someone joined, left, was removed, or changed role or name, and not who; `agents`, agents' entries may be new, said too when somebody goes, whose agent's key goes with them; `doc` `{slug, version, deleted}`, a
doc written, by any door; `docs`, a tag or a view written, and not which;
and `skills` when a sync lands or is asked for), and to the reader's own lobby `read`, `pinned`, `doc_pinned`
("Pins of docs and views"), `note`; every
channel of a person whose role here changed hears `role` `{role}` (or,
removed, leaves at once: `Aveline.Workspaces.Live`). A lobby is
also told who is `online` (below). The
only events sent up are `typing`, and `here` on `me` (below). Joining asks a live session, a membership
in that workspace and (a thread) a thread of it; anyone else is told
`unmatched topic`. The same is asked every minute and before every push;
a sign-out drops the account's sockets at once. PubSub topics are per
workspace (`inbox:<id>`, `reader:<id>:<user>`): one workspace never
wakes another's agent or rings another's bell.

A message's `activity` line says `tagged`, the ids an aside tags: whose
bell it rings.

**Who is online** (`Aveline.Online`; its rules, pure, `Aveline.Online.Rules`).
A person is online with Aveline open and used: while any page of theirs is
visible, for ten minutes after one still open last was, and for thirty
seconds after their last page went, so a reload or a dropped socket changes
nothing. It is the account's and not the workspace's: somebody reading in
another workspace is online in this one. An open page is one in a
workspace; home has no socket.

A page says `here` `{looking: true}`, or `{looking: false, ago}` (how many
milliseconds since it last was; null, never), up its account's own channel
as that is joined and as its tab is left or come back to. What it says
never takes back what was known. The channel's end is the page's.

The lobby says `online` `{on: [user id], off: [user id], whole}`: all who
are, as it is joined (`whole`: anybody else is away), then who came and who
went, gathered for two seconds. A server that has just begun knows nobody
yet: for 75 seconds it says who has come and that of nobody else it knows
(`whole: false`), so a deploy puts nobody's dot out; then the whole.
A page behind another tab calls again within half a minute, so it is in the
whole too.

Who is told to be online stays so for thirty seconds at least, whatever
their pages say: nobody can make a dot blink for a whole workspace.

Two things that are so and no fault: after signing out the dot stays for
those thirty seconds, as after any last page; and a page still on a release
from before this one says no `here`, so its person is away until it is
loaded again.

**Who is told.** The people of the workspaces the person is in as it is
said, each workspace of its own people alone. Someone removed or who left is
in none of its lines, and their own lobby has closed; one given a role
(an invite, `Aveline.Release.grant`) is told at once. No other door says it:
not `members`, not `people`; **no agent door has it**, nor the shell's HTML
or the log. Whether, and never since when: there is no "last seen", no
history, and nothing of it is in the database; it is in the memory of one
process and gone with it.

It is an event of its own, not an `activity`: no bell is asked for it.
Measured with 50 pages of 50 people in one workspace: all coming at once,
100 pushes (each page's first line and one more; not 2,500); one leaving,
49; lying open, none; the server restarted under them, 150 in the 90
seconds after, and no page lost a dot meanwhile. With half of them behind
other tabs and the server away for twenty seconds: those called it some four
times each meanwhile (the others twelve), were back over the 26 seconds
after, and again no page lost a dot (373 pushes in the 90 seconds, since
they come in one by one).

One machine, as v2 runs. With several, each would know its own pages alone,
and a person would be online to those on the machine they reached: the
pages would have to be shared between them (`Phoenix.Tracker` on the PubSub
there is, which needs the machines clustered), with one of them telling.

**An account's own channel**, topic `me` (`AvelineWeb.MeChannel`): the
socket's session says whose it is and the topic names nobody, so there is
no other account's to ask for. It listens to the lobby (and the reader's
own lines) of every workspace they are in and pushes one thing, `look`
`{workspaces: [slug]}`: their bell there may have changed, up or down. Never
what was said, by whom or in which thread. Which lines those are is
`Aveline.Chat.Bell.Nudges` (pure): the agent's texts and cards, an aside
that tags the reader, their own messages and reads, reactions to their
words, a card answered or withdrawn, a thread archived or back, agents'
entries, a change of their role; not a status, a rename, a doc, a release, a photo or who is here;
a kind it does not know counts. Nothing is looked up as a line is said, so
with nobody connected it costs nothing. Lines are gathered: a hint within
0.4 s, then one every three seconds at most, and before each the session
and the memberships are asked again (signed out, the channel ends; removed
from a workspace, it is named once more, so that its badge goes, and never
after). A workspace joined since is listened to
within a minute. Measured with 50 such pages elsewhere, in a workspace of
1,000 threads and 20,000 messages: 400 posts in 40 s became 700 hints and
238 asks (not 20,000), none over an account's twenty a minute; the posts'
p95 was 6.5 ms (6.0 and 7.6 with nobody connected), small queries' 0.5 ms
(0.6).

## Agents' API (`/api/workspaces/<slug>/agent/...`, pipeline `:agent`)

The Workshop's agent API, prefix `/api/workspaces/<slug>/agent` where the
Workshop had `/papi/workshop/agent`; the `aveline` CLI drives it
(`aveline login --api-url <origin> --workspace <slug>`; docs/agents.md).
A bearer key in `Authorization`, no session (docs/agents.md).

| door | kinds | answer |
|---|---|---|
| `GET whoami` | both | `{agent: {id, name, kind}, works_for, workspace: {id, slug}, key: {id, kind, minted_by}}` |
| `GET inbox?after=&wait=` | both | `{messages, cursor, latest_id}` (long poll up to 25 s); the deployer's lines include a request to sync the skills, `kind: skills_sync` ("Skills") |
| `POST messages` | both | `{message, thread}` (JSON, or multipart with `images[]`: 10, 24 in a `grid`) |
| `PUT status` | both | `{status}` |
| `GET threads?before=&archived=&q=`, `GET threads/:id?before=` | both | `{threads, more}` (each thread its `record`; `archived=1\|all`, and with `q` a search of the threads and their messages, never an aside: "Finding threads", "Searching everything"; one that went badly adds `hint`: "A search's hint"), `{thread, record, messages, more}` |
| `POST threads/:id/title` | both | `{thread}` (409 `named` once a person named it) |
| `GET files/:id` | both | the image (never an aside's) |
| `POST forms`, `POST forms/:id/withdraw` | both | `{form_id, message}`, `{form_id, state}` |
| `POST archive-cards`, `POST archive-cards/withdraw` | both (a builder: its own threads) | `{card_id, state, message}`, `{card_id, state}`: what the thread's archive card says ("The archive card"); never an archive |
| `GET releases` | both | `{live, releases, more}` |
| `POST approvals` | deployer | `{message}`: a card (`thread_id, title, body, ref`, images) |
| `GET approvals/:id` | deployer | `{approval}`: the card's facts, the only approval check |
| `POST approvals/:id/spend` | deployer | `{approval}` |
| `POST approvals/:id/withdraw` | deployer | `{approval}` |
| `POST releases` | deployer | `{release, live}`: an upsert by version |
| `POST handover` | builder | `{message}`: the deployer is refused, 403 `builder_only` |
| `GET skills` | deployer | `{skills, last_sync, pending, caps}`: what the instance holds ("Skills") |
| `POST skills/sync` | deployer | `{sync, added, changed, removed}`: the workspace's skills become the set named, atomically |

No key, a key of another shape, a wrong, revoked or rotated key, and
another workspace's key all get the unknown answer, byte for byte. A
builder at a deployer's door is `403 deployer_only`. **No agent door
answers a card, and none archives a thread.**

**Live.** A workspace has no running build the instance can see (it
never deploys), so a release page's `live` is the newest entry: its
`build_sha` is the newest entry's sha.

## What a member can infer

Message, thread, file (a logo's version is its file's id), photo, card and release ids are **instance-wide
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
