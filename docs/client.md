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
| `assets/src/Workspace/ConnectPanel.elm` | Connect agent: an owner mints or rotates the deployer's key, shown once (below) |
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
  there, given the newest token, and gone (its lobby left) anywhere else,
  where its slot in the bar is held, unseen, so the bar never moves. Its
  panel and the account menu are never open together.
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

One data-driven list, each entry its section, key (ids `av-tab-<key>`),
label, route and icon; the section bar draws it today and the sidebar
(decision 14, its own PR) will. **Chat** (the Workshop's inbox: never
called Inbox where a person reads; `/w/<slug>` opens it) and **Releases**
and **Connect agent** (an owner's gear; below) are shown. Hidden until
their PRs flip them into `Sections.shipped`:
**Docs** (PR 4), **Queries** (PR 6; today a column of Docs), **My agent**
(PR 5; the gear). A hidden section has no tab, no gear, no address, and
the page asks nothing of its server (the `#` picker's docs, views and
queries included).

Removed outright, not hidden: Telegram (not wanted) and the library's
skills (later), with their modules, routes, tests and sheet; the
knowledge base's old addresses and its truth/dispute lines (v2 never had
them).

## Connect agent

`<pageBase>/connect`, the gear at the section bar's end, an owner's alone
(a member has no gear; at the address they read one sentence, and the
server answers them the unknown answer anyway). "Make or rotate the
deployer's key", a confirm (a new key stops the old one at once), then
`POST <apiBase>/agents/deployer`: the key, shown once with Copy, and the
three lines that configure an agent until the `aveline` CLI learns these
verbs:

    WORKSHOP_URL=<this instance's address>
    WORKSHOP_API_PATH=/api/workspaces/<slug>
    WORKSHOP_TOKEN=wsa_...

The key lives only in the panel's model: leaving it, or "Done: forget
it", loses it.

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
| `POST agents/deployer` | an owner's: `{agent, key, revoked}` (Connect agent) |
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
