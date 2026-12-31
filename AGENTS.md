# Agent instructions

This file is loaded into every agent session (`CLAUDE.md` is a symlink to
it), so it holds only what every task needs: rules, commands and pointers.
Detail lives in `docs/` and stays there. The owner's numbered decisions,
which the code and docs cite by number ("decision 12"), are
[docs/decisions.md](docs/decisions.md).

## What Aveline v2 is

One standalone, self-hosted app: a person runs an instance; an instance
holds many **workspaces**; a workspace is one project with its own people
(roles `owner` or `member`), its agents, its chat, approval cards,
releases, docs, views and saved queries. People sign in by email (a mailed
link and the same sign-in as a six-digit code); **only agents hold keys**.
v2 is built on the branch `v2` in pull requests, and nothing ships until
the owner says.

Built so far (PR 1, the skeleton): sign-in by email with sessions, the
username at first sign-in, `SIGNUP` (open, invite, closed), the operator's
printed sign-in link for an instance with no mail, workspaces (make one:
you are its owner), the workspace door and its unknown answer, and the Elm
shell: sign-in, home, new workspace, the unknown page. PR 2 (the server
lift): a workspace's Chat on the server, lifted from the Workshop
(threads, messages with images, asides, reactions, pins, archive, read
marks, the bell, approval cards, releases, forms, grids), the deployer
agent and its key, the agents' API (`/api/workspaces/<slug>/agent`,
driven by the `aveline` CLI: docs/agents.md), the socket, and the tenancy
tests. PR 3 (the client lift): a workspace's page at `/w/<slug>` is the
Workshop's chat lifted into Elm (`Workspace.*`, docs/client.md): Chat,
threads, cards, forms, grids, the image viewer, Releases, the bell,
the workspace's settings (the deployer's key). One colour scheme: dark, in Aveline v1's palette. PR 4 (docs, the server
half): versioned Markdown docs with a why on every version, tags, saved
views and boards, questions, search with snippets, the orientation
seeded per workspace, docs in the chat (links, mentions, quiet lines).
PR 6 (queries, the server half): an owner connects a project's Postgres
through a read-only login (the password encrypted, write-only); saved
queries run on that connection under the Workshop's protocol and guard,
never on the instance's own database, and only at public addresses
unless the operator allows more (docs/queries.md); charts resolve
`#query:`. Their client halves: Docs and Queries are sections of the top
bar on the shared two-pane frame (`Ui.TwoPane`), charts draw in docs and
messages, and the settings gain Connections (docs/client.md). PR 5 and
PR 7 (builders, members and invites; the server, then the client): Team
is a section (the members, promote, demote, remove, leave, the history);
an owner's invite link lives in Settings and opens `/invite/<token>`
(join, or sign up there); "My agent" lives in Settings' Agents panel
(an owner adds theirs, a member asks and an owner approves; the key shown
once with the `aveline login` line); a role change reaches a person's
open page live, and a removal sends them home. Skills (the server half):
a workspace's skills are its repository's `.claude/skills/*/SKILL.md`,
sent up by the deployer's key from its checkout (the instance fetches
nothing), read by every member; a person's Sync is a request in the
deployer's inbox (docs/api.md and docs/agents.md, "Skills"). Skills (the
client half): the sixth section of the top bar, read only, on the shared
frame (`Workspace.Skills`; docs/client.md, "Skills"): the skills by name,
Sync, the one picked as Markdown. See "Not built yet".

Stack: Elixir/Phoenix (no LiveView), Elm (the whole client), Postgres,
Tailwind CSS v4. **No Gleam.**

## Architecture

```
Elm client  <──(/papi JSON envelope, the shell's metas)──  Phoenix (thin)
                                                               │
                         controller: parse -> door -> render   │
                                          │                    │
              Aveline.<Door> (IO orchestration: load, write) ──┤
                          │                                    │
              pure rules (decide)          stores (Repo)  ─────┘
```

1. **A door is `parse -> load -> decide -> write -> render`.** The
   controller hands the request to one door function (`Aveline.SignIn`,
   `Aveline.Workspaces`), which parses the params into typed values with a
   rules module, loads through stores, decides with a **pure** rules module
   (which returns a tagged result describing what should happen, never
   doing it), writes through stores, and returns a value; the controller
   renders it through `AvelineWeb.Envelope` (JSON) or `AvelineWeb.Shell`
   (the one HTML document) and writes the cookie.
