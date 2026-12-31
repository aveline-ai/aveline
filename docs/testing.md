# Testing

## The suites

`bin/check` runs them in order and stops at the first failure:

1. `mix compile --warnings-as-errors` (test env), `mix format
   --check-formatted`, `bin/test-lint`;
2. Elm: `elm-format --validate`, `elm make`, `elm-test` (`assets/tests`);
3. the asset build (`mix assets.build`: Tailwind, esbuild with Elm);
4. `mix test` (without `@tag :slow`).

The scripts are parsed (`bash -n`) and, where shellcheck is installed,
linted with it (it is not a dependency: without it bin/check says so).
The scripts' own tests (`test/tooling`, tagged `tooling`) run when the
diff touches `bin/`, `playwright/` or them, and always under `--all`.

`bin/check --changed` runs only the parts your diff touches (against
`origin/<trunk>` and the working tree; the trunk is named in
`bin/lib/trunk`). `bin/check --all` adds the slow tests, the scripts' own
tests, `bin/check-prod-release` (builds the release; no test support, no
LiveView, no dev routes; runs its own code) and the advisory audits (`mix
hex.audit`, with each ignored advisory's reason in mix.exs; `npm audit` of
what ships). `bin/check --browser` is `--all` and then the browser smokes
(below): the full gate's suite. `bin/check --smokes` runs the smokes alone.

## What the Elixir tests hold

- `test/aveline/*_rules_test.exs`, `signup_mode_test.exs`: the pure
  modules, table-driven over their state spaces (every allowance x
  account x mode for a start, every account x mode x create for a redeem,
  every code verdict).
- `test/aveline/guards_test.exs`: no LiveView, no Gleam; every module
  marked pure reaches for no IO or hidden input (an AST walk, itself
  tested); every rules module is marked; every public function has a
  `@spec`; every struct has `@enforce_keys`.
- `test/aveline_web/auth_api_test.exs`, `sessions_test.exs`,
  `signup_mode_api_test.exs`, `operator_link_test.exs`: every rule of
  docs/identity.md through the routes (ermwut's auth tests, translated).
- `test/aveline_web/workspaces_api_test.exs`: creation and roles, and the
  unknown answer's byte-equality for pages and JSON.
- `test/aveline_web/dev_routes_test.exs`: the dev routes are compiled out.
- `test/aveline_web/design_tokens_test.exs`, `envelope_test.exs`.
- `test/aveline/cards_rules_test.exs`: the card state machine, every card
  (state x spent x recorded role) x every action x every caller kind
  against the product's rules written out as a table; the verdicts' exit
  codes; the script's reading of the server's facts.
- `test/aveline/chat_rules_test.exs`, `releases_rules_test.exs`: the
  chat's pure rules (ported from the Workshop's rules tests).
- `test/aveline_web/chat/sequence_test.exs`: the whole loop in one
  workspace through the doors.
- `test/aveline_web/agent_skills_search_test.exs`: an agent's search of
  the skills and its read of one (docs/api.md, "Skills"): the answer's
  shape and note, a builder's key as the deployer's, the Desk's order
  under Skills word for word, the hint, another workspace's skills
  never found, the minute's limit counted apart from the docs', the
  door without `q` still the deployer's; one skill whole and by
  section, the headings listed when one is not there; with
  `thread_id`, the line (`in: "skills"`), a builder in a thread it
  only reads (`recorded: false`), a thread that is not there. The
  quality cases 44 and 45 (`search_quality_test.exs`) hold its order
  to the Desk's.
- `test/aveline/skills_rules_test.exs`, `skills_frontmatter_test.exs`,
  `skills_refusal_test.exs`, `skills_migration_test.exs`,
  `test/aveline_web/skills_test.exs` and
  `test/aveline_web/skills_rotation_test.exs`: the skills (docs/api.md, "Skills"):
  names, commits, paths and the sync's plan as tables; the frontmatter's
  lenient reading on odd input; every refusal's bytes; every caller at
  every door; a refused sync writes nothing; the body's cap on a real
  request; the request in the deployer's inbox and nobody else's, a
  request the cursor had passed included; a SKILL.md at its cap of
  every byte JSON escapes; a sync and a key's rotation at one moment,
  on real connections (unboxed: the sandbox's one transaction never
  waits on a lock), each held in place by a lock the test holds and
  checked in `pg_stat_activity`, its rows removed after.
- `test/aveline/zone_rules_test.exs`, `test/aveline_web/zone_test.exs`: a
  person's time zone: its shape; who is told it and who is not (an
  outsider, who left, an agent, the HTML, the log); its hour; told once.
  `test/aveline_web/person_component_test.exs` reads the client's source: a
  person is drawn by `Ui.Person` alone.
