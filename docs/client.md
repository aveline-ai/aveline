# A workspace's page (the client)

`/w/<slug>` is a workspace's page: the Workshop's chat (amilner42/workshop
at 0.15.0, commit 36fd2db) lifted into Aveline as its own code and renamed
(`Workshop.*` -> `Workspace.*`). It talks to the server over the
Workshop's people's JSON wire, unchanged, under `/papi/workspaces/<slug>`
instead of `/papi/workshop`, and over the socket at `/socket` with the
workspace's topics. Aveline does not depend on the Workshop: nothing is
read from it at build or run time.

## What is where

| path | what |
|---|---|
| `assets/src/Workspace/Page.elm` | the page: `init`, `open`, `update` (with its `Out`: `NoOut`, `Go path`, `NotFound`), `view`, `subscriptions`, `leave`, `title`, `withConfig`; a port module |
| `assets/src/Workspace/Config.elm` | what the shell tells the page (below) |
| `assets/src/Workspace/Sections.elm` | the one list of the page's sections (below) |
| `assets/src/Workspace/Route.elm` | the page's addresses under `pageBase` |
| `assets/src/Workspace/Actor.elm` | who did it: a person or an agent, said plainly (below) |
| `assets/src/Workspace/Settings.elm`, `DeployerKey.elm` | the workspace's settings, a list of panels; the deployer's key, shown once (below) |
| `assets/src/Workspace/Api.elm`, `Http.elm` | the wire: decoders, encoders, requests, the `{ok, ...}` envelope, the one CSRF retry |
| `assets/src/Workspace/Bell.elm` | the bar's bell (a port module) |
| `assets/src/Workspace/Releases.elm`, `Form.elm`, `Viewer.elm`, `Text.elm`, `Markdown.elm`, `Found.elm`, `Time.elm`, `Icon.elm`, `Menu.elm` | releases; an agent's questions; the image viewer; words as text; time words; icons; the role type |
| `assets/src/Workspace/DocsPane.elm`, `QueriesPane.elm`, `Views.elm`, `Chart.elm`, `AgentPanel.elm`, `Camera.elm` | compiled, kept for later PRs: hidden by `Sections` (Docs, Queries, My agent) or not wired (the bar's camera) |
| `assets/tests/*.elm` | the Workshop's Elm tests, renamed, and Aveline's (`TraceTest`, `RouteTest`, `SessionTest`) |
| `assets/js/workspace/workspace.js` | `installWorkspace`: the socket, the scroll, the keyboard, the form stash, the viewer and charts installs |
| `assets/js/workspace/workspace_viewer.js`, `workspace_chart.js`, `workspace_camera.js`, `workspace_camera_size.js` | `<av-zoom>` (the viewer's stage), `<av-chart>` (ECharts, on demand), the composer's paste |
| `assets/css/parts/05-workspace.css` | the sheet (docs/design-system.md) |
| `priv/static/vendor/echarts.esm.min.js`, `ECHARTS-NOTICE.txt` | Apache ECharts and its notice, served at `/vendor/` |

## How the shell mounts it (`Main.elm`)

- `Route.fromUrl` gives `Route.Workspace slug at` for `/w/<slug>/...`
  when `Workspace.Route` names `at` and `Sections.shipped` shows it; any
  other address under `/w/<slug>` is the unknown page.
- The page is shown only to a member of that workspace (the shell's
  `<meta name="me">` and `/papi/me`: `Session.workspaces`); anyone else
  gets the unknown page, as does a 404 from its doors (`Out.NotFound`).
  While who is reading is not known the page is held.
- Inside one workspace the page's model is kept (`Page.open`); another
  workspace starts afresh (`Page.init`); leaving for a page of no
  workspace runs `Page.leave` (the socket's channels close).
- The bell (`Workspace.Bell`) belongs to the workspace on screen: started
  there, given the newest token, and gone (its lobby left) anywhere else.
  Its panel and the account menu are never open together.

## The frame (`Ui.Shell`, `Ui.Topbar`, `Ui.Drawer`, `Ui.Chrome`; decision 14)

Inside a workspace, from 768px, ONE top bar and no sidebar (the owner:
"keep screen space for each section"): the mark and the workspace's name
with a chevron (the switcher: the reader's workspaces, New workspace, All
workspaces), then the sections side by side from `Workspace.Sections`
(`Ui.Topbar`: Chat with its unread count, Releases with the live version,
then Docs, Queries, Team as each ships), the lit one the address's; at the
right end the bell and the account (the username; on it Settings, Log
out, Log out everywhere). Each section owns everything under the bar; no
bar of sections sits under it.

**The fit rule** (`Ui.Topbar.fit`, tested): every entry's width is known
before it is drawn (`tabWidth`: 7px a character at the bar's face, 25 of
padding, 30 for a count's room; measured against the browser by the stub
walk); the row's room is the bar's width less what its other parts
reserve (`budget`). Entries are taken in order while they fit; when some
do not, those that fit beside a "More" button stay and the rest go in
More's menu, More lit when the page is in it. This build's two sections
always fit; five (Chat, Releases, Docs, Queries, Team) fit from 820px, and
at 768 Queries and Team go in More.

Under 768px a slim bar (the menu button `#nav-open`, the workspace's name,
the bell), and the menu button opens the drawer (`Ui.Drawer`, `#drawer`,
`role="dialog"`): the switcher, the sections, Settings, the account. Focus
moves to the switcher, is kept inside (an edge on either side sends it
round), and goes back to the menu button when Escape or a tap beside it
closes it; choosing a section, or any move, closes it (`Ui.Chrome`, pure:
a message in, the state and one effect out). Which of the two frames is
drawn is Elm's reading of the window's width (the `width` flag and
`onResize`), so every control is drawn once, under one id.

## Every section's frame (`Ui.TwoPane`)

Every section uses the same two-pane frame (the owner: "the same
structure so the page is familiar"), built once: a **rail** of the
section's items and the **content** beside it.

- The rail is one width in every section (340px from 1024px), on the
  left; `side = RailRight` puts it on the right (one property).
- Its head (`TwoPane.head`) holds the section's primary action and its
  filter, one height everywhere (Chat: Show archived and New thread).
- Its rows are plain links marked `data-rail-row`; ArrowDown and ArrowUp
  move between them (`workspace.js`); the picked one is lit. Picking one
  changes the content alone, so the rail keeps its scroll and nothing in
  it moves.
- Nothing picked: `TwoPane.empty` says what goes there and offers the
  section's action. Releases shows the newest when none is picked.
- Under 1024px one pane at a time: the rail, then the content with its
  back arrow to the rail (`open`).
- `width = Whole` takes the whole width with no rail: the settings, "My
  agent", and a docs board (a board IS the list).

On it:

- **Chat**: the threads | the thread.
- **Releases**: versions, newest first, the live one marked | the
  release's words, its threads, who recorded it.
- **Docs** (`Workspace.DocsPane`, `Views`, `Found`, `Chart`, the lifted
  modules reshaped onto the frame, their logic unchanged): the rail's head
  holds Docs | Tags and New doc, then the search, the saved views as a
  compact switch (All docs, each view, + view) and the tags as filter
  chips; the rows are the docs, the orientation first ("Agents read this
  first"); a search's rows put the matched question first, then the title
  and the snippets, the matched words in `<mark>`. The content: the doc
  (its title, tags, version line: who wrote this version, PERSON with
  their role then or AGENT and for whom, when, History, the why; the body
  with its charts; Answers; Mentioned in), an old version with Restore,
  the history (every version's why, its writer and when), the editor (the
  source beside its preview from 1024px, Write | Preview tabs under it, the
  questions one a line, the why before Save). A view drawn as a board
  takes the whole width, its List | Board switch the way back.
- **Queries** (`Workspace.QueriesPane`): the rail's head New query; the
  rows the saved queries (name, what it answers, its connection, when it
  last ran, how many docs chart it). The content: the query (what it
  answers, who saved this version and why, the connection it runs on or
  that its connection is gone, the SQL, History, Edit, Delete, Run and the
  result: a table, the rows cut at the cap said so, a failure's words, a
  connection's queries off said so), its editor (name, what it answers,
  the connection to run on, the SQL, the why) and its history.

A **chart** (a fenced `chart` block naming a saved query) draws in a doc
and in a chat message (`Workspace.Chart`): the `<av-chart>` element loads
ECharts (`/vendor/echarts.esm.min.js`) only when one comes on screen.

Skills, when they come, use it the same way: draw a section through
`TwoPane.view` from `Workspace.Page` (`railView`, `contentView`), never a
frame of its own.

Outside a workspace (home, a new workspace, the sign-in pages, the
unknown page) the frame is a plain bar: the mark and the account menu.
- `/papi/me`, a sign-in or a log-out settles the page: the newest CSRF
  token, or the unknown page if the reader is no longer a member.

## The config (`Workspace.Config`)

```elm
{ csrf = session.csrf
, csrfRefresh = Just "/papi/me"
, apiBase = "/papi/workspaces/" ++ slug
, pageBase = "/w/" ++ slug
, topicPrefix = "w:" ++ workspaceId
, reader = { name = username, role = Owner | Member }   -- in THIS workspace
, deployerName = "the deployer"
, sections = Sections.shipped
, ownerName = Nothing
, agentSetup = ...                                      -- My agent's words (hidden until PR 5)
}
```

`reader.role` is the page's first word on who may answer a card; the
server's answers (`role` on the list and a thread) say it again and win.
`Config.defaults` is the tests': every section shown.

## The sections (`Workspace.Sections`)

One data-driven list, each entry its section, key (its entry's id
`nav-<key>`), label, route and icon: the top bar and the drawer are views
over it (`Sections.visible shipped`, `Sections.activeFor route`).
**Chat** (the Workshop's inbox: never called Inbox where a person reads;
`/w/<slug>` opens it), **Releases**, **Docs** and **Queries** are shown
(four fit the bar from 768px: no More). Team arrives with members (PR 7)
and its route. **My agent** (PR 5) has no entry: it is to be a panel of
the settings. A section not shown has no entry, no address, and the page
asks nothing of its server (the `#` picker's docs, views and queries
included).

Removed outright, not hidden: Telegram (not wanted) and the library's
skills (later), with their modules, routes, tests and sheet; the
knowledge base's old addresses and its truth/dispute lines (v2 never had
them).

## The settings (`Workspace.Settings`)

`<pageBase>/settings`, reached from the account menu (Settings above Log
out) and the drawer's Settings row: no section. One column of titled
panels in the order of `Settings.panels`, a list a later part adds to
(Members and invites, Connections, a danger zone) without touching the
layout:

- **Agents**: the deployer's key (`Workspace.DeployerKey`), an owner's:
  "Make or rotate the deployer's key", a confirm (a new key stops the old
  one at once), then `POST <apiBase>/agents/deployer`: the key, shown once
  with Copy, and the three lines that configure an agent until the
  `aveline` CLI learns these verbs:

      WORKSHOP_URL=<this instance's address>
      WORKSHOP_API_PATH=/api/workspaces/<slug>
      WORKSHOP_TOKEN=wsa_...

  The key lives only in the settings' model: leaving them, or "Done:
  forget it", loses it. A member reads that an owner manages the
  deployer (the server refuses a member the door anyway). Later this
  panel gains "My agent" (a builder's key).
- **Connections** (`Workspace.Connections`): the Postgres databases the
  saved queries read, each through a read-only login. An owner sees each
  (its name, what it is, host, port, database, the URL template with
  `<password>`, how many queries use it), adds one (name, what it is, the
  URL template, a write-only password, why), rotates its password (write
  only), tests it (the guard's findings as sentences: reached or why not,
  TLS, whether queries may run and why not, each warning) and deletes it
  (refused while a query names it). A member reads the names and hosts.
- **Account**: the username, and Log out everywhere (the shell's to do:
  the page's `Out.LogOutEverywhere`).

## The wire (PR 2's server; docs/api.md)

The Workshop's people's API at 0.15.0 (its docs/workshop.md "The API"),
under `apiBase`, every answer the `{ok, ...}` envelope, every request
with `x-csrf-token`. What the client reads of v2's additions is noted:

| request | |
|---|---|
| `GET <apiBase>?before=`, `GET <apiBase>?archived=all&before=` | the list (`role`, `me`, `shortcuts`, `threads`, `more`, `people`; also `workspace`, which the shell does not need: it has the name and role from `<meta name="me">`) |
| `GET threads/:id?before=` | a thread (`thread`, `pinned`, `messages`, `more`, `people`, `reactions`, `doc_events`) |
| `POST threads`, `POST threads/:id/messages` | a message: JSON `{text, client_ref}` or multipart with `images[]`; answers `{message, thread}` |
| `POST threads/:id/read`, `/title`, `/archive`, `/unarchive`, `/pin`, `/unpin`, `/agent` | |
| `POST threads/:id/forms/:form/answer` | `{answers}`; answers `{message, answer}`: the form's own message, answered (read), and the answering one (it arrives on the thread's channel too) |
| `POST messages/:id/answer` | `{answer: approve \| decline}`; answers `{card}` (the card's message) |
| `POST messages/:id/react` | `{reaction}`; answers `{message_id, reactions}` |
| `GET releases?before=` | `{live, releases, more}`; a release's `by: {kind, name}` says who recorded it (`kind` `deployer`, `builder`, or `user`; the deployer's name "Agent"; absent: the deployer) |
| `POST agents/deployer` | an owner's: `{agent, key, revoked}` (the settings' Agents panel) |
| `GET bell?before=`, `POST bell/read` | the bell's entries and count; `{items}` read, answers `{unread}` |
| `GET doc-links` | the `#` picker's docs, views, queries (asked only while Docs is shown) |

A 404 from the list or a thread (a thread id that names nothing, another
workspace's) is the unknown answer, and the page shows the shell's
unknown page (`Out.NotFound`), never an error line.

Images are fetched by the `url` each message carries.

The socket: `/socket` with `_csrf_token` as its connect param; topics
`w:<workspace uuid>:lobby` (`activity`, and the reader's own `read`,
`note`, `pinned`) and `w:<workspace uuid>:t:<thread id>` (`message`,
`card`, `status`, `thread`, `reactions`, `typing`, `doc_event`); the page
sends `typing` up the thread's channel. `workspace.js` joins only a topic
matching `^w:[0-9A-Za-z-]{1,64}$`, and leaves the old workspace's lobby
and thread before joining another's.

## Ports

| port | direction | module |
|---|---|---|
| `workspaceOpen : { topic : String, thread : Int } -> Cmd msg` | join the workspace's lobby and a thread (0: none) | `Workspace.Page` |
| `workspaceClose`, `workspaceScroll`, `workspaceFocus`, `workspaceTyping`, `workspaceViewer`, `workspaceGuard`, `workspaceStash`, `workspaceUnstash` | as the Workshop's (`workshop*`) | `Workspace.Page` |
| `workspaceIn : (Value -> msg) -> Sub msg` | channel events, scroll, paste, viewer, connection, stash | `Workspace.Page` |
| `workspaceBell : Maybe String -> Cmd msg` | the bell listens to a workspace's lobby (its topic prefix) or stops | `Workspace.Bell` |
| `workspaceBellIn : (Value -> msg) -> Sub msg` | the lobby's lines for the bell | `Workspace.Bell` |
| `workspaceCopy`, `workspaceCameraAnswer` | My agent's copy; the camera (both unwired today) | `AgentPanel`, `Camera` |

`app.js` installs them: `installWorkspace(app, csrf, { Socket })`, with
Phoenix's `Socket` from the Hex package in `deps/` (esbuild's `nodePaths`).
ECharts is a dynamic `import()` of `/vendor/echarts.esm.min.js` made only
when a chart comes on screen: never in the bundle.

## Who did it (decision 12)

`Workspace.Actor`: a person and an agent never look alike. A message's
group head: a person's name and role (OWNER or MEMBER), never AGENT; an
agent's name and AGENT: a builder as the server names it ("bo's agent"),
the deployer by `Config.deployerName` ("The deployer"). The status line,
the list's preview, the viewer's caption and a handover name the agent
the same way. A card's stamp ("Approved by ann", "Held by ann") and a
form's "Answered by ann" wear PERSON (only a signed-in person answers
either). A release says "Recorded by the deployer" with AGENT, or the
person with PERSON when the wire says so. `assets/tests/TraceTest.elm`
holds it.

## Deviations from the Workshop's page

- Classes, ids, custom properties, elements and storage keys `ws-` and
  `workshop-` are `av-` (the page's root `.av-chat`); ports and JS names
  `workshop*` are `workspace*`; the chat's section is labelled Chat.
- The deployer is named in its group head (the Workshop drew its chip
  alone).
- The bar's camera is not drawn (the composer's paste is kept).
- One scheme, dark: the viewer no longer pins its subtree dark.