2. **Pure modules** (`lib/aveline/**/*rules.ex`, `Aveline.SignIn.SignupMode`,
   `AvelineWeb.Envelope`, `AvelineWeb.Shell`, `AvelineWeb.Title`, `AvelineWeb.Who`,
   `AvelineWeb.SessionCookie`) open their moduledoc with "Pure: data in,
   data out." and reach for no `Repo`, `Req`, `Ecto.Query`, `System`,
   `Application`, clock, randomness, process state, and no store or
   process module by any name or alias (`Users`, `Sessions`,
   `LoginTokens`, `CodeStrikes`, `*.Store`, `Limiter`, `Mailer`;
   `test/aveline/guards_test.exs`).
3. **Stores** (`*/store.ex`, `Aveline.Accounts.Users`, `.Sessions`,
   `Aveline.SignIn.LoginTokens`) are the only code that touches the
   database; they speak structs (`Place`, `Reader`, `Pending`), decide
   nothing, and from PR 2 every scoped store function takes the workspace
   as its first argument.
4. **Refusals are data.** A decision or a store returns a reason (an
   atom or a tagged tuple: `:not_found`, `{:invalid, :sql, :not_a_query}`,
   `{:conflict, {:changed, base, current}}`); one pure renderer per area
   says it (status, code, the person's sentence), and nowhere else in the
   area holds a refusal's sentence. Converted so far: the connections and
   saved queries (`Aveline.Queries.Refusal`, shared reasons in
   `Aveline.Refusal`, a one-line field's shape in `Aveline.Line`;
   `test/aveline/queries_refusal_test.exs` pins every reason's wire bytes).
   Every area is converted: docs (`Aveline.Docs.Refusal`; parse and decide
   in `Aveline.Docs.Commands`, render in `Aveline.Docs.Json`;
   `docs_refusals_test.exs` drives the doors to every refusal a request
   reaches); members and invites (`Aveline.Workspaces.MemberRefusal`,
   `members_refusals_test.exs`); builder agents and "My agent"
   (`Aveline.Agents.Refusal`, `agents_refusals_test.exs`); and the chat
   side: threads, messages, images, reads, reactions, pins, the bell,
   cards, forms, grids, a grid's reviews, the archive card, releases and the agents' chat doors
   (`Aveline.Chat.Refusal`; `test/aveline/chat_refusal_test.exs`). The
   chat's pure door steps are `Aveline.Chat.Commands` (people),
   `Aveline.Chat.AgentCommands` (agents), `Aveline.Cards.Commands`,
   `Aveline.Chat.Uploads` and `Aveline.Releases.Commands`, deciding on
   typed facts (`Aveline.Chat.Facts`: `Actor`, `Thread`, `Message`;
   `Aveline.Chat.Forms.Form`, `Aveline.Chat.Grids.Grid`,
   `Aveline.Chat.Archive.Card`); the live
   channel's decisions are `Aveline.Chat.LiveRules`. No module returns a
   sentence-carrying tuple (`Aveline.Chat.Json.error/0`) but a renderer
   (`refusal_tuples_test.exs`).

   **A worked example door**, `POST queries` (`Aveline.Queries.create_json/3`,
   the pure steps in `Aveline.Queries.Commands`):

   ```elixir
   with %{} <- body || {:error, :not_a_request},
        :ok <- may_write(who),                                   # the account's minute (IO)
        {:ok, command} <- Commands.parse_create(body),           # parse: %CreateQuery{} or a reason
        connection_id = load_connection_id(scope, command.connection),  # load (IO, scoped)
        {:ok, new} <- Commands.decide_create(command, connection_id) do # decide: %NewQuery{} or a reason
     scope |> Store.create(Map.from_struct(new), actor(who), cap(who)) |> written(who)  # write, render
   end
   ```

   The controller renders a refusal: `Aveline.Queries.Refusal.answer/1`.
5. **The chat's rows** are split by concern under `Aveline.Chat.Store.*`
   (`Threads`, `Messages`, `Cards`, `Reads`, `Files`, `Reactions`,
   `Presence`, `Broadcasts`, `Bell`, `Releases`); `Aveline.Chat.Store`
   keeps the scoped `query!/3` (the `$W` rule), names and roles.
6. **Elm owns the client** (`assets/src/`): one `Browser.application` owns
   every URL. The shell carries who is reading (`<meta name="me">`: signed
   in, username, workspaces, and the instance's SIGNUP mode, which the
   signed-out words follow; **never the email**) and is `private,
   no-store`.

## Rules that bite

- **Functional Elixir** (the owner's decision 13: "elixir code that feels
  like practical haskell and gleam in its spirit"):
  - Functional core, thin shell: the door shape above; decide is pure.
  - Model data with structs (`@enforce_keys` on every one) and tagged
    tuples used as sum types; reasons are atoms or tagged tuples, never
    free strings (the sentence a person reads is decided once, in
    `AvelineWeb.Envelope.explain/1`); states are atoms in a closed set.
    `@spec` on every public function (`guards_test.exs` checks both).
  - Parse at the edge into a typed value and trust it inside.
  - Exhaustive pattern-matched clauses; no catch-all that hides a missed
    case in a decision module. `with` for happy paths. No exceptions for
    product behaviour: a failure that is product behaviour is a value;
    anything else raises and is a 500.
  - No hidden inputs: the clock, randomness, config and the actor are
    arguments (`Aveline.SignIn.Context`). No process dictionary, no
    `Application.get_env` in a pure module.
  - Small modules named for what they decide; pipelines over nesting; no
    macros or metaprogramming beyond Phoenix's and Ecto's. Processes only
    for runtime concerns (the limiter, the sweeper), never product state.
  - Tests for everything: every pure function unit-tested, table-driven
    over its state space; a rule comes from what the product should do,
    not from the code.
- **Sign-in is the security surface** (docs/identity.md). A GET never
  signs anyone in (only the dev-only `/dev/login-as`, compiled out of
  prod); tokens and codes are sha256 at rest, never logged, single use, 15
  minutes, five tries, compared in constant time; a code redeems only
  from the browser that asked; starting a sign-in answers the same for
  every address and every SIGNUP mode, writes the same row for every
  address within the caller's limits and mails off the request (no
  existence oracle); everybody's mail bucket counts strangers only; ten
  wrong codes an hour per address kill its codes; `next` is a local path
  or nothing; a sign-in starts a fresh session and every start a fresh
  browser key; sign-out revokes the session's row (or all of them); idle
  sessions die at 30 days; the cookie is `__Host-` where Secure; the shell
  never carries the email; production defaults to `SIGNUP=closed`. Keep every one of these when you touch
  it, and say so in the PR if you change one.
- **Tenancy** (docs/testing.md, "Tenancy"): every store function takes
  the workspace (`Aveline.Chat.Scope`) first; every SQL statement on a
  workspace table carries `workspace_id` (`sql_lint_test.exs`); every
  workspace table has `workspace_id NOT NULL` and composite foreign keys
  (`schema_test.exs`); every door under a workspace has its row in the
  door matrix (`door_matrix_test.exs`), or the suite fails.
- **Approval is a card, by an owner's tap** (docs/agents.md): only
  `POST /papi/workspaces/<slug>/messages/<id>/answer` from a signed-in
  owner's browser answers a card, the role at the tap recorded; no agent
  key reaches it. The state machine is `Aveline.Cards.Rules`, exhaustively
  tested. A section people read is called **Chat**, never Inbox.
- **Traceability**: every message, card answer and release records and
  returns who wrote it (person or agent, the agent's key and who minted
  it), the role at that moment, and when (docs/api.md, "Who wrote it").
- **The unknown answer.** Anyone who may not see a workspace (signed out,
  not a member; from PR 2 a key for another workspace, a revoked key) gets
  a response byte-for-byte equal to an address that names nothing
  (`AvelineWeb.Unknown`), for pages and JSON. The workspace door runs
  before forgery protection so a stranger never sees a 403.
- **Dev routes** (`/dev/*`) exist only under `:dev_routes`, read at compile
  time; only `config/dev.exs` turns it on (`dev_routes_test.exs`).
- **The first migration is frozen** (`priv/repo/migrations/20261215000000_create_aveline.exs`):
  the first production deploy (d29e991) ran it, and `priv/repo/FROZEN`
  holds its sha256 (docs/deploy.md, "Upgrades"). Never edit it:
  `test/aveline/frozen_migration_test.exs` fails on any edit. Every
  schema change is a NEW migration, **expand-only** (add tables and
  nullable columns, backfill, switch readers; drop only in a later
  release), because a deploy runs the new migration while the old code
  still serves. `bin/check` still rebuilds a test database built from
  other migrations (`bin/fresh-test-db`; docs/testing.md, "The one migration").
- **No LiveView, no Gleam** anywhere (`guards_test.exs`). No
  `Phoenix.Component`; the shell is `AvelineWeb.Shell`, plain functions.
- **UI**: phone first. Screenshots at 390 and 320 portrait and 844x390
  landscape before you say a page fits. **Nothing may move or wobble when
  a control changes** (fixed heights, reserved widths, menus that float).
- **Tooltips** are `data-tip="..."` (`assets/js/tips.js`); never `title`.
- **Colours only through the semantic tokens**
  (`assets/css/parts/01-tokens.css`, one set: dark only), never a literal in a
  rule or an Elm view (`design_tokens_test.exs`; docs/design-system.md).
- **CSS/JS**: Tailwind v4 (`@import "tailwindcss" source(none);` plus
  `@source` lines; no `tailwind.config.js`); never `@apply`. Only the
  `app.js` and `app.css` bundles; vendor code is imported into them, never
  linked; no inline `<script>`. Fonts are self-hosted (`priv/static/fonts`).
- **Elixir**: HTTP is `Req`; no index access on lists; bind the result of
  `if`/`case`; one module per file; no map access on structs; no
  `String.to_atom/1` on input; predicates end in `?`; no new deps without
  the owner. Test helpers live in `test_support/`.
- **Tests**: no fixed sleep before an assertion (`bin/test-lint`); a test
  that waits is `@tag :slow`.
- **This machine is shared.** Use only the port and databases your brief
  gives you; never `pkill`/`killall`; kill only the listener on your port
  or a PID you started. No emojis; no new files a task does not need.

## Commands

```bash
bin/check --changed   # while you work: only the suites your diff touches
bin/check             # compile (warnings are errors), formatters, test lint, scripts, Elm, assets, mix test
bin/check --all       # plus slow tests, the scripts' own tests, the production release check, the advisory audits
bin/check --browser   # --all, then the browser smokes (playwright/lanes.txt) on PORT and fresh databases:
                      #   PORT=<4786-4789> AVELINE_DEV_DATABASE=aveline_<you> AVELINE_TEST_DATABASE=aveline_<you>_test
bin/check --smokes    # the smokes alone (same PORT and AVELINE_DEV_DATABASE)
bin/smokes-for -v     # the smokes your diff touches, and why
bin/merge N           # merge PR N into the trunk: bin/check (and the smokes it touches) on N merged with the
                      #   trunk in ../aveline-gate-merge, then a merge commit. --expect SHA: only that head
bin/gate              # the full gate (bin/check --browser) in ../aveline-gate; --commit SHA, --check SHA, --tip
bin/deploy            # gate the trunk's tip, ship it to AVELINE_FLY_APP (never `aveline`, the v1 app), verify;
                      #   --expect SHA, --dry-run (docs/testing.md, "Merging, gating, deploying")
mix setup             # deps, npm ci, Tailwind, a first asset build
AVELINE_DEV_DATABASE=aveline_v2_dev mix ecto.setup
PORT=4780 AVELINE_DEV_DATABASE=aveline_v2_dev mix phx.server
AVELINE_TEST_DATABASE=aveline_v2_test mix test   # MIX_TEST_PARTITION suffixes the name
cd assets && ../node_modules/.bin/elm make src/Main.elm --output=/dev/null
bin/smoke-dbs aveline_<you>                       # aveline_<you>_l1, fresh, for a smoke by hand:
PORT=4786 AVELINE_DEV_DATABASE=aveline_<you>_l1 node playwright/test-signin/test.js   # against your server
mix aveline.sign_in_link you@example.com [--create] --write   # a one-time sign-in link (no mail)
```

Dev mail is at `/dev/mailbox` (and `GET /dev/last-login` for a script);
`/dev/login-as/<username or email>?to=/path` signs this browser in.
`/dev/login-as` signs in an account that exists and never creates one
(404 on a fresh database): make the first with `mix aveline.sign_in_link
<email> --create --write`, then open the link it prints.

Branches: the trunk is named once, in `bin/lib/trunk`: `v2` for this work.
Branch off it, open a pull request into it; a pull request enters it only
through `bin/merge N` (never the web button, never a bare `gh pr merge`),
and a commit reaches an instance only through `bin/deploy`. A build agent
(a subagent writing code in a worktree) never merges and never deploys:
the deployer session does, with `bin/merge` and `bin/deploy`, each only as
docs/agents.md says (every deploy on an owner's card; the merge of a
member-originated change too). Never push to `main`, `v1` or `v2`. When
v2 replaces v1, `bin/lib/trunk` says `trunk=dev`, and `main` becomes the
shipped branch only `bin/deploy` moves.

## Where things are

```
lib/aveline/sign_in.ex           the sign-in doors (start, link, code, logout, rename, operator_link)
lib/aveline/sign_in/             rules (pure), signup_mode (pure), login_tokens and code_strikes (stores), secrets,
                                 context, pending, signed_in, login_token (schema)
lib/aveline/accounts/            username_rules and session_rules (pure), users and sessions (stores), reader, schemas
lib/aveline/workspaces.ex        the workspace doors (create, places, enter, set_default)
lib/aveline/workspaces/          rules, member_rules and member_refusal (pure), store and members (stores),
                                 member_doors (members, invites, roles), live (role changes to channels),
                                 logo_rules and logo_refusal (pure), logos (store), logo_doors (a workspace's logo),
                                 place, invite, member, member_event, logo_change, new_workspace, schemas
lib/aveline/limiter.ex           the rate limiter's process; limiter/rules.ex (pure), bucket
lib/aveline/slots.ex             how many of one kind of work a node does at once (docs searches, news counts)
lib/aveline/mail.ex, mailer.ex   the sign-in mail; mail/off.ex (no mail), mail/last_login.ex (dev)
lib/aveline/release.ex           operator tasks (dry runs unless write: true): migrate, doctor, sign_in_link,
                                 create_workspace, mint_deployer, grant, revoke, move_files, sweep_files;
                                 mix twins in lib/mix/tasks/
lib/aveline/boot_config.ex       the production settings, parsed and checked (pure); doctor.ex: the boot's self-check
lib/aveline/chat/                the Chat (lifted from the Workshop): store (every query scoped), people
                                 and agent_doors (the doors), rules, wire, json, text, image (pure),
                                 forms/, grids/ and reviews/ (rules + store; a review of a
                                 mock grid), archive/ (rules + store: the archive card and a
                                 thread's record; never an approval), bell/{rules,nudges}, news (every workspace's bell count), limiter, upload_slots,
                                 search_lines + search_lines/rules (an agent's searches shown in its thread: a table of
                                 its own, never a message; docs/api.md, "An agent's searches in a thread"),
                                 presence, scope, member
lib/aveline/cards/rules.ex       the approval card's state machine (pure)
lib/aveline/queries.ex, queries/ connections and saved queries (lifted from the Workshop): the doors; rules,
                                 address_rules (pure); connections, store (scoped), dial, guard, runner, runs
lib/aveline/docs.ex, docs/       docs (lifted from the Workshop): the doors; rules, commands, refusal, json,
                                 search_rules, pin_rules, sections (pure); version, tag, view (the facts); store,
                                 store/tags, search, views, links, pins (scoped stores), search_slots
lib/aveline/agents.ex, agents/   agent keys: by_key, mint_deployer; rules, builder_rules and refusal (pure),
                                 doors, builders (store), my_agent_doors ("My agent"), agent, request
lib/aveline/skills.ex, skills/   a workspace's skills, sent up by its deployer (docs/api.md, "Skills"): the doors;
                                 rules, frontmatter, refusal, json (pure); store (scoped); entry, command, plan,
                                 skill, listed, sync, request (the facts)
lib/aveline/releases.ex          the releases' doors; releases/rules.ex (pure)
lib/aveline_web/chat/            reply, conn; channels/ (user_socket, workspace_channel, me_channel: an
                                 account's own, where its bells may have changed)
lib/aveline/settings.ex          the instance's settings, read at the edge
lib/aveline/files.ex, files/     where file bytes live (FILE_STORE: database or an S3 bucket): keep/load (the
                                 one place the doors go through); rules, sig_v4, s3_request (pure); s3 and
                                 database (the two stores), store (rows), mover (move_files, the sweep)
lib/aveline/online.ex, online/   who is online (docs/api.md): the process that tells the workspaces; rules (pure), store
lib/aveline/photos.ex, photos/   a person's photo (docs/api.md): its doors; rules, jpeg (a JPEG rebuilt from its own
                                 parts), refusal (pure); store
lib/aveline/sweeper.ex           daily: spent sign-ins, old sessions
lib/aveline/vault.ex             encryption at rest (cloak, AES-GCM): connections' passwords
lib/aveline_web/router.ex        pipelines :browser, :papi, :papi_workspace, :papi_unknown, :agent, :api_unknown
lib/aveline_web/                 envelope, unknown, shell, title, who, small_body, body_limits (how long a body and how slowly, pure), body_clock (the clock on a whole body), session_cookie, doors, client_source, endpoint,
                                 plugs/{reader,workspace_door,force_ssl,agent_door,parsers,chat_body,body_end,
                                 chat_uploads,sync_json,owners_only}, source_key, controllers/ (api/chat, api/agent,
                                 api/skills, ...)
assets/src/                      Main, Route, Session, News (the other workspaces' unread, pure), Api, Api/{Auth,Workspaces},
                                 Page/{Home,NewWorkspace,Login,Invite}, Photo (the reader's own photo; Photo/Crop, pure),
                                 Zone (this browser's time zone, said to the server),
                                 Ui/{Shell,Topbar,Drawer,Chrome,TwoPane,SignIn,
                                 Username,Dialog,Focus,Logo,Person,Pin,Count,Field,TextArea} (Person: the one way a person is drawn; Shell:
                                 the plain bar or a workspace's frame; Topbar and
                                 Drawer: views over Workspace.Sections; Chrome: the drawer's state, pure;
                                 TwoPane: every section's rail and content)
assets/src/Workspace/            a workspace's page, lifted from the Workshop (docs/client.md): Page, Config,
                                 Sections (the one list of sections), Route, Api, Bell, Actor (who did it),
                                 PersonCard (who someone is, under a mouse or pressed in a thread;
                                 PersonHover: when the mouse opens it, pure), Online (who is, pure),
                                 Reading (what of the open thread is read, pure),
                                 SearchLines (an agent's searches as a thread's quiet lines, the fold; pure),
                                 SearchAddress (where one opens in the Search Desk),
                                 Skills (the repository's skills, read only), ...
assets/css/parts/                00-preamble, 01-tokens, 02-base, 03-shell, 04-signin, 05-workspace, 06-pages,
                                 07-person
assets/js/                       app.js (the Elm boot, the workspace's install), tips.js,
                                 photo/ (a photo opened and cut), person/ (the mouse on a person, their
                                 local time), workspace/ (the socket, the viewer, charts, paste)
priv/static/vendor/              echarts.esm.min.js and its NOTICE (imported only while a chart is on screen)
test_support/overlays.ex         the overlay catalogue (every overlay over the page, what opens it)
test_support/fake_s3.ex          a fake S3 that checks SigV4 and misbehaves on demand (docs/testing.md, "File storage")
test/                            aveline/ (pure rules, guards), aveline_web/ (doors through the routes)
playwright/                      the smokes test-signin, test-chat, test-docs, test-team, test-photos, test-online (test-*/test.js, listed in lanes.txt;
                                 lib/: browser, guard, frame), and workspace/: the workspace page's walk against
                                 its stub (test-only; docs/testing.md)
bin/                             check, test-lint, check-prod-release, check-hex-advisories, smokes-for,
                                 smoke-dbs, merge, gate, deploy; lib/ (trunk, worktrees)
docs/                            decisions (the owner's, by number), identity, api, agents (the aveline CLI's
                                 rules for a session), queries, testing, design-system, client, deploy (the runbook)
.claude/skills/                  this repository's agent skills (how-to; its README says what each is for): this file and docs/ win
```

## Not built yet

Nothing of the brief's nine pull requests: the first instance has been
deployed (d29e991), and the first migration is frozen.