- `test/aveline/online_rules_test.exs` (with a clock it is given: looked at,
  left, idle, two tabs, gone and back, a server just begun),
  `test/aveline_web/chat/online_test.exs` (through the channels: who hears
  it and who does not, an agent's doors, the log, no bell).
- `test/aveline_web/body_limits_test.exs`: how long a body each kind of
  door reads, at its edges, through the real parsers (JSON at the length
  and one byte more, a doc of 100,000 escaped characters, a multipart's
  fields and its files, a logo, the endpoint's own parser), and the 413
  each longer one is told, byte for byte, with `connection: close`.
  `test/aveline_web/body_end_test.exs`: on a real connection (the
  server's own HTTP/1, on a port of the test's), every way a request with
  a body is refused, and the request after it on the same connection:
  answered, or the refusal said close and the server did; a body several
  times the length still told its sentence; one past what is read away,
  one that stops coming, one that drips, one that never ends, one
  without its length; a photo too big (read by hand,
  `AvelineWeb.SmallBody`); and every POST, PUT, PATCH and DELETE address
  in the router, as nobody, a session and an agent, with seven bodies:
  none keeps its caller waiting a second, and none is answered 500.
  `test/aveline_web/slow_body_test.exs`: on the same real connection, a
  doc at 5, 20 and 50 KB a second, a picture of 2 MB at 100 KB a second
  and one of 150 KB at 6, all read; and senders that stop half way (a
  doc, a sign-in, a logo, a photo): told so in the envelope after 15
  seconds, closed, and nothing in the log. One test, all at once: 25 s.
  Then the clock on the whole (its minute made 3 s): senders that keep
  every piece alive and are too slow over all, cut with the 408 and the
  slot given back; and one account with two uploads held and a key it
  minted refused a third, while another account's upload is answered.
  A body with no length in chunks of a byte, at five doors: each ended
  at the clock, no slot left held, nothing logged, and each request
  reached its 408 (so the watch found the server's socket: the check a
  Bandit or Thousand Island upgrade must pass); a body that ends as the
  watch cuts in, swept a millisecond at a time: every answer on a good
  connection or saying close; over HTTP/2 (curl) the same drip, and a
  body with its length too slow over all: the 408; a head that declares
  more than its door reads: refused at once.
  `test/aveline_web/body_clock_test.exs`: the clock itself, on an
  adapter of the test's, and a read that never comes back: its process
  ended at the clock, and the upload slot it held given back.
- `test/aveline/photos_jpeg_test.exs`, `photos_rules_test.exs`,
  `test/aveline_web/photo_test.exs`, `photo_race_test.exs` and
  `small_body_test.exs`: a person's
  photo (docs/api.md): the JPEG rebuilt, on files made part by part
  (`Aveline.Jpegs`) and on broken ones drawn at random, its work growing
  with its length and no faster; every caller at every door; the bucket
  as the main store (a put that fails, the old object gone, a read that
  races a change, the mover both ways, the sweep, the doctor, an account
  deleted) and the database; two changes at one moment on real
  connections.
- `test/aveline_web/workshop/*_test.exs`: the Workshop's web, channel and
  store tests, ported onto workspace fixtures (`AvelineWeb.WorkshopCase`);
  each file's moduledoc says what was dropped and why.

## Tenancy

Every store function takes the workspace (`Aveline.Chat.Scope`) first and
every statement on a workspace table carries `workspace_id` (the stores
write `$W` where the scope's id goes). Four tests prove it, and grow with
every door:

1. **The door matrix** (`test/aveline_web/chat/door_matrix_test.exs`):
   every people's and agents' route under a workspace has a row, and the
   rows equal the router's routes (a new door without a row fails); its
   docs rows cross doc slugs, tags and views, and B's docs never appear in
   A's search, questions, lists, links, tags, views or mentions. Every
   row is tried by: signed out, an outsider, another workspace's owner and
   member, another workspace's deployer, a revoked key, no key, a key of a
   key's shape that names nothing, a signed-in browser at an agent door
   (all: the unknown answer, byte-equal); a member at an owner's door (the
   unknown answer); a builder at a deployer's door (403); and A's owner
   and A's deployer passing B's ids (the same answer as an id that names
   nothing: the unknown answer for an id in the path). A control row proves
   A's own callers pass every door, and nothing of B's moves.
2. **Sockets and wake-ups** (`test/aveline_web/chat/socket_test.exs`):
   only a member joins a workspace's topics; another workspace's events
   never reach its page; one workspace's messages never wake another's
   agent; a sign-out and a role taken end the channel.
3. **The SQL lint** (`test/aveline/sql_lint_test.exs`): every statement in
   `lib/` naming a workspace table says `workspace_id` (an allowlist with
   reasons; empty).
4. **The schema** (`test/aveline/schema_test.exs`): every table but the
   global ones has a non-null `workspace_id`, a unique key that holds it,
   and every foreign key between workspace tables is composite.
5. **Files under either store** (`test/aveline_web/files_test.exs`,
   `AvelineWeb.FilesTenancyTest`): a file of workspace A is never served
   through workspace B, to B's owner or B's deployer, whether its bytes
   are in its row or in the bucket.

A rule comes from what the product should do, not from the code.

## Test rules

- **No fixed sleep before an assertion** (`bin/test-lint`): poll the
  condition, bounded. Waiting to see that something has NOT happened says
  so with `lint-ok: <why>` on the line above.
- **A smoke measures only what is drawn and still**: a box through
  `stableBox(page, selector)` and a size like `scrollHeight` through
  `stableProp(page, selector, prop)` (`playwright/lib/browser.js`: on the
  page, not zero-sized, unchanged for three animation frames), never a bare
  `boundingBox()`, which is `null` for an element not yet laid out (right
  after a resize or a navigation) and failed the gate once.
- **A smoke that expects a live message waits for the join's answer**,
  not its sending: the server's `phx_reply` ok to the page's `phx_join`
  (test-chat's `joined`). A message written before that reaches the page
  by the page's re-read on join, not live.
- A test that waits real seconds on purpose is `@tag :slow`.
- Test helpers live in `test_support/` (`AvelineWeb.ConnCase`:
  `with_csrf/1`, `carry_on/1`, `start_sign_in/3`, `signed_in/2`,
  `with_signup/1`; `AvelineWeb.ChatCase`: accounts, workspaces, members,
  sessions, deployer keys and the chat's doors by workspace).

## File storage

File bytes live in the database or in an S3 bucket (docs/deploy.md, "File
storage"). The tests' bucket is `Aveline.FakeS3` (`test_support/`): a Plug
under Bandit on a port the system picks, path-style, objects in memory,
checking every request's SigV4 signature for real; `FakeS3.mode/2` makes
it fail, fail after n puts, stall, or answer wrong bytes. A test module
asks for it with `file_store: :s3` (a tag, or a parameter) under
`AvelineWeb.WorkshopCase` (not async: it sets the instance's setting).
`AvelineWeb.Workshop.ApiTest` runs every test under both stores
(`parameterize:`); `test/aveline_web/files_test.exs` holds the bucket's
own cases and the mover; `test/aveline/files_sig_v4_test.exs` checks the
signer against AWS's published test suite.

A smoke against the bucket, by hand: start a fake S3 in a shell of its
own (it prints the settings that point an instance at it), then run the
smokes with those settings in the environment:

    MIX_ENV=test mix run --no-start -e 'Aveline.FakeS3.serve_forever()'
    # FILE_STORE=s3 BUCKET_NAME=aveline-test AWS_ENDPOINT_URL_S3=http://127.0.0.1:<port> ... S3_ADDRESSING=path
    env <those settings> PORT=4786 AVELINE_DEV_DATABASE=aveline_<you> bin/check --smokes

The smokes' server boots with `config: files: kept in the bucket ...` in
its log; stop the fake with Ctrl-C.

## The one migration

v2's first migration was edited in place by every pull request until
the first production deploy (d29e991); it is frozen now (`priv/repo/FROZEN`,
`frozen_migration_test.exs`), and every schema change is a new,
expand-only migration (AGENTS.md). The rebuilds below still matter: Ecto
runs a migration once per database (by its version), so a local database
built from an older set of migrations (an old edit of the first one, or
a branch's new one since dropped) never matches; `mix test` would fail
with "relation does not exist". So:

- **The test database** is checked before every `mix test` in `bin/check`
  (`bin/fresh-test-db`): each one it builds carries, as its comment
  (`COMMENT ON DATABASE`), a hash of `priv/repo/migrations/*` (names and
  content). A different hash, or none, means it was built from another
  version: it is dropped and built again, with one line saying so. A
  current one is reused.
- **bin/merge's and bin/gate's test databases** (`aveline_merge_test`,
  `aveline_gate_test`) are rebuilt every run (`AVELINE_FRESH_TEST_DB=1`:
  they are theirs alone).
- **The smokes' databases** are always fresh (`bin/smoke-dbs`: the
  template migrated from empty every run).
- **Your dev database** is never dropped by any script (`aveline_v2_dev`
  and `aveline_dev` are refused by name). `bin/check` only reads it: when
  its tables differ from the fresh test database's it prints one line
  telling you to run `AVELINE_DEV_DATABASE=<yours> mix ecto.reset` (which
  erases its rows).

## Ports and databases

The machine is shared. Dev and test read their database from
`AVELINE_DEV_DATABASE` (default `aveline_v2_dev`) and
`AVELINE_TEST_DATABASE` (default `aveline_v2_test`, suffixed by
`MIX_TEST_PARTITION`); the dev server's port is `PORT` (default 4780).
Use the port and databases your brief gives you.

Postgres on a shared machine has a connection limit (300 here) that
several projects' checks share, so the test pool is small: 10
connections (`AVELINE_TEST_POOL_SIZE`), and `mix test` runs as many cases
at a time as the pool holds (test/test_helper.exs). A smoke's dev server
uses dev's pool of 10.

| Who | Port | Databases |
| --- | --- | --- |
| the owner's dev server | 4780 | `aveline_v2_dev` |
| the smokes, by hand or `bin/check --browser`/`--smokes` | yours, 4786-4789 | `<base>_tmpl`, `<base>_l1` |
| the full gate (`bin/gate`) | 4788 (`GATE_PORT`) | `aveline_gate_tmpl`, `aveline_gate_l1`, `aveline_gate_test` (`GATE_DB`) |
| the merge check (`bin/merge`) | 4789 (`MERGE_PORT`) | `aveline_merge_tmpl`, `aveline_merge_l1`, `aveline_merge_test` (`MERGE_DB`) |

**The saved queries' suite** (`Aveline.QueryDB`, tests tagged
`:pg_query_role`) uses a second database, `<test database>_q`, and a login
role named from the test database, `aveline_qt_<10 hex of
sha256(test database)>`, with helper roles `<that role>_<name>` a test
makes and drops. Roles are the cluster's, not a database's: a fixed name
was shared by every suite running at once on this Postgres (a merge check,
a gate, a builder's check), and the tests that GRANT `pg_monitor` or a
superuser chain to it turned a plain `SELECT` in another run into "queries
are off". `mix test` makes them fresh at its start and drops them at its
end; `bin/fresh-test-db` drops them with the test database. A test never
grants to or alters a role another run can see.

**The sandbox's queue.** All of a test's processes share ONE sandbox
connection, so a request made while another holds it in a transaction
waits its turn. config/test.exs sets `queue_target: 2_000` and
`queue_interval: 10_000` for that: DBConnection's defaults (50 ms / 1 s)
drop a waiter after about 100 ms, which a loaded machine reaches in a race
test or a channel's reply. Race tests run their requests with
`Aveline.Concurrently.run/2` (every task awaited before the test ends).

A smoke refuses 4780 always, and any port outside 4786-4789 unless
`AVELINE_SMOKE_PORT_OK=1`; it refuses a database that is not a fresh lane
(`<base>_l<N>`) or is the owner's.

## The smokes

The browser smokes are Playwright scripts, `playwright/test-*/test.js`,
listed in `playwright/lanes.txt`, the only list of them (a folder in no
lane, or a row naming no folder, fails the run). They run in **one lane**:

1. `bin/smoke-dbs <base>`: `<base>_tmpl` dropped and migrated from empty,
   then `<base>_l1` copied from it (`CREATE DATABASE ... TEMPLATE`). Fresh
   every run, so a smoke never meets rows an earlier run left, and a
   migration only ever meets the rows the migrations write. `<base>`
   itself is never touched.
2. A dev server (the dev routes read the mailed sign-in; SIGNUP defaults
   to open in dev, so the smokes make their own accounts) on `PORT`, on
   `<base>_l1`, without asset watchers, in a process group of its own that
   is stopped when the run ends.
3. Each smoke in the file's order, against that server. The first red
   stops the run with `FAILED  <smoke>  (lane 1, port, exit)`, its first
   error line, its output and the server's log; screenshots are in
   `playwright/screenshots/<smoke>/` (ignored by git).

`playwright/lib/` is what every smoke starts with: `guard.js` (above,
"Ports and databases": it stops the smoke before any page) and
`browser.js` (`BASE`, `launch()`, `serverUp()`: polls the home page until
it answers 200).

**The skeleton** (`playwright/lib/frame.js`, `frameHolds(page, check,
where)`) is measured at 1280 wide wherever a smoke has a section on
screen: test-chat (Chat with a thread open and with none picked,
Releases), test-docs (Docs with none picked and a doc open, Queries the
same; Skills with none yet, with no skill picked, with one open and with
one that is gone), test-team (Team with nobody and a member picked, the
settings).
Each time: the bottom edge of the rail's head and of the content's head
are the same y, to the pixel (the content's head is its `.av-head`, or
the blank one the frame draws where there is none); and the bar's six
sections are one row (one top, one height) whose first starts 8px right
of the rail's right edge, with 4px between each, ending before the bell,
each saying its word and nothing else (no unread count, no version) and
as wide as that word plus 12px each side, with room left for the longest
account name (`rowHolds`, which test-team also calls at 1024, the
narrowest the top bar is drawn; at 1023, 900 and 768 it checks the slim
bar instead, and that the drawer holds the six sections).
A new section's smoke calls it too.

    PORT=4786 AVELINE_DEV_DATABASE=aveline_<you> AVELINE_TEST_DATABASE=aveline_<you>_test bin/check --browser
    PORT=4786 AVELINE_DEV_DATABASE=aveline_<you> bin/check --smokes      # the smokes alone
    bin/smokes-for -v                                                    # the smokes your diff touches, and why

By hand, against a server of yours:

    bin/smoke-dbs aveline_<you>
    PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 mix phx.server
    PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-signin/test.js

`test-signin` (the first smoke; it was PR 1's browser walk) signs in by
code and by link through the dev mailbox, picks a username, checks the
session cookie (`avl_session` over plain http, HttpOnly, SameSite=Lax; no
cookie and no page carries the email), makes a workspace, reloads, logs
out and out everywhere, and meets a stranger with the unknown page; at
390 and 1280 wide, dark (the one scheme), with stills at 320 and 844x390; it
checks that nothing moves when a menu opens or a control changes and that
no page scrolls sideways.

`test-chat` (the second) is a workspace's page against the real server:
an owner and a member of one workspace in two browsers (1280 and 390,
then swapped) and an account of no workspace; the deployer's key minted
in the page (the settings' Agents panel) and the agent driven over its own API with
it (`fetch`): its message live in both browsers, a person's image and
reaction, a card the member cannot ship (no button; the server's 404 to
a tap) and the owner ships, `approved` and `spend`, a release with who
recorded it, a form answered in the browser and read by the agent, a
mock grid the agent posts and the member reviews (a pick, a note; on a
phone the note at rest is one line the screen's width, and with the
keyboard's room taken, the visual viewport 330px high, a note of three
lines is written: its field is inside what the keyboard leaves, in 16px
type, the screen's width less its margins, three lines tall, alone in
the dock under Cancel and Done, the viewer's bar away and the picture at
its full width in at least 120px over it; Cancel puts the note back,
Done keeps it and it reads back on the cell as its start with an
ellipsis, everything where it was; then the same on a phone on its
side, 667 by 375 touched with 150px left: one row at rest, and written
in Cancel, the field and Done in one row with the picture over them; and
on a long cell a note written at its very end, and near it with a drag
while writing, leaves the cell where it was, the band while writing
starting at the row that was at the top, and one finger's drag of over
four seconds (real touch events) counts whole; the
draft kept across a reload, sent, live on both pages, a row opening its
cell, the agent's inbox line with its words and its structure, a
stranger refused; then a second review with a whole variant in it:
picked from the thread, by P and by the large button, its name still
while skimming, one line in the tray and in the agent's words; then a
grid that asks only for a look, Before and After: no pick over its
names or in the viewer, P picks nothing, no way to send until a note is
written and then nothing moves, Send notes, the agent's line with
nothing picked and words that say neither picked nor not, a pick sent
by another client refused in words, and an ask that is neither refused
at the agent's door), the archive card (the chip second over the
composer, the card checking at once and for the member without a
button, the agent's line of its own kind, a second ask told of the card
there, the agent's answer live on the same card, the member's tap and a
tap from before the agent's change both refused, the owner's tap, the
archived thread's head with its summary and questions, the agent's line
for the tap and the record it reads, no approval by the card's message,
an edit live to the member, the thread opened afresh at its head, out
of the open list, unarchive keeping the record; then not ready and
Archive anyway; then a card made ten minutes old in the lane's database
and Archive without a summary), unread and the bell, pin and archive, a phone's keyboard in the open
thread (the visual viewport made shorter than the layout one, since a
real keyboard cannot be emulated: the frame ends on it, the document has
nothing to scroll, the composer sits on it, a scrolled document is put
back, and all of it is undone when it closes), the composer on a phone
(a person of their own in a workspace of their own, at 390 with 330 in
view and at 320 with 250: the chips away with the keyboard up, 300
characters typed, the box and the send button wholly in view, the frame
not scrolled and not scrollable, the thread on its end with its strip,
the first character moving nothing; the Enter key's hint; a tap on send
keeps the focus and empties the box; a draft in one thread is not in
another's box, is back in its own, and is still there after a reload; at
a desk, a key that arrives as the browser's Back changes the thread does
not bring the last thread's words; a second tab's box, never typed in,
empties when its words are sent; 62 letters typed at 60 ms a key with a
second tab of the workspace open whose main thread is busy 150 ms and
then 400 ms at a time, on another thread and on the same one, every
letter in the box and on the device, the second tab's box never filled;
both tabs typing 62 letters in one thread with one stalled, each box
keeping every letter of its own, and the tab that still holds words
writing them back when the other's box is emptied; words sent from the
other tab leaving a typed-in box that held exactly them, and a box moved
on by one character left with its words kept; a send that fails in each
of two tabs keeping both tabs' words, a discard in one taking only its own;
a send that fails keeps its words on the device apart from the box's,
Retry and Discard keep the focus, the words do not come to the other
tab's box, the thread's row in the list says "Not sent" and then the
failed words (inside the row
at 390, still there after a reload), and a reload brings them back to
their thread's box; unanswered words the thread's log already holds are
forgotten after a reload and the others are back in the box; a thread
started from the Desk keeps the words already kept for a new thread
after the search's; on its side with 170 in view and an image waiting
the box and the send button are in view),
another workspace's list and
socket topics, and the unknown page for the stranger and for a thread id
that names nothing. Its member is made by one INSERT into `memberships`
on the lane's database (psql), since no door adds a member until invites
(PR 7); the guard has refused anything but a fresh lane database first.
`bin/smokes-for` picks it when `lib/aveline/{chat,cards,releases,agents}`,
`lib/aveline_web/` or `assets/` change.

`playwright/workspace/walk.js` is not a smoke: it walks the same page
against a stub (`playwright/workspace/stub.js`: the shell, the built
assets, fixture JSON in the Workshop's shapes; test-only) and plays the
socket itself (Playwright's `routeWebSocket`), for what the real server
does not make easy to stage: a mock grid and its viewer, a builder's
lines, 320 and 844x390.

    mix assets.build && node playwright/workspace/walk.js    # stub on 4785; screenshots in /tmp/aveline-v2-topbar

`test-docs` (the third) is a workspace's Docs and Queries against the
real server, at 1280 and 390: a doc made in the page and edited with a
why and a question, then edited by the deployer through its key with a
thread (the quiet line in the chat); History's three versions with their
writers (PERSON and the role then, AGENT and for whom); Docs' Search
button opening the Search Desk set to docs, which finds the question by
another form of a word, marked; a `#doc:`
chip in a message; the agent's searches for the thread appearing as the
owner watches (a quiet line, the second folded into it, the fold opened
by Enter, no message and nothing unread, read back after a reload); tags
with positions and a view drawn as a board; a
second workspace seeing none of it. Then the queries: a connection added
and tested in Settings, to a scratch database `<lane database>_q` it
makes with psql (named from the lane's, so the guard's refusals hold),
read through a read-only login of its own, `<lane database>_qr`, made and
dropped by the smoke (a Postgres user that may not create roles skips
the queries half, and says so); a query saved on it and run; a chart of it in a doc and in a message.
Then the rail's filters (its own walk, `filters`, at 1280 and 390, on 61
docs): two tags picked with the list still open, then two of one scope in one
chip, how many past a page,
what is on in sight with the list at its end, a view of two of a scope
narrowed to one, a view kept while a doc of it is read, back and
forward, Save as view, Manage tags and back, the focus and the keys; and
with the page open, a tag used for the first time picked, the view shown
changed and then deleted from elsewhere, a new view half typed found again.
Then a board's cards moved (`moves`, by mouse at 1280, by emulated touch at
390): a drag and a reload, the ways a card is put back, a save that fails,
one somebody else was ahead of, quick moves, one card moved on two views'
boards, a column of more than a page (and a move while it is loading),
Move to by the keyboard, a view a move leaves, a view set to oldest first
and a click still a click.
Then `live`, two people on one board, whole at 390 (at 1280, what the
mouse or the width changes: the opening, a move, the held card, the open
menu, the list beside a doc): a move by one is on the other's, the scroll, the pages and the focus kept; docs, a tag and the
view written; a column past its first page added to and taken from; reads
that fail, made again; a view regrouped while a doc is read; an agent's twenty docs in a read or two; nothing moved
under a held card or an open menu; the socket cut, and caught up.
Then `pins`, at both widths, on 31 docs: a doc pinned from the second page
(once, the focus with it, the list still scrolled) and one open; a view
pinned by key in the menu and one by its name; a reload with the pinned
first from the first row drawn, an edited one in its place; a search; a
second tab following live; a second person, and an agent, who see nothing;
a press that fails, put back and said, the focus still on its pin.
Then `late`, at 1280, answers held back once the server has given them: a
board read, a card moved, the lobby joined, then the board's answer; a list
from before a press; one workspace's reads come in the next, at every
section; a press there that fails, said here; a key made there, said and not
shown; a workspace left there, gone from the switcher.
Then `guards`: the tab asks before it closes for a move not answered and
for words not saved, and for neither once the reader went straight on to another workspace. Then `drops`: a file dragged
and dropped on every section, taken by a thread being written alone.
Then Skills (its own walk, `skills`: an owner at 1280, a member at 390, a
stranger), the skills put there as the CLI would, by `POST
agent/skills/sync` with the deployer's key the owner minted: the empty
state's words; a sync reaching the open page live; the rail by name with
its foot, the arrows moving between rows; a skill opened: its heading and
code block drawn, its frontmatter not, HTML in it left as characters, its
other files with sizes and no links; the member, through the drawer,
pressing Sync, and both pages saying who asked, live, with the rail's
head and first row where they were; a second sync clearing that on both
and bringing the open skill's changed words; a third removing the open
skill (the section's not-found, the rail still there); the stranger
getting the unknown page at both addresses and the unknown answer at the
list's door.
`bin/check` starts the smokes' server with `QUERY_CONNECTION_ALLOW` naming
this machine, so a connection may reach it. `bin/smokes-for` picks it when
`lib/aveline/{docs,queries,skills}`, `lib/aveline_web/` or `assets/` change.

`test-team` (the fourth) also walks the phone's bar at 390 (docs/client.md,
"The phone's bar: the other workspaces"): a person in one workspace has
the plain name; the owner, with one workspace opened on the device, has
the switcher and no button; the second opened from the bar's own list,
the first has a button with its count ("Switch to <name>, 3 new"); one
tap lands on its threads and the one left is the button; a reload keeps
it; nothing runs past the screen at 390 or 320. Last of all in the smoke
(every page come to asks about the reader's other workspaces, and an
account has twenty such asks a minute: done earlier, these hops left the
steps about news after them a 429 and a minute's wait), with a third
workspace of a long name, at 390 and at 768: the first button is at the
x it had with one button; six taps on the same coordinates go between the
last two workspaces, there and back, the button never moving; 8px between
the buttons and before search, each count inside its button; and a double
tap is one switch.

Its last step is somebody new going back and forth: twenty-five hops
between two workspaces on one spot, within a minute; no ask about the
other workspaces is refused (a handful are made, not one a hop), and a
message in the other workspace shows on its button within seconds, while
hopping and after.

Its step "only that workspace was asked about" counts a page's asks from
when the page is quiet. A page asks about all its workspaces a second
after it is come to; if its socket begins to listen only after that ask
has gone (a busy machine), it rightly asks about them all once more
(`News.step`, `Nudged []`: what came between was not heard). The step
waits for that second ask before it counts, and on failure says every
`/papi/me` and `/papi/me/news` ask of the page with its time.

`test-team` (the fourth) is a workspace's people against the real
server: the owner (1280) makes an invite link in Settings; a signed-out
browser (390) opens it, signs up there by the six-digit code (the start
carries `invite` and no `next`; the answer's next is `/invite/continue`,
no token in the address) and joins; Team's rail
(role, who invited, "you") and the member's own row (Leave, no owner's
controls); the owner promotes the member and Ship it appears in the
member's open thread with no reload, then a demote takes it away (and a
list of threads read before either, held back, undoes neither); the
member asks for an agent, the owner reads it in the bell (its badge gone,
after a reload too) and approves it in Settings, the member reveals the
key once with the CLI's login line and a line written with it
reads "<them>'s agent", AGENT; the last owner can neither demote nor
leave; at 1024 the row is all six sections, under it (1023, 900, 768) the slim bar and its drawer; a removal sends the member's
browser home with one line; news in another workspace: the switcher's dot
and the row's badge (the number that workspace's bell says), nothing moved
by either, gone once switched to, there again on leaving, and on a clock of
the smoke's the ask a minute, none while the tab is hidden; a person
removed from a workspace with another's page open loses its badge; a note
left for somebody lights the dot on their page elsewhere by itself within
seconds, and read on another page of theirs it goes by itself. The lane's server runs `SIGNUP=open` (one
server a lane; a setting per smoke would need a server per smoke), so the
sign-up proves the flow and the held link, not an invite-only instance
(the server's tests do). `bin/smokes-for` picks it when
`lib/aveline/{workspaces,agents,sign_in}`, `lib/aveline_web/` or
`assets/` change.

`test-photos` (the fifth) is a person's photo against the real server.
First `assets/js/photo/picture.js` in Node: what a file is by its first
bytes, cut anywhere. Then a picture of four colours, so where a photo was
taken from is in its pixels: one whose EXIF turns it is the right way up;
framed with the keys, the slider, the wheel and the mouse, the photo
served is that square, 512 by 512, with no EXIF; another member (390) sees
it in an open thread and on Team in another workspace with no reload; a
photo that does not load is the initial, moves nothing and is asked for
once more; one still on its way never shows the last person's; a see-through
PNG comes out on white; a save that fails keeps the picture; noise, the
worst there is, still fits; a save answered after a newer one was heard
does not bring the older back; five files refused, each in its words, and
nothing sent; on the phone a finger, two, the drawer, 320 and 844x390;
the `@` picker; a note in the bell and a doc's history with the photo of
whose they are; a person's card by a press and by Enter, whole on the
screen from the last message, moving nothing, the focus kept in it and
given back, on a phone a sheet (390, 320, 844x390); the same card under a
mouse, at every place a person is shown: at rest, passing, travelling into
it, left, typed over, scrolled, pressed (the same element in the same place
at every frame), never by a finger; the time where they are, in Node
(`local_time.js`: half hours, the date line, daylight saving) and live; removed, live, on an
open card too; a stranger's unknown answer, and someone who left shown by
their initial, live, and said on their card, as one who joined is by
their photo. `bin/smokes-for` picks it when `lib/aveline/{photos,files}`,
`lib/aveline_web/` or `assets/` change.

`test-online` (the sixth) is who is online, between two people's pages: a
dot and the word on an open card that come within seconds, nothing said of
a reload, a tab left or one of two closed, home and back, the dot gone half
a minute after the last page, and a stranger's page told of nobody; a page
behind another tab whose socket drops is back by itself, its reader online
all the while, and what it missed unread until it is looked at
(`assets/js/workspace/reconnect.js` in Node first), and at once when the
network is back; a word to somebody whose thread is open behind another tab
is unread and rings, is read once they look, and where more came than the
pane holds it is where they left it, also where they look before the socket
is back; a blink while they read at the bottom changes nothing; a card far
back, answered by another owner while they were cut off, says so without
moving what they read, and one that does not is put right by a press. It
waits out the server's first 75 seconds if run right after it starts.
`bin/smokes-for` picks it when `lib/aveline/online`, the channels,
`assets/js/workspace/`, `Workspace.Online`, `Workspace.Reading`, `Workspace.Page` or
`Ui.Person` change.

`test-search` (the seventh) is the Search Desk against the real server
(docs/client.md, "The Search Desk"): `/` and Cmd or Ctrl-K, in the
composer and the doc editor too; a phrase typed is one search; docs and
threads in one list, the pane on the message that matched, ringed and
marked; rows that never blink away while more is typed; the arrows, and
left and right given back to the caret while typing; a key pressed while
an answer is held back waits and lands on the rows that arrive; a
reload reads the same Desk from the address; Enter opens the thread at
its message with the strip, its arrows and J; Escape is back on the
thread, at its place, the words in its composer untouched, and the Desk
left one history entry; a message seventy back (the thread reads
earlier pages until it has it); near with "Search for ... instead",
any word, "Did you mean", the search not reached and Try again; the
two Search buttons where the boxes were, and that the views' menu and
the tag filter stay; an agent's search for the thread as a line that is
a link, opening the Desk with its banner from the real door, Escape
back in the thread, the fold's rows by the arrows and Enter, and an id
that names nothing; the Search tab; then a phone's two steps at 390 and
320, nothing wider than the screen, 16px inputs. And what a review
found: arrowing at a person's pace onto a long thread leaves the ringed
message in view every time; new words under the same thread move the
ring, the count and the address to their message, and Enter opens
there; the pane reads on at its end and PageUp/PageDown scroll it from
the box; letters typed with Cmd or Ctrl-K are not lost; Escape gives
the composer its focus back; too many searches says to wait; a long
paste is cut and said; `in:docs` presses the chip; a doc opens at its
match with marks and the strip; the recent searches are kept over a
reload, removed one by one and all; on a phone the browser's Back from
the pane is the results, the title is whole and the buttons are 44px.
Skills (two synced by the deployer's key in the run): one in the one
list by its name, the chips' counts, the pane (the lead, the Markdown,
no frontmatter), the Skills chip and `in:skills`, a match in what a
skill is for (its row's line; opened, the page from its top), Enter
with `?found=`, the strip and a reload of it, a match deep in the text
brought into view (and again after a reload), `J` to the next result,
the strip closed, Skills with nothing, `from:` leaving the skills out,
the Skills page's magnifier, a removed skill gone after a sync, and on
a phone the second step, Open in Skills, and Back twice. **Arriving at
the match** is checked with the pane's answer routed 150 ms late
(`GET threads/:id`, `docs/<slug>`, `skills/<name>`), over a long
thread, a long doc and a long skill that share one word: thirteen
arrivals by click and by arrow, each with its match inside the pane
(the mark, or a thread's ringed message); other words under the same
skill move the pane and are all marked; the Skills chip dropping
`from`, and `from:` with `in:skills` saying why with its way out; a
skill synced away under an open Desk (said, its row gone, no strip on
its page); `?found=%00%ff` the plain page
(`test/aveline_web/plain_query_test.exs`); and at 390 and 320 the
first row tapped opening the pane at its match for each kind.
A later review's: paging up in the pane leaves the message on screen
where it is in every frame sampled; after Home, Right is the caret's;
the strip survives a reload; an agent's search is not kept as the
reader's, other words with its id show no banner, and Escape gives the
line or the fold's row its focus back; Home, End and coming back to an
open fold; the recent searches by the arrows, under the person's id,
gone at Log out; `tag:nosuchtag`; on a phone, Back re-selects the row
read, 44px filters, the list's head at 320, a doc's strip.
A thread opened at an old match keeps its unread until its end is
reached; a `found` address with no message or a bad one rings and
counts the nearest match; a doc's strip read again says the words as
the search read them.
`test-docs` holds the search inside a tag filter (the Desk's tag chips,
and two tags typed).

A new smoke is a folder `playwright/test-<name>/test.js` that requires
`../lib/browser` first, and a row in `playwright/lanes.txt`; if it should
run when some file changes, teach `bin/smokes-for` (its rules are at its
top).

## Merging, gating, deploying

There is no hosted CI: these scripts are the checks. The branch they work
on is the trunk, named once in `bin/lib/trunk`: `v2` while v2 is built
beside v1. When v2 replaces v1, that line becomes `trunk=dev`, and `main`
becomes the shipped branch that only `bin/deploy` moves (fast-forwarded to
the commit it ships), as in the owner's other apps.

**`bin/merge N [--expect SHA] [--smokes | --no-smokes]`**: the only way a
pull request enters the trunk. It guarantees:

- with `--expect`, N's head is exactly SHA (a full lowercase sha), checked
  before anything runs and again just before the merge;
- N is open and targets the trunk;
- one merge at a time on this machine (a lock held from the check through
  the merge);
- what is checked is N's head merged with origin/<trunk>, in its own
  worktree (`../aveline-gate-merge`), never your checkout; a conflict is
  refused;
- `bin/check` passed there, and `bin/check --smokes` too when
  `bin/smokes-for` says the diff touches a smoke (or `--smokes`); a merged
  tree that already passed is not checked again;
- if the trunk moved during the check, the check runs again on the new
  trunk;
- the merge is a merge commit on the head that was checked (`gh pr merge
  --merge --match-head-commit`: GitHub refuses it if the branch moved).

Nothing on GitHub enforces this: never the web button, never a bare `gh pr
merge`.

**`bin/gate`**: the full gate, `bin/check --browser`, in its own worktree
(`../aveline-gate`) at a commit. It guarantees that a pass is recorded only
for a tree that passed every suite and every smoke, keyed by the tree hash
(`<git common dir>/aveline-gate/pass/<tree>`), so the same tree (a merge
commit, an empty commit) is never gated twice and a red run leaves no
pass; one gate at a time; every run's log kept (`aveline-gate/logs/`, an
earlier one moved aside, screenshots beside a red one).

    bin/gate                 # HEAD, by hand: clean, and containing origin/<trunk>; --force reruns
    bin/gate --commit SHA    # SHA (what bin/deploy asks); GATE_FORCE=1 reruns
    bin/gate --check SHA     # exit 0 when SHA's tree passed
    bin/gate --tip           # origin/<trunk>, freshly fetched, verified, as a full sha

**Before a first deploy**, the instance's secrets include
`CLIENT_IP_HEADER=fly-client-ip` (Fly's proxy sets that header and drops a
visitor's own): without it every request shares one address for the
sign-in and agent-door budgets (docs/agents.md, "The door, and its
budgets").

**`bin/deploy [--expect SHA] [--dry-run]`**: the only way a commit reaches
a Fly instance of v2. The app is `AVELINE_FLY_APP`, or `AVELINE_FLY_APP=<app>`
in `.aveline-deploy` at the top of your checkout (ignored by git): there is
no default, and the repo names nobody's instance. It refuses, before
anything reaches Fly, when the app is unset, is not a Fly app name, or is
`aveline` (the v1 instance: v2 never deploys there); when your untracked
`fly.toml` (the app's config on every deploy, the first included) is
missing, tracked, names another app, sets any key under `[build]` (image,
dockerfile, build-target, args...: each would build something other than
the gated commit), holds a multi-line string, or changes during the gate;
when your checkout is
dirty or its `bin/deploy`, `bin/gate` or `bin/lib` differ from the trunk's;
when `--expect` is not the trunk's tip (before the gate and again after
it); when the tip did not pass the full gate (it runs `bin/gate --commit`,
skipped when that tree passed); when the deploy worktree is not a clean
checkout of exactly that commit; and on any other argument (nothing passes
through to Fly). Where your `fly.toml` differs from the commit's
`fly.toml.example` otherwise (region, size, env), the keys are listed in
one line, not refused: it is your config. It ships from
`../aveline-deploy` (a worktree with nothing but the commit's files), which
is named as the build context and whose Dockerfile is named, so the
config's directory (your checkout) never stands in for either:

    fly deploy ../aveline-deploy --config <checkout>/fly.toml \
      --dockerfile ../aveline-deploy/Dockerfile --ignorefile ../aveline-deploy/.dockerignore \
      --app <app> --ha=false --remote-only --image-label git-<sha>

then verifies that exactly one machine is started, that it runs the image
`git-<sha>` with its checks (if any) passing, and that the home page
answers 200 (`AVELINE_HEALTH_URL`, default `https://<app>.fly.dev/`: v2 has
no health path yet; the home page reads the database for who is reading,
so it stands in). A rollout that fails verification exits 1 and prints the
machines. `--dry-run` runs every guard, prints what it would do, and does
nothing (no gate, no push, no Fly). Its guards are tested against a fake
`fly` on PATH (`test/tooling/deploy_guards_test.exs`, `deploy_test.exs`).

## The scripts' own tests

`test/tooling/*_test.exs` (tag `tooling`) run the real scripts in a scratch
world (`Aveline.ToolingScratch`, test_support/tooling_scratch.ex): a bare
`origin.git` with the trunk, a clone with copies of the scripts and a fake
`bin/check`, and a fake `gh`, `fly` and `curl` first on PATH, each noting
what it was asked. They cover the arguments and refusals of `bin/merge` and
`bin/deploy`, a merge and a deploy end to end, the tree-hash pass file,
`bin/gate --tip`, `bin/smokes-for`'s rules, `bin/smoke-dbs` (on real
Postgres, databases named after the suite's own and dropped after), and the
smokes' guard (`playwright/lib/guard.js`, and bin/check's copy of it).

## Left out, and when to add it

Simplified from ermwut's tooling on purpose; each comes back when its
reason does:

- **More lanes.** One lane, one server. Split when the smokes take long
  enough that running them in parallel pays for the extra servers
  (ermwut split at about five minutes): lanes.txt already has the lane
  column, `bin/smoke-dbs` already takes LANES.
- **bin/gate-report** (reading red runs across the gate's logs). Add when
  there are enough gate runs that finding the last red one by hand costs
  time; the logs are already kept per run.
- **The load check** (ermwut's gate refuses to start on a busy machine,
  because its smokes' timings measured the load). Add when a smoke goes red
  under load and green alone.
- **The smoke budget** (ermwut caps the touched smokes a merge runs by
  their measured seconds). Add when the touched smokes make a merge check
  slow.
- **Test partitioning** (`bin/test-par`). Add when `mix test` takes long
  enough to be worth splitting across databases.
- **Detached runs.** ermwut runs its gate and deploy in a session of their
  own, so a Ctrl-C stops the waiting and not the run. Here a Ctrl-C stops
  the run (a gate records no pass; a deploy may stop mid-rollout of its one
  machine: run it again). Add when a deploy runs more than one machine.
- **GitHub statuses** (ermwut posts `local-ci` on the commit). Add when
  someone reads them.
- **The cluster check** (ermwut verifies its machines form one Erlang
  cluster). v2 runs one machine (`--ha=false`); add with a second one.
- **Promotion and the shipped branch.** Written (`bin/lib/trunk`), switched
  off while the trunk is `v2`.
