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
| `assets/src/Workspace/Page.elm` | the page: `init`, `open`, `update` (with its `Out`: `NoOut`, `Go path`, `NotFound`, `LogOutEverywhere`, `Gone`, `RoleChanged role`), `view`, `subscriptions`, `leave`, `withConfig`; a port module |
| `assets/src/Workspace/Config.elm` | what the shell tells the page (below) |
| `assets/src/Workspace/Sections.elm` | the one list of the page's sections (below) |
| `assets/src/Workspace/Route.elm` | the page's addresses under `pageBase` |
| `assets/src/Workspace/Actor.elm` | who did it: a person or an agent, said plainly (below) |
| `assets/src/Workspace/Settings.elm`, `DeployerKey.elm`, `AgentPanel.elm`, `AgentSetup.elm`, `Invites.elm`, `Connections.elm` | the workspace's settings, a list of panels; the deployer's key and "My agent", each key shown once with the CLI's line; the invite link; the connections (below) |
| `assets/src/Workspace/Logo.elm`, `assets/src/Ui/Logo.elm` | the settings' Workspace panel (the logo: upload, remove, who and when); a workspace's tile, drawn wherever a workspace is shown (below) |
| `assets/src/Ui/Person.elm` | a person, wherever one is shown: their photo, else their initial, and what opens their card (below) |
| `assets/src/Workspace/PersonCard.elm`, `PersonHover.elm`, `assets/js/person/hover.js`, `local_time.js`, `clock.js` | who someone is, under a mouse or pressed; when the mouse opens it (pure); where the mouse is; what their clock says (pure), and its element (below) |
| `assets/src/Workspace/Reading.elm` | what of the open thread is read, and where its pane goes (pure; "What is read") |
| `assets/src/Workspace/Online.elm` | who is online, as the lobby has said it (pure; below) |
| `assets/src/Zone.elm` | the reader's time zone, said to the server (a port module; below) |
| `assets/src/Photo.elm`, `Photo/Crop.elm`, `assets/js/photo/photo.js`, `picture.js` | the reader's own photo: the dialog (a port module); which square (pure); the browser's half; what a file is by its first bytes (pure) |
| `assets/src/Workspace/Team.elm` | Team: the members in the rail, the one picked, an owner's controls, Leave, the history (below) |
| `assets/src/Workspace/Skills.elm` | Skills: the repository's skills in the rail, Sync, the one picked read as Markdown (below) |
| `assets/src/Page/Invite.elm` | an invite link's page, `/invite/<token>` (below) |
| `assets/src/Workspace/Api.elm`, `Http.elm` | the wire: decoders, encoders, requests, the `{ok, ...}` envelope, the one CSRF retry |
| `assets/src/Workspace/Bell.elm` | the bar's bell (a port module) |
| `assets/src/Workspace/Archive.elm` | the archive card and an archived thread's head (pure but for its views; "The archive card") |
| `assets/src/Ui/Field.elm`, `assets/src/Ui/TextArea.elm` | the shared text boxes: one line, and many lines that fill their place or grow to a cap; the kind of words decides the keyboard ("Text fields") |
| `assets/src/Workspace/DocDraft.elm` | a doc's draft kept on the device, pure: its key, what is written and when it is forgotten, who takes it back ("Docs", "A doc's draft") |
| `assets/src/Workspace/Composer.elm` | the composer's rules, pure: how tall the box may grow, what gives way to a keyboard, what Enter says, the draft of each thread ("The composer") |
| `assets/src/Workspace/Releases.elm`, `Form.elm`, `Viewer.elm`, `Review.elm`, `Text.elm`, `Markdown.elm`, `Found.elm`, `Time.elm`, `Icon.elm`, `Menu.elm` | releases; an agent's questions; the image viewer; a review of a mock grid (its draft, keys and views); words as text; time words; icons; the role type |
| `assets/src/Workspace/DocsPane.elm`, `DocsMenus.elm`, `TagFilter.elm`, `QueriesPane.elm`, `Views.elm`, `Pins.elm`, `Board.elm`, `Chart.elm`, `Camera.elm` | Docs (its rail's two menus, the reader's pins; what filters it, and what a board's moves do, as plain functions) and Queries; the camera, not wired |
| `assets/tests/*.elm` | the Workshop's Elm tests, renamed, and Aveline's (`TraceTest`, `RouteTest`, `SessionTest`) |
| `assets/js/workspace/workspace.js` | `installWorkspace`: the socket, the scroll, the keyboard, the form stash, the viewer and charts installs |
| `assets/js/workspace/workspace_viewer.js`, `workspace_chart.js`, `workspace_board.js`, `workspace_camera.js`, `workspace_camera_size.js` | `<av-zoom>` (the viewer's stage), `<av-chart>` (ECharts, on demand), `<av-board>` (the hand on a docs board), the composer's paste |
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
- A role change (`Out.RoleChanged`) updates the reader's place in the
  session; a removal (`Out.Gone`: the lobby closed under the page, then
  the unknown answer) drops the place and goes home, where the page says
  "You're no longer a member of that workspace." once.
- `/invite/<token>` is `Page.Invite`: the server serves it only for a
  valid link (anything else is the unknown page), with `<meta
  name="invite">` (`{workspace: {name}, role}`; inside the app the page
  asks `GET /papi/invites/<token>`). Signed in: Join (`POST
  /papi/invites/<token>/accept`, `{workspace}`), then `/w/<slug>`.
  Already in: said so, with Open (the same door, which keeps the role).
  Signed out: the sign-in (`Ui.SignIn.withInvite`: `invite` rides on
  `/papi/auth/start`, with no `next`); the answer's `next` is
  `/invite/continue`, the same page for the invite the session carries
  (`GET /papi/invites/continue`, Join `POST
  /papi/invites/continue/accept`; a 404 is the unknown page). No token is
  kept past the page. Signed out it says "You've been invited to
  <name>. Sign in with your email to join it." (on a closed instance,
  "...with your account's email...": the link lets in only an account the
  instance has); the name is all the link tells a stranger.
- **The signed-out words follow the instance's sign-up mode**
  (`Session.signup`, from the shell's `<meta name="me">` `signup`: `open`,
  `invite` or `closed`; a shell naming none is worded as closed). The home
  page's line (`Ui.SignIn.lede`), the line under the email
  (`Ui.SignIn.note`) and "Check your email"'s line (`Ui.SignIn.sentLine`)
  take only the mode and whether this browser holds an invite link
  (`Ui.SignIn.mayJoin`), never the address, so the page after a submit is
  the same for an account's address and a stranger's. Where a stranger
  gets a mail too (open, or an invite held where invites let people in):
  "New or returning, it's the same..." and "We sent a link and a code to
  <address>."; where none goes: "Sign in with your email: we send a link
  and a code, no password." and "If <address> has an account here, a link
  and a code are on their way." The words per mode: docs/identity.md,
  "What a signed-out person reads"; their tests: tests/SignInTest.elm.
- A key shown once (the deployer's, a builder's) and a new invite link
  live only in the settings' model, and are dropped the moment the reader
  navigates, even to the settings again (`Settings.forgetShown`): never in
  a draft, storage or the address.
- The bell (`Workspace.Bell`) belongs to the workspace on screen: started
  there, given the newest token, and gone (its lobby left) anywhere else.
  What it shows is read; an entry it cannot draw (a newer server's kind)
  is marked read with the rest, so the badge never counts what opening the
  bell does not clear.
  Its panel and the account menu are never open together.

## The tab's title (`Route.title`, `AvelineWeb.Title`)

Inside a workspace the tab says the workspace's **name** (never its
slug; its first letter in upper case, in the tab only: "oskol" is
"Oskol", and a first character with no single upper-case form is left as
written), then the section, and no product name: "Oskol · Chat", "Oskol ·
Docs", so a narrow tab keeps what tells two workspaces apart. It is the
same on every address of a section: what is open there (a thread, a doc,
a query, a skill) is not in the title. The settings and "My agent" say
"Oskol · Settings". The name is never cut (the browser does that).

Two pure functions build it and agree, so the tab does not change when
the app boots: `AvelineWeb.Title.workspace/2` for the shell's `<title>`
(only a member reaches it: the door; anyone else gets the unknown page's
"Not found · Aveline", the same bytes as an address that names nothing)
and `Route.title` for the app, given the name from the session. While the
name is not known the app says "Aveline", as the server does at an
address under `/w/<slug>` no section owns. Outside a workspace: "Aveline"
(home), "New workspace · Aveline", "Log in · Aveline", "Join · Aveline"
(the server names the workspace: "Join Oskol · Aveline"), "Not found ·
Aveline". Tables: `assets/tests/RouteTest.elm`,
`test/aveline_web/title_test.exs`.

## The frame (`Ui.Shell`, `Ui.Topbar`, `Ui.Drawer`, `Ui.Chrome`; decision 14)

Inside a workspace, from 1024px, ONE top bar and no sidebar (the owner:
"keep screen space for each section"): the mark and the workspace's name
with a chevron (the switcher: the reader's workspaces, New workspace, All
workspaces), then the sections side by side from `Workspace.Sections`
(`Ui.Topbar`: Chat, Releases, Docs, Queries, Team, Skills, each its
word alone), the lit one the address's; at the
right end the bell and the account (the username; on it Settings, Log
out, Log out everywhere). Each section owns everything under the bar; no
bar of sections sits under it.

**One even row** (the owner: "start chat / releases etc where docs is and
they were all the same"). Every section is the same kind of tab, 4px
between each. The bar is drawn where a section's rail and its content
are side by side, and the row starts at the line between them: 8px right of the
rail's edge (348px), in every section, the settings and a board included,
so it never moves. The sheet does it with the frame's own width
(`--rail-w`, 02-base: the switcher's box is as wide as the rail, so a
workspace's name changes nothing). The switcher is at most 176px from
12px in, so it cannot reach the row.

**Every tab is its word** (the owner: "as big as needed to fit them, not
extra padding"; "I dont want any numbers in the top bar"): the label and
12px each side, nothing reserved. The top bar shows no unread
count and no version, so nothing in the row changes as news arrives. The
numbers are where they were: unread threads in the thread list and the
bell, the live version in the Releases section, and both on their rows
in the phone's drawer (`Ui.Drawer`, fed by `Ui.Topbar.counts`).

**The six always fit, and there is no More** (decision 17). The top bar
is drawn from 1024px only. There the row has 476px (the width less where
it starts, 348; the bell, 44; the account, cut at 120; the bar's padding
and gaps), whatever the workspace and the reader are called (the
switcher's box is the rail's width, the account's is cut), and the six
are drawn in 385px. Nothing chooses what fits: no fit rule, no More menu.
A seventh section, or longer words, would need the sum done again, and
the smoke would say so first (`rowHolds` at 1024: the row must end
before where the bell is with the longest account name).

Under 1024px (a phone, and any narrower window: the owner uses a desktop
and a phone, and a width between them gets the phone's bar, not a third
design) a slim bar (the menu button `#nav-open`, where the reader is and
the other workspaces ("The phone's bar: the other workspaces", below),
search, the bell), and the menu button opens the drawer (`Ui.Drawer`, `#drawer`,
`role="dialog"`): the sections, Settings, the account (and the switcher,
for a reader in one workspace only). Focus
moves to its first control (`Ui.Shell.drawerFirst`), is kept inside (an edge on either side sends it
round), and goes back to the menu button when Escape or a tap beside it
closes it; choosing a section, or any move, closes it (`Ui.Chrome`, pure:
a message in, the state and one effect out). Which of the two frames is
drawn is Elm's reading of the window's width (the `width` flag and
`onResize`), so every control is drawn once, under one id.

### The phone's bar: the other workspaces (`Recents`)

The owner: "I need to be able to switch workspaces without clicking the
menu on mobile", and of the picked mock, "maybe with 2 other logos though
ready to be quick opened ... and maybe just dont show anything if they've
only opened 1 space ever". So, under 1024px:

- A reader in two or more workspaces has the real switcher in the bar
  (`#workspace-button`, `#workspace-menu`: the one switcher, the desktop's
  keys and names, 44px high; its menu opens under the bar and keeps within
  the screen), and the drawer holds none. A reader in one workspace has
  the plain name with no caret (`#slim-name`), and the drawer keeps the
  switcher, which is where New workspace and All workspaces are for them.
- Beside it, up to two buttons (`a.av-hop[data-slug]`, 44px), each
  another workspace's tile with its unread count (the bell's badge, the
  same number its row in the menu has, from `News`: no socket of its own).
  One tap goes to that workspace's threads, as a row of the menu does; the
  bar's tiles changing places is the confirmation. Its name is "Switch to
  oskol, 3 new" ("Switch to oskol" with none; `Ui.Count.words`, the row's
  word).
- The buttons are held to the right, beside search (`.av-hops`), and the
  first (the workspace last come from) is the one nearest search, the
  second to its left. So the first is at one x whatever the length of the
  name on screen, with one button or two, before and after a tap: the same
  spot under the thumb goes between the last two workspaces, there and
  back. (On the right because that end of the bar does not move: the name
  on the left is as long as it is, and a second button, when there is
  one, takes the room toward it.) In the page they are in order, most
  recent first, which is the order a screen reader and Tab meet them.
- A double tap is one switch: for 400 ms after a tap the buttons take none
  (`Recents.Hold`: `Main` does not follow such a link while held, and
  `.av-hops.is-held` lets no tap through), or the second tap would land on
  the button now under the thumb and go straight back.
- A workspace earns a button once this person has opened it on this
  device. `Recents` is the rule, pure: the kept list is `[{id, at}]` (the
  workspace's id, when it was last opened), newest first, at most twelve
  (a workspace opened now is stamped at least one past the newest kept, so
  a clock once ahead does not pin old ones in front);
  `Recents.buttons` drops the one on screen and any the session no longer
  lists (left, or gone), and takes two. Opened only one ever: no button.
- `Main` notes the workspace each time the one on screen changes
  (`syncOpened`), and keeps the list in the browser under
  `av-opened-<the person's id>` (`Device.keep`; read back as the `opened`
  flag at the next load; removed at log-out with the rest, `Device.forget`).
  Two tabs: the last to write wins.
- A workspace left (or the reader removed from it) elsewhere: when `News`
  next answers without it (`News.missed`), `Main` asks who the reader is
  again (`/papi/me`, once as a workspace is first missed: an answer about
  other workspaces by name leaves it missed), and with the answer it goes
  from the switcher and the bar, with no reload. Only `/papi/me` is asked
  for this, never the news again; should that ask fail, the workspace is
  missed anew by the next answer without it, and it is asked again
  (`News.reasked`).
- The switcher's dot, on a phone, is lit only for news in a workspace with
  no button: a button says its own.
- Room: the name shortens first (an ellipsis); under 360px with two
  buttons it goes, leaving the tile and the caret. Search and the bell
  never shrink. From 360px there are 8px between the buttons and before
  search (2px and 4px under it); a count is drawn inside its button's box.

The top bar (1024px and up) has no such buttons: its switcher is the
rail's width, and the menu is one click.

## A workspace's tile (`Ui.Logo`) and the default workspace

Wherever a workspace is shown it has a small square tile: the switcher
(20px, beside the name) and each row of its menu, the phone's slim bar
and its buttons for the other workspaces (32px), home's cards (32px), the settings' panel
(64px). The tile is the workspace's logo when its place carries one
(`Session.Place.logo`, a version: the image is read at
`/papi/workspaces/<slug>/logo/<version>`, `Session.logoUrl`), else
(`Ui.Logo.tile`) the first letter of its name on one of the six people's
colours, chosen by the workspace's id (`Ui.Person.hue`, `Ui.Person.initial`; its own class, `is-tint-N`: only `Ui.Person` marks a person),
so two workspaces without a logo are told apart (the settings' panel
too, which says the letter stands in). Aveline's mark (`/favicon.svg`) is what an image that fails
to load becomes (`data-fallback`, a capture-phase `error` listener in
`app.js`). The box is one fixed square per size with the mark's rounding
and `object-fit: cover`, so nothing moves while an image loads or when
there is none. The plain bar's mark (the link home) is Aveline's, always.

A logo set or removed in the settings reaches the uploader's bar at once
(`Settings.LogoChanged` -> `Page.Out.LogoChanged` ->
`Session.withLogo`), and every other open page of the workspace through
the lobby (`activity`, `kind: "logo"`), with no reload; a page of another
workspace, or home, learns it at its next load.

Home's cards each carry one quiet control, a fixed 104px box: "Make
default" (`POST /papi/me/default-workspace`), or, on the default,
"Default" (pressed; the same control clears it). The switcher's menu
says neither the default nor the reader's role: home's cards do. The server opens
the default on a fresh load of `/` (docs/api.md, "The default
workspace"); the client only follows it after a sign-in whose `next` is
`/` (`Main.arrival`), and never when the reader goes home inside the app.

## News in another workspace (`News`, `Ui.Count`)

The owner: "have a notification badge with a number if that workspace has
notifications so you know to switch". In the switcher's menu each OTHER
workspace with something unread has the bell's own badge at its row's
right (`Ui.Count`: one look, one cap, "9+"; a screen reader hears "oskol,
3 new", the number whole); none at 0, and none on the workspace on
screen, whose bell says it. Closed, the switcher has a dot while any other
workspace has something, with no number (`Workspace.Menu.dot`; its
button's name ends "news in another workspace"). On a phone the switcher
is in the bar and has the same dot, lit only for workspaces that have no
button of their own there ("The phone's bar: the other workspaces").
Nothing moves as they come and go: the dot is drawn over the button, and
every row keeps the badge's room.

The numbers are `GET /papi/me/news` (docs/api.md). `News` is pure (an
event in, the state and at most one effect out; `Main` runs it) and says
when to ask: a second after a workspace is come to, as the switcher opens
(what is known is shown meanwhile), as the tab is seen again, and as the
server says where to look (`News.Live`: the socket's topic `me`,
docs/api.md "Live"), half a second to three seconds after, the same moment
for one reader: for every workspace when it cuts the minute's ask short,
else for that one alone. Two such asks may follow an
answer that soon, so news that is read at once goes at once; from the third
on eight to eleven seconds lie between, until a minute has been quiet. So a
page asks ten times in a busy minute at most and then some seven, two pages
stay under the door's twenty, and every sixth ask is for all (twenty
seconds after the last, should it go quiet before): whatever is said, a
number whose hint was missed is right again within a minute and a half,
as long as asks are answered. Five busy pages of one account go over the
twenty, are refused some, and slow down: a refusal (429, `News.Limited`)
is not a failure, so the pause that doubles does not; the page waits the
minute the server names and then asks about all, at the ordinary pace.
Going from one workspace to another (the phone's bar's buttons, the
switcher) while the last answer is cooling, or an ask is already due,
asks nothing by itself: the timer that runs is kept and its ask is for
all, so one who goes back and forth for a minute asks some six times, not
once a hop, and sees meanwhile the counts held, the bell of the workspace
gone from, and whatever a nudge brings (asked about within three seconds,
as ever). A nudge
stands until an ask sent after it has counted its workspace, so the last
one is always asked about; when nothing could be counted the pause doubles,
to about a minute and a half. (One workspace too slow to count, beside
others that are counted, is asked about at the plain pause for as long as
news comes there: at most half a second's statements each time. With
nothing else to count its failures lengthen the pause, and news in another
workspace then waits it out, about a minute and a half at most.) Should a hint be missed, every workspace is
asked about a minute after an answer, plus up to ten seconds that differ by
reader; after a failure twice as long each time, half an hour at most, and
nothing is said; after an answer that counted none, in eight seconds or so.
Never while the tab is hidden, outside a workspace, or by a reader with one
workspace. One ask is on its way at a time; when the reader has moved since it
was sent, the next follows a second after its answer. A workspace the
answer says `null` of keeps the number it had; one it does not name is one
the reader is no longer in, and its badge goes (its row stays until the
page is loaded again, and leads home, which says they are no longer a
member). The workspace just left keeps what its own bell said until an ask
sent after that is answered. Tests: `NewsTest`,
`ShellTest` ("news in another workspace"), playwright/test-team.

## A person's photo (`Ui.Person`, `Photo`)

**Shown.** Every person is drawn by `Ui.Person`, the one component: the
picture, the initial, what a photo that fails gives way to, and the card
under a mouse. A place that shows one is given the page's `faces`
(`Page.faces`: a name and photo as it read them in, the person as the page
knows them now out) and says who and how large, nothing more:
`Person.view size (faces known)`. `Person.still` is the same with no card
under a mouse: the reader's own in the bar, its menu and the photo dialog,
and the large ones on the card and on a member's page. A name beside a
picture opens the card by `Person.hovers`. No other file draws a person's `<img>`,
builds a photo's address or follows the mouse over one
(`test/aveline_web/person_component_test.exs` reads the source). One of a few
sizes: 18 in the thread list, 20 in the `@` picker and a doc's history
(`Actor.writerSeen`), 24 in the chat and the bar, 32 in Team's list, 34 in
the bell (whose note it is, the entry's `by`), 40 in the account menu, 96
on a member's page, and as wide as their card. A rounded square holds their photo, else the first letter of their
name now (`Person.initial`: the first character whole, so an emoji of
several code points, a flag or a joined family, is one and never half;
in capitals unless the capital is longer, as "ß" is) on one of six colours, picked by the account's id alone
(`Person.hue`): the same in every workspace, whoever joins or leaves,
whatever they are called. An agent keeps its round amber mark, so no
picture passes for one. The box is hidden from a screen reader: the name
stands beside it, or names the group.

With a photo the letter lies under the image, unseen, on a plain tile;
an image that does not load is marked `data-lost` (a capture-phase
listener in `photo.js`) and the letter on its colour shows; it is asked
for once more, 3 to 7 seconds on. The box is the same either way, so
nothing moves. Each photo is an image of its own, keyed by its address,
as a logo is: an image given another address would show the last person's
face beside the next one's name until theirs had come.

Whose photo is which comes from the workspace's people (`people`, with
every list and thread: `Page.faces`): someone no longer among them has
their initial, on messages they wrote too. Heard live as well: a lobby
`members` activity reads the list again. It may come before the reader's
own `left` when it is they who are out, so the unknown answer to that read
is taken as `left`'s is: home, with the one line.

**Live.** `activity`, `kind: "photo"` changes the person everywhere on
the page at once. It is a fact like the others (`Since.Photo`): a list or
a thread read before it was heard, or the answer to a save sent before it,
does not bring the older photo back. The account button outside the page
follows the page (`Page.ownPhoto`, `Main.samePhoto`), so it has no order
of its own to get wrong; on a page of no workspace there is no socket,
and it is the last answer's.

**Added and changed.** The account menu's "Add a photo" (or "Change
photo") opens the browser's file chooser at once, with no dialog before
it; the dialog opens with the file chosen. Any picture can be chosen:
what cannot be used is refused in the dialog, with its reason and "Choose
another". In order: over 20 MB; not a PNG, JPEG, WebP or HEIC by its
first bytes (`picture.js`, whatever its name); over 40 megapixels by its
header, before anything is decoded; then what the browser cannot open,
a HEIC in most of them said as that. An `<img>` decodes it, so a phone's
photo is the right way up, and it is drawn once, on white where it was
see-through, to a canvas of 2048 on its shorter side at most. The stage,
the two previews and the file sent all come from that canvas and one
square (`Photo.Crop`: pure, in the picture's own pixels, never off it,
from all of its shorter side to a quarter of that).

The square is framed by a mouse or a finger that carries the picture (held
outside the stage too), two fingers or the wheel that zoom on where they
are, the slider, and the keys while the stage has the focus, which it is
given (arrows, a fifth as far with Shift; `+`, `-`). Save draws the square
at 512 by 512 and sends it as a JPEG, the quality stepped down until it is
under 200 KB. While it is sent nothing in it moves; one that fails says so
and keeps the picture, the focus back on Save (it is given up after 70
seconds, past the server's own 60); closed by then, it still counts when it is done.
Escape closes the dialog and nothing under it (a phone's drawer stays);
the focus goes back to the account button.

"Remove photo" asks once, showing what will be there.

## A person's card (`Workspace.PersonCard`)

The photo large, their name and role here now, the time where they are,
since when they are here, who invited them, and "See in Team". Someone no
longer here: their initial, and "No longer in this workspace". An agent has
no card. One card, opened two ways:

- **Under a mouse**, resting on a person's picture or their name: at the
  head of their messages, as an `@name` in one, in the `@` picker, the bell,
  Team's list and a doc's history (the thread list has pictures alone). Not
  on the large photo of their own Team page, which is the same one.
- **Pinned**, by a press (a finger's, Enter) on their picture and name at
  the head of their messages, which are one button. Everywhere else a press
  is the row's: the thread, the entry, the member, the one picked.

It is drawn from the page's `people`, so it is whole as it opens, with
nothing to wait for, and goes on being true while it is open: a photo
changed, a role, or that they left. It stands beside them
(`PersonCard.beside`): at the right of the button or the row they are in,
at its left where there is no room, and in a narrow window under or over
them; so it never covers the one pointed at, which would close it, and open
it again. It is pushed there by empty boxes that shrink, so near the foot
of the window it is higher up and still whole, with nothing measured. In
the window's lower half its foot is level with theirs, so the way down from
them is free, and it ends over the composer (`Spot.floor`, the top of
`#av-foot`) wherever they are. Where there is no room for it over that
(440px) a mouse opens none; a press still does.
Under 600px wide or 500 high it is a sheet at the
foot of the screen, over a dimmed page.

A long name is cut at the head of the messages, so the role and the time
keep their places, and whole on the card. Someone who takes another name
has it at both as it happens (`members`, as above): a message is read with
the name of that time, and shown with today's (`Page.faces`).

**The mouse** (`Workspace.PersonHover`, pure; `hover.js` says where it is).
It opens after 400 ms at rest. Left, it waits 300 ms, so the pointer can
travel into it or back; there it stays. The row its person stands in is the
way to it, however slow: anywhere in that row counts as on the card. It is the row of the one whose
card is up (`data-at` on the card), never of a face only passed over. A rest of 150 ms on somebody else
swaps it, so one only passed on the way to it does not. A wheel that moves
them, a key (but a modifier alone), a press elsewhere and another address
close it at once, and it does not come back until the mouse itself moves: a
page that scrolls under a pointer at rest opens nothing, nor does a thread
list that sorts itself under one. It takes no focus,
traps no Tab, dims nothing and is hidden from a screen reader, which has the
press. A mouse's or a trackpad's only (`(hover: hover) and (pointer: fine)`,
`pointerType` mouse, not within a second of a finger), and only where the
card is no sheet. A press on the head pins it where it stands: the same
element, so nothing is drawn again.

**The time** is `<av-local-time zone>`: "3:42 pm local time", the day first
where it is another than the reader's ("Thu 1:10 am local time (9 h
ahead)"), how far ahead or behind only where the clocks differ. The
reader's browser works it out (`local_time.js`, by `Intl`, so daylight
saving is right) and turns it with the minute. No zone yet, or one the
browser does not know: no line.

**Whose zone.** A page says its own browser's (`Zone`, `POST /papi/me/zone`)
when it is not what the account has: as it opens, and as its tab is come
back to. So of two devices in two zones the one last opened or come back to
wins, and neither writes while it only lies open; one page says it once in
ten minutes at most. Nothing on the page waits for it, or tells of it.

**Who is online** (`Workspace.Online`, pure; docs/api.md, "Who is online").
The lobby tells the page, all of it as it joins and each change after;
nothing is read for it. `Page.faces` says it with the rest of a person, so
`Ui.Person` draws it everywhere and no place has a dot of its own: a green
dot over the picture's lower right corner, in its size, and nothing for
someone away. What rings it is cut out of the picture (a mask on the tile
and the photo), so the ring is the colour of whatever is behind. The card
has no dot and says "Online" or "Away" beside the role, and nothing until
it is known. `Person.spoken` says ", online" to a screen reader after the
name in the `@` picker and on Team; the thread list, the bell and a doc's
history do not repeat it, nor does the head of a message: the thread is read
out as it changes (`role=log`), and would say it once for each of theirs.
Their card says it there. The reader's own
picture in the bar and its menu has the dot by the same word of the
server's. An agent's mark has none: its presence is another thing.

A page behind another tab whose socket drops (a deploy) calls the server
again too, so its reader stays online for what is left of their ten minutes:
what it says as it is back is when it was left, never that it is looked at.
It calls less often than one on the screen, at times that differ
(`assets/js/workspace/reconnect.js`, pure), and at once, within a second by
chance, when the browser says the network is back. It reads again what it
missed, as any page does that comes back, and marks none of it ("What is
read").

Pinned, the focus goes to the card, stays in it (`Ui.Focus.trap`, the drawer's
too) and goes back to the button. Escape or a press beside it closes it;
so does any other address. Nothing under it moves.

## Every section's frame (`Ui.TwoPane`)

Every section uses the same two-pane frame (the owner: "the same
structure so the page is familiar"), built once: a **rail** of the
section's items and the **content** beside it.

- The rail is one width in every section (`--rail-w`, 340px, from
  1024px), on the left; `side = RailRight` puts it on the right (one
  property; no section uses it, and the top bar's row assumes the left).
- Its head (`TwoPane.head`) holds the section's primary action and its
  filter (Chat: the views' menu, Search and New thread; "The threads'
  views").
- **One line under the heads.** The rail's head (`.av-col-head`) and the
  content's (`.av-head`: a thread's, a doc's, a release's, a member's)
  take their height (`--head-h`, 60px) and their bottom border from ONE
  rule in the sheet (05-workspace, "The frame's heads"); neither says its
  own, so the two lines are one line across the page. A head is never
  taller than that: a title and its status line both sit inside it, and a
  second row (Docs' filters, a thread's pinned line) goes under
  the line. A content with no head (nothing picked, Team's history, a list
  still loading) gets a blank head from the frame, so the line crosses the
  page there too. Under 1024px, one pane at a time, there is no line to
  meet, and the rail's head alone on the screen is the compact 52px it
  was. A new content's head is an `.av-head`; never give a head a height.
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
  modules reshaped onto the frame): the rail's head is titled by what the
  list shows, All docs or a saved view, and the title is the views' menu;
  beside it the magnifier (`#av-docs-search`, a link to
  `<base>/search?in=docs`, with `&tag=` the list's first tag when it is
  filtered: the Search Desk set to docs; Docs has no search box of its
  own) and New doc. Under the line, outside the list's scroller,
  Filter, then what is on ("What filters the docs", below); the
  rows are the docs, the reader's pinned ones first ("Pins", below), then
  the orientation ("Agents read this first"). The content: the doc
  (its title, tags, version line: who wrote this version, PERSON with
  their role then or AGENT and for whom, when, History, the why; the body
  with its charts; Answers; Mentioned in), an old version with Restore,
  the history (every version's why, its writer and when), the editor (the
  source beside its preview from 1024px, Write | Preview tabs under it, the
  questions one a line, the why before Save). A view drawn as a board
  takes the whole width under the same title and menu, its List | Board
  switch the way back. The tags have a page of their own (Filter's Manage
  tags) in the rail's place, with a way back to the docs it came from.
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

- A plot (line, bar, combo) is as tall as its width suits, about 16:7,
  never under 280px nor over 440px (CSS container units on the figure),
  and its box keeps that height while it waits, once drawn, on Run again
  and on a failure: nothing under it moves. It redraws to its box when the
  box changes (a `ResizeObserver`), without animation.
- In the chat, a message that draws a chart (`has-chart` on its group,
  row and bubble) takes the conversation's whole column, its text first;
  the group's other messages keep their width. On a phone the bubble
  starts under the avatar. Its plot is never taller than the thread shows
  at once (a phone held sideways).
- Date ticks thin out to the width: a label that would overlap another is
  not drawn (ECharts' `hideOverlap`), and a day close enough to a month's
  first to touch its name ("29Oct") is left out (`timeLabel`). The legend
  wraps, and the plot starts under its rows.
- A doc's page and its history read at Aveline v1's doc width
  (`--av-doc-measure`, 1144px: v1's `.doc-layout`, 1200px less its 28px
  sides), with 28px each side when the pane is narrower.

A message's words are text, never markup (`Workspace.Text`): `backticks`
are code, addresses links, and `**words**` bold (the one piece of
Markdown's emphasis a message keeps, since agents write it); anything else
is drawn as written.

- **Team** (`Workspace.Team`): the members | the member picked.
- **Skills** (`Workspace.Skills`, below): the rail's head Sync (or who
  asked), the rows the skills by name, its foot the last sync | the skill
  picked, its `SKILL.md` as Markdown.

A new section uses it the same way: drawn through `TwoPane.view` from
`Workspace.Page` (`railView`, `contentView`), never a frame of its own.

Outside a workspace (home, a new workspace, the sign-in pages, the
unknown page) the frame is a plain bar: the mark and the account menu.
- `/papi/me`, a sign-in or a log-out settles the page: the newest CSRF
  token, or the unknown page if the reader is no longer a member.


### What filters the docs (`Workspace.DocsPane`, `DocsMenus`, `TagFilter`)

The rail says the truth about its list: the title, the chips and the
counts are read from the model (`viewSlug`, `filter`), never from
the address, so a doc opened from a view still has the view's name over
the list. Only an address that names a view (`/docs?view=<slug>`) or All
docs (`/docs`) changes the view, and a change starts clean: no tag. Views are in the address, the tags added on top are not; a doc's
address loaded afresh is All docs.

The rail and its rows are always of one filter. A view's list names the
view as it is now (`view`), and the rail goes by that; when the views are
asked again (their menu opened, a view or a tag saved) and the one shown
has changed, or is gone, its list is asked again too, the rows dimmed
until it answers. A view that is gone is "No such view".
A list that did not come says why, with Retry unless it was refused for
what it asks (asked again, it would be again); the view shown, picked
again, asks it again too.

- **The views** (`#av-views-button`): All docs and each view with its
  count, a board marked, New view, and Edit view on one. A `menu`: the
  arrows, Home, End and a first letter move, Enter or Space goes, Escape
  and Tab close. The view shown, picked again, drops what was added. A
  view picked gives the focus back to the title; New view and Edit view
  give it to the form's name.
- **Filter** (`#av-filter`, its number the tags on): a box to find a tag
  over the tags by scope, "Other" last. What was on when it opened leads
  ("On"); a tag picked since keeps its place, and the list stays open.
  Opening it asks the tags again, so one made elsewhere is there. It has
  no numbers, and any tag can be picked whatever is on: what finds nothing
  says so, with Clear. Ticks of one scope stack, any of them; scopes and
  tags without one are all asked (docs/api.md, "Filtering by tags";
  `TagFilter.asked`), in a view's settings too. A doc itself carries one
  tag a scope, so in its editor a tag takes the place of another of its
  scope (`TagFilter.wear`). What every doc of the view shown carries is on
  and stays on; one of several its scope may be can be picked, and narrows
  it. Both say "in this view". Sixteen tags at most: with that many on, the
  list says so and only those can be pressed. A finger that opens it leaves the box, and so the keyboard, alone.
- **What is on**: a chip a tag, wrapping, a press takes it off; several of
  one scope are one chip, "status: open or done", each value taken off by
  itself. So chips side by side are all asked. Then "5 of 30 docs", Save
  as view and Clear (the tags). The number came with the
  rows under it. A view's own tags, "edited within 30 days" and its
  order stay in sight before them, plain, as nothing here takes them off; with nothing
  added, they, how many docs, and List | Board when it groups.
- **Save as view** is always a new view: its form starts with the view's
  settings (its layout too) and the tags added on top, and shows the same
  docs: of a scope in both, the tags in both (`TagFilter.both`). With none
  in both no doc is shown and no view could say why, so it is not offered.
  Changing the view itself is Edit view. Left as it came, the form is dropped; once anything
  in it is changed it is kept, as every view's form half typed is, until
  it is saved or the page is loaded again. Save as view then never writes
  over it: the form says "You had started this view." and offers to start
  from what filters the docs now. A save answered after another form is
  opened is for its own form: the one open keeps its words.
- **A view's order** (Newest first, Oldest first or Title, in its form) is
  said with what is on ("oldest first", "by title") and on its board
  ("Grouped by ticket, oldest first"). Newest first is every list's own,
  so it is not said.
- A menu closes on a press outside (a clear layer over everything),
  Escape, the focus leaving it, or another address, and the focus goes
  back to its button. Each hangs over the list, so opening one moves
  nothing; where the rail is short (a phone on its side, its keyboard up)
  the tags slide up over the head.

The counts are the server's (`counts=1`, docs/api.md), so they hold past
the page of 50; without them (an older server, or a count that failed) the
rail leaves them out.

### Pins (`Ui.Pin`, `Workspace.Pins`)

A reader pins threads, docs and saved views for themselves; nobody else,
and no agent, sees it. One control everywhere (`Ui.Pin`): a pushpin, hollow
while off, full and brighter while on, "Pin" or "Unpin" in its tooltip and
its name, its state in `aria-pressed` (in a menu `aria-checked`). On a row
it is there when the row is pointed at or focused, faintly always under a
finger, and always while on, in room the row keeps for it; beside what is
open it is always there.

- **The docs list**, All docs with no search and no tag on: the pinned
  lead, with no heading, as the chat's pinned threads do, then the rest in
  the list's order, the orientation first in it. They come with the list's
  first page (`pins`), so nothing moves after the first paint; one that is
  pages away is among them at once, and is not drawn again when More
  reaches it. Unpinned, it goes back to its place, which may be past the
  pages here. Unlike threads, which stand by their last message, pinned
  docs stand in the order they were pinned: an edited doc keeps its place.
- With a search, a tag or a view on, the order is the list's own; a pinned
  row still shows its pin. The rows change places with the answer, not
  with the first key typed (`led`).
- **The views menu**: All docs, the pinned views in the order pinned, then
  the others. Right goes from a view to its pin, Left back, Up and Down go
  down the pins, Enter or Space presses it and the menu stays open with
  the focus on the same view, wherever it is now. **The menu's button
  has keys too** (`DocsMenus.onButtonKey`, shared with the threads'
  views menu): closed, Down or Up opens it; open, every key the menu
  takes but Space does what it would in the menu, so a key pressed after
  it opened and before the focus is in it (a frame; more on a busy
  machine) is not lost. What is drawn decides which: in the instant
  before the open menu is drawn the arrows are taken and the other keys
  (Escape, Home, End, a letter) are still the closed button's, which does
  nothing with them.
- **A doc's draft** (`Workspace.DocDraft`, pure; `Workspace.DocsPane`):
  an editor's words (the title, the text, the answers, the why, the
  tags, the version they began from and when they were last written)
  are kept on the device as their person types, under a key of the
  workspace, the person and the doc
  (`av-docdraft-<workspace>-<person>-d-<doc>`, `-n` for a new doc), and
  asked back when the editor opens with nothing of this visit's in it:
  after leaving it, after a reload. The rules:
  - **The line.** An editor holding a draft from before says so over the
    title: "Your draft, kept on this device." (with "3 wk ago" once it is
    more than a day old, `DocDraft.old`) and **Discard draft**.
  - **Close keeps it.** The editor's X leaves as Back does: a draft with
    words stays, here and on the device, and its label says so ("Close.
    Your draft is kept"). Only Discard draft drops one, and it offers
    **Undo** ("Draft discarded. Undo") for as long as the editor stays
    open and untouched; Undo puts every word back, on the device too.
  - **Save** forgets the draft only when the editor holds exactly what
    was sent (`DocDraft.after`). Words typed while the save was on its
    way (the boxes are never locked) stay in the editor as a draft begun
    from the version just saved; a new doc's become that doc's draft.
  - **The doc moved on** since the draft began, whenever that happens
    (read back after a reload, or with the editor open while an agent or
    another person saves): the line says from which version to which,
    that it cannot be saved as it is (Save then sends nothing: it puts
    the focus on "Keep my words", which brings the line into view, as
    does a save the server refused), and gives two ways on: "Read v2" (the doc's
    page; the draft stays) and "Keep my words on v2", which the line
    says will make saving replace v2 with the draft: it sets the draft's
    base, so that save is the person's own choice. The doc is read again
    when the lobby says it was saved and when a save is refused for it,
    so the line always names the real latest version; it is the one
    message (the newer-version notice and the refusal's words give way
    to it). An editor nothing was typed in simply follows the doc. A doc
    deleted meanwhile reads "This doc was deleted. Your draft is kept:
    copy what you need."
  - **The doc's page says so**: Edit reads "Edit draft" when a draft of
    that doc is kept, in this visit or on the device (asked as the page
    opens).
  - **Discard draft is offered only with the saved doc at hand** (not
    while it is being read again, nor when that failed): there is always
    a version to show in the draft's place, and an Undo.
  - **The guard** (`Context.guard`, the browser's "leave page?"): only
    for words the device did not keep. Every write is answered
    (`stash_wrote`): kept, or not (storage full or blocked, a draft too
    long, nobody known to keep it for). Words it did not keep are
    guarded and the line says "Your draft is not saved on this device:
    storage is full or blocked."; words it keeps are never asked about,
    in the editor, after Close or on a reload.
  - **Nothing is written before the device has answered** for that doc
    (`answered`): a key typed in the frame the editor appears cannot
    overwrite a draft not yet read. When the answer comes both are kept,
    the draft first (`DocDraft.joined`).
  - **Tabs**, as the composer: a tab writes only on its own person's
    act. The one thing heard is a draft going from the device (saved or
    discarded in another tab; `DocDraft.gone`): an editor showing that
    draft and not typed in here reads the saved doc again; one typed in
    writes its own words back, so its line stays true and a reload has
    them (its save is refused if the doc moved, with the line's ways
    on). That cannot go round: a write is never heard, only a removal,
    and what is written back is never nothing.
  - Forgotten at log-out (`app.js`). A draft over 400,000 characters is
    not written (the copy before it stays).
- **What is open**: a doc's pin is beside Edit, and in an old version's and
  the history's head; a view's beside its name, over a list or a board. A
  deleted doc and the editor have none.
- **A press** shows at once, the focus going with the pin and the list
  staying scrolled where it was. One ask at a time for each thing, the
  last press the one that holds (`Workspace.Pins`, pure: what the server
  said, with what is pressed and not answered over it). Refused or lost,
  it is back as it was, the focus still on its pin, and a line at the foot of the page says why
  (`#av-pin-said`), for threads too. The reader's other tabs follow by
  `doc_pinned`, on their own channel.
- **Answers come in any order** (`Workspace.Pins`): each press asked, each
  answer taken and each `doc_pinned` is counted, every thing has the number
  it last changed at, and a read of the list, a doc, its history or the
  views carries the number from when it was sent. So a read sent before a
  press and answered after it undoes nothing, and between two tabs pressing
  opposite ways the lobby's word, heard after the ask, beats the answer.

### Moving a card (`Workspace.Board`, `<av-board>`)

A board's card is moved to another column by hand or by its **Move to**
menu, by anyone who may edit a doc. The doc's tag of the board's scope
becomes the column's ("none" takes it off); every other tag stays. It is
a version of the doc, "Moved to ticket:doing", by who moved it (`POST
docs/:doc/move`, docs/api.md, "Moving a doc").

- **By hand**: `<av-board>` (`workspace_board.js`) says what the pointer
  does, `Workspace.Board.hold` decides what it means. A mouse lifts a card
  once it has moved a little; a finger by holding still 300 ms, so one
  that moves at once scrolls. Its place is a gap, the column under it is
  marked and named on the card in the hand, and near an edge the board
  scrolls sideways and its page down. Escape, leaving the window or letting
  go outside puts it back. A click is still a click.
- **Move to** (`#av-move-<slug>`, beside the title, quiet until the card
  is hovered or focused, always there under a finger): a `menu` of the
  columns, the one it is in ticked. The focus goes with the card. Under
  1024px the columns are stacked, so this is the quick way to one far
  down; by hand a card goes there by the edge's scroll.
- **At once, then for sure**: the board kept is the server's; what is
  drawn is that with the moves not answered made on it, so one that fails
  is left out and its card is back, a line saying why. A card has one move
  at the server at a time; a later one waits, and goes straight to the
  last column asked for. `from` is sent with each, so nobody's move is
  written over: the line says where the card is instead. Another view's
  board of the scope shows a move not answered yet too, and goes on from
  it. A column's next page asked for before a move is asked for again once
  the moves are answered, as they shift where it starts. The tab asks
  before it closes while a move is unanswered. The line goes with its
  board; a move that fails after that is said on the next one.
- **Where it lands** is the view's order: newest first puts it on top,
  oldest first at the bottom, title among the titles. Nothing is ordered by
  hand. In a column with more to load, the bottom is the last card shown,
  over More: it goes to its own place, after them all, once they are
  loaded, and behind More when the board is read again before that.
- A view that itself asks for tags of the scope loses a doc moved to a
  column it does not ask for: that column says "not in this view" in the
  menu and in the hand, and the line says the doc left.

### A board follows (`Workspace.Follow`)

A board up follows what anyone writes, a person or an agent, within about
a second: a doc made, edited, moved, retagged, deleted or restored, a tag,
or the view itself. Nobody is told; the cards glide.

- **The signal** is the lobby's `activity`, `doc` or `docs` (docs/api.md,
  "Live"). Nothing it says is drawn: the board is read again, each column
  as far as it is shown (`rows=`, `Board.asFar`), and the answer takes the
  board's place. Nothing is kept from before, so no card is missing, gone
  or there twice. A column here whole is asked to the end of its last
  page, so one more doc does not put another behind More. Past 220 docs a
  column goes back to 220 and More (and past 1,000 over the first pages,
  all columns together).
- **How often.** What is heard is gathered for 250 to 750 ms (by the
  reader's name, so a workspace's pages do not ask in one moment), then the
  board is read once, then not again for 3 s; what was heard meanwhile is
  one more read. So twenty docs in a burst are one or two reads, and a
  board is read 20 times a minute at most, however much is written. One
  read at a time; a tab nobody sees, or one with another section open,
  reads nothing until the board is looked at.
  A read is a list query a column and a count: 4 columns of a workspace
  of 2,000 docs take under 10 ms of the server, the most first pages there
  can be (50 columns, 20 cards each) 50 to 75; three columns shown to 220 docs each add
  5 ms or so.
  A tag or a view written reads the tags and the views too.
- **A read that fails** is made again, the board here staying: 3 s after,
  then 6, 12, 24, 48 and 60 s after each other, each up to a quarter
  longer by who reads. A board whose first read failed, and the views,
  the same. The lobby joined again ends the waiting.
- **Never under the hand.** While a card is pressed or held, its menu is
  open or a move is unanswered, nothing is asked for, and an answer already
  on its way is not drawn: it is asked for after.
- **One's own move** is on the board already: its version is known from its
  answer, and hearing of it asks nothing.
- **What stays**: the board's element and so where it is scrolled to, the
  columns opened, the pages loaded by More, and the focus, which goes with
  its card. A view changed (its name, order, tags) keeps its board up; one
  grouped by another scope now is another board, and one deleted says so.
- **After a drop.** The lobby joined again (a lost connection, a laptop
  woken) counts as something heard, as what was said meanwhile was said to
  nobody. A laptop's dead socket is noticed by its heartbeat, every 30 s,
  or sooner when the tab is looked at.
- **The first join.** The page asks for what it shows at once, without
  waiting for the socket, so something may be written after the server read
  the board and before the lobby is joined, and is said to nobody. A board
  on its way as the lobby joins is therefore read once more when it is
  here. One not asked for yet (the views are still on their way, and say
  whether it is a board) is asked for after the join, and read once. The
  views, the tags and the list are read once either way.
- **With no board up** what is heard is remembered: the next address reads
  the views again, so a view changed while a doc was read is drawn as it is.
- **The docs list does not follow**: it is in sight beside what is read,
  and its rows would move under the pointer, with the pages loaded by More
  to lose. It is asked again when it comes back from behind a board that
  heard something, and by a search, a filter or a view picked, as ever; its
  "5 of 31 docs" is of the rows shown, so it stays with them. The views
  menu and the filter's tags read their counts each time they open. A doc
  open says a newer version exists, as before, and nothing else.

A dragged file is taken only where an image can be sent: in a thread, or
a new one being written, the pane says "Drop images". Everywhere else it
shows nothing, and a drop does nothing (the browser would open the file
and leave the page). A doc's editor takes no image, dropped or pasted.

### From one workspace to another (`Page.receive`, `Bell.receive`)

Each page of a workspace has a number of its own (`Config.visit`), new
each time one is come to, and everything it asks for goes out under it
(`Main.chatMsg`, `bellMsg`; `Config.from`). So an answer, a port's word or
a file picked that comes after the reader has gone on to another workspace,
or left and come back, is dropped, whatever section asked: a section needs
nothing of its own for it. A write that failed there is not lost silently:
the page here says "In acorn, a doc was not saved." and why, in the line a
failed pin is said in; a section with a new write adds it to its `lost`.
A key or an invite link made there is shown once and now never: it is said to
be made, not what it is (`Http.unshown`). A workspace left, or its new logo,
reaches the switcher all the same (`Page.behind`).
`workspace.js` passes on nothing of a channel that was left.

### A read that was overtaken (`Workspace.Since`)

A list or a thread is answered as it was when the server read it, and can
land after the page has heard of something newer. So each read carries a
number from when it was sent, and each fact has the number it last changed
at, heard live or done here: the reader's role, a thread's title, status,
pin, archive, unread count, newest line and agent, a message's card and
reactions, a person's photo. An answer is taken but for what changed after it was asked; one
older than an answer already taken is dropped. What was heard of a thread
the page did not hold yet has nothing to be kept on: that read is sent once
more. A new live word that changes a row says so with `Page.changed`.

Two things are known without a row: whether a thread was archived or brought
back, and the lines heard in it. A row's unread count is the read's, and the
lines heard above its `last_message_id`; a line a list already has is not
counted again. When the lobby is joined again after a drop, the list is read
once more: what was said meanwhile was said to nobody.

### What is read (`Workspace.Reading`)

A reader at the bottom of a thread reads what comes, as it comes; one who
has scrolled up has it counted under them ("3 new messages") and reads it at
the bottom. **Nothing is read by a page nobody is looking at.** Behind
another tab the pane stays where it was left, and what comes live, or is read
again after a drop, is counted under it; so it is unread, and rings, on every
page of theirs. Looked at again, or read again after a drop while it is looked
at (a phone's page is, before its socket is back), the pane goes to the bottom if all that came
fits on the screen with the last of what was seen, and it is read. If it does
not, the pane stays: the first that was missed comes next, the count says how
many, and they are read at the bottom. One scrolled up stays too, and the
older messages on the page with them (else a thread read again is its newest
page alone). (So much missed that the thread's
newest page has nothing of what was here: the bottom, as a thread opens. What
came live between two drops, the first one's read lost, does not count as
here.) The same holds for a thread opened behind another tab, for a reaction to the
reader's own words, and for the bell's panel, whose entries are marked once
somebody sees them. What they write themselves the server reads as it is
written, and all before it. A release and a doc have no such mark. A page
left while its pane glides down to a message just read has the glide end at
once, on that message: its end, later, would have set the pane under what
came since (`assets/js/workspace/workspace.js`).

**A thread opened at a message a search found** (the Desk's Enter, a
`?found=` address) is not at its end, so it is not read
(`Reading.Sought`): what the reader has not read of it (the page's
`thread.unread`) is counted under the pane as for one who has scrolled
up, and read when the end is reached (the pane, brought to the message,
says where it is: `scrolled`). One with nothing unread opens as before.

The older messages kept are read again after the newest page, a page at a
time, each put in place as it comes: a card answered meanwhile says so, a
message that left goes, and what is on the screen does not move
(`workspaceScroll "keep"`, for browsers that do not see to it themselves).
Each of these reads, and "Earlier", has its number in the open thread
(`again`, `older`), and only the answer with that number is taken: not one
for a thread left, nor for the thread as it was before another drop. An
answer to a card that the server refuses has the card read from the page it
ends, however far back, so a button that is out of date goes as it is
pressed. A quiet doc line is not read again.

The thread's row in the list has the count of the button under the pane: 0
only once it is read.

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
, slug, origin                                          -- the CLI's line: aveline login --api-url <origin> --workspace <slug>
}
```

`reader.role` is the page's first word on who may answer a card; the
server's answers (`role` on the list and a thread) say it again and win,
and so does a `role` event on the reader's channels (a promote or demote
by an owner): card buttons, Team's controls and the owners' panels come
and go with no reload.
`Config.defaults` is the tests': every section shown.

## The Search Desk (`Workspace.Search.*`)

One search for the workspace, in one place (the owner: "one good smooth
central search with easy ways to get there and removing the search
bar"). It searches docs, threads, every message and the skills
(docs/api.md, "Searching everything"). The thread list's and Docs' own
search boxes are gone; each has a magnifier in its head, beside New
thread and New doc, that opens the Desk set to its kind
(`#av-threads-search`, `#av-docs-search`: an icon button with the key
in its tip, so nothing there looks like a box to type in), and so has
the Skills page, beside Sync (`#av-skills-search`, `in=skills`).

**The modules.** Pure rules, each with tests (`tests/SearchDeskTest.elm`;
skills, `tests/SearchSkillsTest.elm`):
`Search.Address` (the address), `Search.Select` (what is selected, the
keys, keys that wait), `Search.Back` (where Escape goes), `Search.Ask`
(when a search is sent to the server), `Search.Api`
(the doors and their decoders), `Search.Desk` (the model, `update`,
`view`). `Page` holds one `Desk.Model` for its life, draws it, and opens
what Enter opens.

**The address** is the Desk's whole state, so a reload, Back, Forward
and a link all work. Simple and stable; other pages build it by hand:

    <base>/search?q=<words>&in=<all|threads|docs|skills>&state=<open|archived>&from=<name>&tag=<tag>
                 &thread=<id>&m=<message id>&doc=<slug>&skill=<name>&pane=1&exact=1&agent_search=<id>

| parameter | means | left out |
|---|---|---|
| `q` | the words, percent-encoded (`+` is read as a space too); typed forms (`from:mara`, `in:docs`, `is:open`, `tag:runbook`) may stand among them | no search: the last one is kept |
| `in` | `threads` (and their messages), `docs`, `skills`, `all` | all |
| `state` | `open` or `archived` threads | both |
| `from` | whose messages: a username, `agent`, `deployer` | anyone's |
| `tag` | tags, comma-separated as the docs' list takes them (`tag=a,b`): the docs they filter to, and so docs alone (Docs' Search button sends every tag of its filter) | any |
| `thread` and `m`, or `doc`, or `skill` | the result selected (a skill by its name), and in a thread the message | the first result |
| `pane=1` | under 1024px: the result is being read (the second step) | the results |
| `exact=1` | the words as typed, never their nearest | the server may read a mistyped word as its nearest |
| `agent_search` | the id of an agent's search this was opened from (below) | none |

`Address.fromQuery` never fails: a parameter it does not know is
ignored, a value it does not know is the default, `q` is cut at 200
characters. `Address.toQuery` writes them in the order above and leaves
out every default, so one search has one address. `<base>/search` alone
opens the Desk with the last search of this page's life, or empty; with
`in=` (and `tag=`) and no words it keeps the last words and sets the
kind and the tag (the two Search buttons). What is typed and selected
**rewrites** the Desk's one history entry (`Nav.replaceUrl`): Back
never walks through each search. One thing adds an entry: under 1024px,
a result tapped (the second step, `pane=1`), so the browser's Back is
the results again and not out of the Desk.

**What the words say** (`Address.typed`, `Address.kindsOf`): a form
among the words wins over the Desk's own filter, as it does at the
server, so `in:docs` typed presses the Docs chip; a chip pressed takes
the form out of the words. `tag:x`, once for each tag (or the `tag`
parameter, each of whose tags is a chip, `#av-desk-tag-<tag>`, that one
tap takes off) searches the docs the tags filter to, docs alone. A tag
the workspace does not have is said ("No tag here is called ..."),
not a silent nothing.

**Ways there.** The top bar's Search tab (`#nav-search`; under 1024px a
magnifier in the slim bar, `#slim-search`); `/` from any page when
nothing is being typed in; Cmd-K on a Mac and Ctrl-K elsewhere, always,
in the composer and the doc editor too (nothing there used it; Ctrl-K
on a Mac is left alone, where text fields use it to cut to the end of
the line); the thread list's `#av-threads-search` and Docs'
`#av-docs-search`. The cursor is in the box (`#av-desk-q`, 16px); the
last search is in it, selected, so typing replaces it and an arrow
keeps it.

**What it shows.** Results left (`#av-desk-list`: docs and threads in
one order, a thread with its best two messages and how many more), the
pane right (`#av-desk-pane`): for a thread the conversation around the
message that matched, drawn by the thread's own rows, ringed, the words
marked, "i of n" and arrows through the thread's matches; for a doc the
doc itself, at its first marked word; for a skill ("Skills, a third
kind", below) the skill. **Arriving is always at the match**: the pane
is marked and brought only once it shows what is selected
(`Desk.refinds`: not while the answer for it is awaited, when the pane
still draws the result before, whose first mark the script would bring
and count the asking done); a phone's pane opening is a new asking,
since the first row's pane was read while hidden; and other words
under the same doc or skill are a new asking (`broughtKey`), a filter
is not. In a doc or a skill every word of the search is marked
(`Api.plainWords`), not only those the row's snippets show. The pane pages: scrolled near
its top it reads the page before (`before=`), near its end the page
after (`after=`). What is on screen is held where it is in the same
frame the page above is drawn (`workspaceDesk` "hold": an observer on
the pane, which runs after the patch and before the paint; the
browser's own anchoring is off there, so the two never both move it),
so no frame shows the pane somewhere else. All, Threads, Docs, Skills
(`#av-desk-in-*`, with the counts), Open or Archived (`#av-desk-state`),
whose messages (`#av-desk-from`). The marks are the browser's own
highlights over the text (`::highlight(av-found)`, port
`workspaceFind`), so the thread's rows are not drawn again to mark
them; a browser without them shows the ring and no marks.

**The keys** (on the Desk's root, `Select.key`): Up and Down through
the results, always, the pane following (Down on the last row reads
the next results and goes on into them); Left and Right through the
matches of the thread selected, except in the box, where they are the
caret's so a typo is fixed with the arrows: there Right steps only with
the caret after the last letter, and once a step was taken both step
until any other key is pressed (Home, a letter: the arrows are the
caret's again); PageUp and PageDown scroll the pane a
screen, Alt-Up and Alt-Down half of one, the caret staying in the box;
Enter opens the thread at that message, or the doc; Escape goes back. A
menu keeps its own arrows. Letters typed in the same instant as `/` or
Cmd/Ctrl-K, before the box has the focus, wait for it (`workspace.js`)
and are typed into it: none is lost and none lands in the page under.
With the photo viewer up the keys are not the page's.

**Enter** opens the thread for real at that message (`?around=`, then
earlier pages until the message is there), with a strip above it
(`#av-find`): back to the search, the words, "i of n in this thread"
with arrows, "Result i of n", `J` for the next result, and a close. The
strip is the address's: the thread opens at
`<base>/t/<id>?found=<the Desk's query, percent-encoded>`
(`Route.withFound`, `Route.found`), a step through the matches rewrites
its `m`, closing the strip takes `found` out, and a page that begins on
such an address (a reload, Back, a link) reads the strip again
(`Page.strip`: the thread's matches, and the search's results for
"Result i of n" and `J`). Read again, it is as it was first opened: the
words are those the search's answer says (`read.q`, and for a doc the
words found in it, so "cropped" is marked for "crop"), and a `found`
with no `m`, or one that is not a match, settles on the nearest match
as the Desk does (`Select.settle`), ringed, counted, and written to the
address. A doc opens the same way (`<base>/docs/<slug>?found=`): at its first
marked word, its words marked, with the strip (back to the search, the
words, "Result i of n" at every width, `J`). The message found is ringed whatever it is drawn
as (a bubble, a card, a handover, the archive card, a quiet line), and a
form that is answered or withdrawn says under it what it asked, since
the words found are in its questions.

**Skills, a third kind** (the owner: "it's just another kind of result,
you can always filter down"). One list: a skill is a row among the docs
and the threads, ranked with them.

- **The row** (`#av-desk-r-s-<name>`, `is-skill`): the terminal icon
  (`command-line`), its name in the mono face with the words found in
  it marked (`name_parts`), "Skill"; what it is for
  (`description_parts`) only when the words are there; up to two
  snippets of its text, each under its heading, as a doc's.
- **The chip**: Skills, after Docs, with its count (`in=skills`;
  `in:skills` typed presses it). Under it there is no menu of which
  threads or whose messages, as under Docs: neither says anything of a
  skill. With `from:` typed (or a tag) the server leaves the skills out
  and counts 0 (`read.skills_out`). So **the Skills chip drops whose
  messages** (the address's `from` and a typed `from:`), as it drops a
  tag; `from:x in:skills` typed says "Skills have no author, so from:
  leaves them out." with **Search skills without it**
  (`#av-desk-none-from`, `#av-desk-none-nofrom`, `Desk.DropFrom`), never
  "No skill has it". Under the chip the count line says "3 skills".
- **The pane** (`Desk.SkillPane`, read from `GET skills/<name>`): the
  head says the name (mono), "Skill · 9352866" (the commit of the sync
  that last wrote it, seven characters) and **Open in Skills**; then
  what it is for as a lead line over a rule (`#av-desk-lead`), then
  `SKILL.md` from `body_line` on, drawn by the same Markdown as a doc
  (`Api.skillBody`), all of it marked by the page's highlights; the
  words found in its name are marked in the head (`name_parts`). The
  foot offers left and right ("matches in this thread") under a thread
  only.
- **A skill a sync removed** while its row was shown: picked, its
  `404` takes the row and its count away, says "The skill <name> is no
  longer here: a sync took it away." (`#av-desk-gone`, until the next
  search) and selects the result that is there; nothing of the result
  before stays under its name. A row whose `commit` is not the one the
  pane read is read again. Its own page from an old address says it is
  not there, with no strip, and the Desk lets it go then too
  (`Desk.forget`: its row, its count, its text in the pane), so Back
  from that page shows neither. On a phone the pane opening on a skill
  reads it again (it was read while hidden, perhaps before a sync), and
  one gone is said over the results, not shown from memory.
- **Some of the words only** (`matched: "any"`), with a skill listed
  whose long text holds them all (`every`): the note says "No doc or
  thread has every word. These have some of them." (`#av-desk-any`),
  not that nothing has.
- **On the skill's own page** the words found in its name are marked
  in the head (`Skills.nameParts`, the strip's words), as in the Desk's.
- **Enter** opens the skill's own page,
  `<base>/skills/<name>?found=<the Desk's query>`, as a doc opens: its
  words marked (`#av-skill-page`), the first of them brought into view
  (a match only in what it is for is the lead line: the page stays at
  its top), and the strip under its head (back to the search, the
  words, "Result i of n", `J` for the next result, close). The strip is
  the address's and a reload reads it again (`Page.strip`,
  `Page.stripOf`: one finding for a doc or a skill, `DocFinding.pick`).
  `J` from a skill may be a thread, a doc or another skill, and from
  those a skill.
- **Skills with nothing** (the chip at 0 while the other kinds hold the
  words): "No skill has it. Threads and docs do: n results." and
  **Search everything** alone (`#av-desk-none-skill`, `#av-desk-none-all`);
  with nothing anywhere it is the empty state of any search.
- Everything else is as it was: the keys, More results, the recent
  searches, the agent-search banner (an agent's search does not read
  skills), a phone's two steps and its Back.

**Escape** (`Back.escape`) goes back to exactly where the reader was.
The Desk is drawn over the page (`Ui.TwoPane`'s `covered`), which stays
as it was under it: the thread, its place, the words in its composer,
an edit not saved. While it is covered the page counts as not looked
at, so a message that arrives is unread when the reader comes back.
Opened in this visit, Escape is the browser's Back; opened cold (a
link, a reload), it goes to the thread of the agent's search it was
opened from, else to Chat. When a key opened the Desk, what had the
focus then (the composer, the editor) has it again once the Desk is
gone and the page is the same one; so has the line or the fold's row of
an agent's search the Desk was opened from. Inside the Desk the focus goes back
to the box after Try again and More results.

**Smooth.** Typing is searched once it rests 160 ms, each search
numbered: an answer to a search that is no longer the newest is
dropped. One search for one question (`Search.Ask`): a search identical
to the one on its way is not asked again (`Ask.next`; Try again is the
one exception), and the address coming back as the Desk itself wrote it
asks nothing while the Desk is up (`Ask.echo`). The pause of a key typed
before the last one writes the words so far to the address; that echo
used to ask the search, and the rest then asked it a second time
whenever the first answer was slow, dropping the first answer (and a
word typed slower than the rest was asked half typed). A key that leaves
the search the same (a space after the word) takes the place of the rest
that was to ask it, so it starts a rest of its own while the search is
neither shown nor on its way (`Ask.unasked`). The rows shown stay until the next arrive (dimmed after 1.5 s
with "Still searching", and with "Try again" when the server was not
reached), and the pane keeps what it shows until what is selected next
is read. The selection survives new results when its row is still
among them (`Select.keep`), else it is the first. Its message survives
only while the words are the same (a filter, more results, the search
again): with other words it is the row's first message for those words,
and once the thread's matches arrive it is one of them
(`Select.settle`), so the ring, "i of n", the address and what Enter
opens always agree. A result the address names that is not among the
first twenty (a reload on a row further down) is kept and looked for in
the results after, five pages at most. What the pane already shows and was brought to is
not brought again (matches arriving, a filter, a page more): a reader
who scrolled away stays there. A Desk that is not up never writes the
address, so an answer that arrives after Escape does not bring it back.
The script brings the ringed
message into the pane's view once per asking, and an asking repeated
before its message was drawn goes on waiting for it (`workspaceFind`). A key pressed while
the rows are not the search's own waits (`Select.queue`, eight at most)
and runs on the rows that arrive, so fast keys never act on a stale
row. Under 1024px it is two steps: the results, then (a result tapped)
the pane with a way back (Back, the browser's or the pane's, is the
results with the row just read still selected); nothing is wider than 320px, the pane's title
is whole (two lines at most, the stepper under it below 480px), and
what a finger presses is 44px (the filter chips and menus too).

**The empty Desk** lists the recent searches (the last eight, each
once, newest first; each with a button that removes it, and Clear
all), then the threads to jump back into. From the empty box Down goes
into the recent searches (Up from the first is the box again) and Enter
searches the one the arrows are on (`Select.among`). They are kept on
the device for the person, not the browser: in `localStorage` under
`av-searches-<slug>-<the reader's account id>-0`, and Log out takes
every such key away (`Device.forget`), so the next person to sign in on
the same browser does not see them. An agent's search opened from its
line is not the reader's: while the address carries `agent_search`
nothing is kept, and once the Desk is left it opens again with the
reader's own last search.

**Live.** The Desk does not listen: a message that arrives and matches
the open search does not appear by itself. The next search (a key, a
filter, Try again) finds it.

**What the answer says, said.** `near` (nothing held the words as
typed, so they were read as their nearest): "Showing results for X.
Search for Y instead" (`#av-desk-near`, `#av-desk-exact`: the same
search with `exact=1`). `any` (no result holds every word): "Nothing
has both words. These have one of them", and when another reading does
hold every word, "Did you mean X?" (`#av-desk-suggest`). A name nobody
has, and nothing at all (with ways on: the other kinds, a new thread, a
new doc). A thread whose messages hold only some of the words says so
("+N more with some of the words"). Past the first twenty, "More
results" (`#av-desk-more`) reads the next (`offset`). Too many
searches in a minute says to wait (`#av-desk-limited`), not that the
search could not be reached; another refusal is said in the server's
words; a paste over 200 characters is cut there and says so
(`#av-desk-cut`). The count is one short line ("6 results · 15
messages").

**An agent's search** ("An agent's searches": a line in a thread links
here as `<base>/search?q=<words>&in=<threads|docs|skills>&agent_search=<id>`;
a search of the skills opens the Desk on Skills).
The banner (`#av-desk-banner`) never trusts the address: the Desk reads
`GET agent-searches/<id>` and says whose search it was, when, in which
thread, "It found N. You see M as of now", with a way back to that
thread. The banner is shown only over the search it is of: when the address's
`q` and `in` are not the search's own (`Api.sameAsked`), or the id
names nothing, it is a plain search with no banner, and `agent_search`
is taken out of the address.
Changing the search drops the banner and the parameter.

## The sections (`Workspace.Sections`)

One data-driven list, each entry its section, key (its entry's id
`nav-<key>`), label, route and icon: the top bar and the drawer are views
over it (`Sections.visible shipped`, `Sections.activeFor route`).
**Chat** (the Workshop's inbox: never called Inbox where a person reads;
`/w/<slug>` opens it), **Search** ("The Search Desk"), **Releases**,
**Docs**, **Queries**, **Team** and **Skills** are shown (seven: all in
the top bar's row from 1024px, all in the drawer under it). **My agent** has no entry: it is a panel of the
settings, and its address (`<pageBase>/agent`, where the bell's `agent`
items lead) shows the settings. A section not shown has no entry, no address, and the page
asks nothing of its server (the `#` picker's docs, views and queries
included).

Removed outright, not hidden: Telegram (not wanted) and the Workshop's
library skills (v2's Skills are a workspace's own, from its repository:
below), with their modules, routes and tests; the knowledge base's old
addresses and its truth/dispute lines (v2 never had them).

## The settings (`Workspace.Settings`)

`<pageBase>/settings`, reached from the account menu (Settings above Log
out) and the drawer's Settings row: no section. One column of titled
panels in the order of `Settings.panels`, a list a later part adds to
(a danger zone) without touching the layout; each panel says whether a
member sees it (`ownersOnly`, `Settings.visiblePanels`):

- **Workspace** (owners; `Workspace.Logo`, `GET logo`): the workspace's
  logo in a 64px tile (Aveline's mark where there is none), who set or
  removed it and when, "Upload logo" (`File.Select` offering PNG, JPEG and
  WebP, so a phone's photo picker opens; `POST logo`, multipart) and, with
  a logo, "Remove" (`DELETE logo`). A refusal is said in place, on a line
  that is always laid out; a file of another type or past 6 MB is refused
  before it is sent (the server decides by the bytes either way). A
  member sees no panel.
- **Agents**: the deployer's key (`Workspace.DeployerKey`), an owner's:
  "Make or rotate the deployer's key", a confirm (a new key stops the old
  one at once), then `POST <apiBase>/agents/deployer`: the key, shown once
  with Copy, and the CLI's line that configures an agent with it
  (`Workspace.AgentSetup`; it asks for the key):

      aveline login --api-url <this instance's address> --workspace <slug>

  The key lives only in the settings' model: leaving them, or "Done:
  forget it", loses it. A member reads that an owner manages the
  deployer (the server refuses a member the door anyway). Under it, **My
  agent** (`Workspace.AgentPanel`, `GET agents`): an owner adds their own
  (`POST agents/mine`), a member asks (`POST agents/requests`), reads
  "Asked: waiting for an owner", and once approved shows their key
  (`POST agents/reveal`); either way the key is shown once with the same
  CLI line. Where their new threads go (`POST agents/route`: mine when
  online, always mine, the deployer); remove it. An owner also reads the
  open requests (Approve, Decline) and everyone's builders (Remove). A
  lobby `agents` activity reads the panel again.
- **Members and invites** (owners; `Workspace.Invites`): the open link
  (who made it, when it stops; `GET invites` names no token), Create link
  (`POST invites`: the link shown once with Copy; a new one stops the
  old) and Revoke (`DELETE invites`). The members themselves are Team's.
- **Connections** (`Workspace.Connections`): the Postgres databases the
  saved queries read, each through a read-only login. An owner sees each
  (its name, what it is, host, port, database, the URL template with
  `<password>`, how many queries use it), adds one (name, what it is, the
  URL template, a write-only password, why), edits it (what it is, the
  URL, why; the password field is required, and says why, once the URL
  dials elsewhere, as someone else or with weaker TLS: its two sentences
  share one grid cell so the form never changes height; docs/queries.md),
  rotates its password (write only), tests it (the guard's findings as sentences: reached or why not,
  TLS, whether queries may run and why not, each warning) and deletes it
  (refused while a query names it). A member reads the names and hosts.
- **Account**: the username, Log out everywhere (the shell's to do: the
  page's `Out.LogOutEverywhere`) and Revoke my agent keys (`POST
  /papi/me/agents/revoke`, every workspace), with the sentence that
  logging out never revokes an agent's key.

## Team (`Workspace.Team`)

`<pageBase>/team` and `<pageBase>/team/<user id>`, a section on the shared
frame. The rail: every member (`GET members`), their role, when they
joined and who invited them, the reader marked "(you)"; for an owner, the
rail's head carries a quiet "Invite people" link to Settings, where
invite links are made (Members and invites). The content: the
member picked; for an owner, Make an owner / Make a member (`POST
members/:id/role`) and Remove (`DELETE members/:id`, after a confirm);
for anyone on their own row, Leave this workspace (`POST leave`, then
home). A `409 last_owner` reads "A workspace always has an owner: make
someone else an owner first." With nobody picked an owner reads the
history (`GET members/events`: joined, left, removed, promoted, demoted).
A lobby `members` activity, and the reader's own `role` event, read it
again. Each member's photo is the one the page has heard of, newer than
Team's own list.

## The image viewer (`Workspace.Viewer`, `<av-zoom>`)

Every image of the open thread, one at a time, on the dark ground: a bar
(the count, who and when, the first words, the mode's toggle, the
original in a new tab, close), the stage under it, arrows at its sides.
Elm owns which image is open and its mode; `<av-zoom>`
(`workspace_viewer.js`, one per image, keyed by its id) owns how it is
looked at.

**Two modes** (`Viewer.Mode`). *Fit*: the whole image inside the stage,
never enlarged; a double press or a pinch zooms, a drag pans, a swipe
moves on (as it always was). *Full width*: the image at its own width or
the stage's, whichever is less (never enlarged), centred, and the stage
scrolls down by itself: a full page's screenshot is read at its size
instead of as a strip.

**The rule** (`Viewer.sizing`, pure, a table in
`assets/tests/ViewerTest.elm`). The modes *differ* when the image at
full width is a pixel or more taller than the stage; where they do not,
there is nothing to choose. An image opens at full width when it is
**long** (more than two and a half times as tall as it is wide) **and**
fitted would draw it at **under half** its full width; otherwise it
opens fitted. The first half is there because no one screen is that
shape (the tallest phones are 2.44): a phone's screenshot at two or
three pixels a point is 780 to 1320 wide, would "fit at under half" on
any desktop, and must not open three screens tall, least of all as a
mock in a grid. So: 1280 by 800 fits on any screen; 1280 by 3600 is
full width on a desktop (and fitted on a phone, where it is already 55%
or more of the width); 780 by 4800 is full width on a desktop (780
wide) and on a phone (390); 3000 by 600 is fitted; 1170 by 2532 is
fitted everywhere; 1280 by 3000 is fitted (not long enough: the toggle
is one press). A size not known (zero) is fitted.

**Nothing jumps.** The server sends every image's width and height with
it, so the mode needs only the stage's size, which `<av-zoom>` says
(`viewerstage`, detail `{w, h}`: when first measured and when it
changes). The page keeps the last size of each of the two stages
(`Viewer.Stages`: a plain image's, and the shorter one over a review's
dock) while the viewer is open, so the next image's mode is written
(`data-mode`) in the frame that draws it; on the first image of an
opening the image is not shown until the mode is written (one frame;
`.av-viewer-stage:not([data-mode])`). A phone's keyboard is not a
change of size: the stage says its height without it, so the keyboard
never changes the mode an image has when the note is left (while the
note is written on a phone the image is drawn at its full width: "A
review of a grid"). A window resized decides again.

**The toggle** (`#av-viewer-mode`, in the bar before the original): one
button, one box, `aria-label` "Full width" with `aria-pressed`, its tip
"Full width (F)" or "Fit to screen (F)". Where the modes do not differ
it is dim, `aria-disabled`, out of Tab's walk and says "Already at full
width" (never `disabled`: a disabled button that holds the focus loses
the keys). A mode chosen is the open image's alone: it goes when the
viewer moves to another image (`Page.update`), so every image opens as
the rule says.

**Scrolling** is the browser's own, inside the stage only
(`overflow-y: auto`, `touch-action: pan-y`, `overscroll-behavior:
contain`): the wheel, a trackpad, a finger. The bar, the arrows, a
grid's map, a review's dock and tray are outside it and stay put; the
page behind never scrolls. The browser's scrollbar is not drawn (it
would take width on some systems and show nothing on others); a thin
thumb at the stage's right edge says how far down the image is
(`.av-viewer-pos`, placed by `<av-zoom>`). Moving to another image
starts at its top. In a grid the image stands off the stage's top and
foot by what floats there over its column (the up arrow; the down
arrow and the map: measured where they are drawn, plus 8px), so its
first and last lines can be read clear of them. At full width nothing
zooms (the original in a new tab does); a touch swipe across still
moves on; a swipe up or down is the scroll's, never a grid's page.

**Keys** (`Viewer.key`, which hands everything else to `Review.key`
unchanged):

| Key | What it does |
|---|---|
| Left, Right | The previous, the next image (a grid: across its variants), scrolling or not |
| Up, Down | On a grid: its pages, always (never the scroll). Off a grid, on an image that scrolls: a line up or down; otherwise nothing, as before |
| PageDown, Space | A screen down, on an image that scrolls (Space on a button or a link is that control's press) |
| PageUp, Shift+Space | A screen up |
| Home, End | Its top, its foot |
| F | Fit or Full width, where the modes differ |
| P | On a grid under review that asks for a pick: picks the whole variant, or clears its picks (below, "Keys"); on one that asks only for a look, nothing |
| Shift+P | There: picks just this page, or clears its pick |
| Escape, Enter, Tab | Below, "Keys" |

None of the viewer's own is taken in a text field, while the tray is
open, or with Ctrl, Alt or the command key. While the image scrolls the
stage takes the focus in Tab's walk (after the bar: `role="group"`,
"The image at full width: it scrolls") and the browser scrolls it by
those keys itself; they are then not taken a second time.

## Mock grids, and a review of a grid (`Workspace.Viewer`, `Workspace.Review`)

A message with a `grid` draws its images as a table (variants across,
pages down, a missing cell empty: `Page.gridView`); a thumbnail opens
the viewer on its cell, where the arrows move across variants and down
pages, and a mini-map shows every cell.

**The variant's name is the bar's.** A person skims the pages of one
look, so which look it is stays in one place in large type: the bar's
middle from 1024px (who and when at its left), its left under that; under
it "1 of 3", the page's name and "page 2 of 5" (a count of one is not
said). The bar's height is the grid's, not the open name's
(`Viewer.nameRoom`): on a phone a grid with a name over 17 characters
(over 13 under 360px) has a taller bar, two lines of name, for every one
of its variants, so nothing moves from a short name to a long one. A
name longer than its room ends with an ellipsis.

**Where a move lands** (`Viewer.gridTarget`). Up and Down go to the next
page this variant has. Left and Right go to the next variant on the same
page; where it lacks that page, to its nearest one (of two as near, the
one above). Only a variant with no cell at all is stepped over, so
Left and Right stop only at the first and the last variant.

**The mini-map on a phone** (under 600px, and on its side) would cover a
corner of the mock, so there it is small and only shows; a tap on it
draws it at a finger's size over the mock (`Page`'s `viewerMap`), and a
tap on a cell (which goes there), one beside it, or Escape puts it back.
The browser's Back closes the viewer, as it does with the tray open. On
its side the small map stands left of the right arrow's column.

**A grid that only shows** (`grid.ask`, `W.AsksLook`; docs/api.md, "Mock
grids"): a before and an after, the pages of something built. There is
nothing to choose, so nothing picks and nothing says "pick" or "review":

* in the thread no pick stands under a variant's name
  (`Page.gridView`), no thumbnail is ringed, and the foot's line is
  "Open one to look closer or leave a note" (`Review.line`); with **one
  variant** the header row is left out too: a name over a single column
  says nothing the message and the viewer's bar do not, and the pages
  name the rows. A pick grid of one variant keeps its header (its pick
  is there);
* in the viewer the dock is the note alone (`Review.dock`): no whole
  variant, no "Just this page", and **P and Shift+P are no keys**
  (`Review.key`'s `picks`; the page takes no pick by a message either,
  `Review.unpicked`). The dock is one row at every width, so on a phone
  it is 60px, not 160 (`.av-viewer.has-review.is-look`): the note with
  the tray's button beside it;
* **until a note or a comment is written nothing asks to be sent**
  (`Review.idleOn`; a comment is written in the tray, so only after a
  note, but one left alone by removing its notes keeps the button, the
  only way back to it): the tray's
  button is not there (its room is kept, so the note's field never
  changes size; it is out of the tab order and of what is read out),
  the foot shows no draft, and nothing is kept in this browser. With a
  note the button reads "Notes" and their count, the tray is "Your
  notes" with **Send notes**, and the foot reads "1 note, not sent yet";
* the draft holds notes alone, whatever this browser kept
  (`Review.unpicked`, applied wherever the page reads a draft): a kept
  copy with picks in it comes back without them and is written back so,
  and one of picks alone is no draft: its key is cleared from this
  browser when the thread loads. What is sent says `picked: false` on every item;
* sent, it is drawn under "Notes on the pictures" (`review.ask`), its
  rows with no Picked chip.

Everything else (the note's field, the tray's comment, the kept draft
and its id, the keys that are not P) is the review's, below.

**A review of a grid.** A signed-in member picks whole variants, or
single pages, and may note any page. **A variant picked whole is not
kept as such anywhere**: it is one whose every page is picked
(`Review.wholeOf`: none, some or all; a missing cell is no page). So the
draft, the request and the stored review are lists of cells, as they
were before a variant could be picked at once, and a draft from then
opens as it was.

On a grid's cell the viewer carries a dock under the image: one row, or
on a phone held upright three (under 600px, and under 700px where the
screen is over 500px high), the note alone on the first (under the image
it is about), the variant's pick alone on the second, this page's pick
and the tray's button, with its word at every width, on the third. A
short screen keeps the one row: three would leave the image none.

* **Pick <the variant>** (`#av-viewer-whole`), large, with "all 5 pages"
  under the name, or "2 of 5 pages picked" (`aria-pressed` false, true or
  mixed). On one that is partly picked a press picks the rest; on one
  that is wholly picked it clears the picks (`Review.pickAll`). Notes
  stay either way.
* **Just this page** (`#av-viewer-pick`), small and plain. Where the
  variant has one page the two would do the same thing: its room is kept
  and it is not offered, and a grid none of whose variants has two pages
  has no such button.
* **The note** on this page (`#av-viewer-note`: one line of text, 500
  characters, Enter leaves the field; 16px type, so iOS does not zoom
  the page when it takes the focus). Not written in, it is one line
  (44px) wherever it is: beside the buttons, or on a phone held upright
  a row of its own, the screen's width less its margins. On a phone
  (under 700px wide, or a short screen that is touched) a note reads
  back there as its start with an ellipsis where there is more: its
  words are drawn over the field (`.av-review-note-read`, a field cannot
  draw an ellipsis) until the field has the focus.
  **Written in on a phone** the dock is the note alone. Which screens
  those are the script says as the field takes the focus
  (workspace_viewer.js's `COMPACT`: under 700px wide, or no more than
  500px high with a coarse pointer, so a phone on its side; read by
  `Review.compactDecoder` into `Page.reviewNoting`'s `compact`, the
  viewer's `is-noting`). Upright: a row that names the cell (or, at 500
  characters, says a note holds no more) with **Cancel** (the note as it
  was when the field took the focus, `Review.cancelNote`) and **Done**
  (leaves the field, as Enter does), then the field. On a short screen:
  one row, Cancel, the field, Done. The viewer's bar is away (the dock
  names the cell), and so are the picks, the tray's button, the arrows
  and the map, until the field is left. The viewer is as tall as what
  the keyboard leaves and starts where the visual viewport starts
  (`--av-vh`, `--av-vo`), so the field sits on the keyboard. **The
  split** of that height (`--av-note-h`, workspace_viewer.js's
  `noteHeight`): the field is as tall as its words, up to eight lines,
  and gives way to the image first. Upright it is at least two lines
  and the image keeps 120px (at 390 by 330: up to five lines, the image
  128px or more; at 320 by 280: three lines, the image 122px). On a
  short screen it is from one line and the image keeps 64px (at 667 by
  150: two lines, the image 68px). Past that the field scrolls. **The
  image** is at its full width while the note is written
  (`Viewer.whileNoting`), where the person had scrolled it, or from its
  top if it was fitted: fitted whole to so short a stage it would be a
  thumbnail that says only which page it is. It moves once, as the
  field takes the focus; the keyboard then only covers its foot. The
  band starts at the row that was at the stage's top (the room the
  image keeps over it for the arrows is counted: they are away), and
  when the field is left the image is back where it was, moved by as
  much as the person dragged it while writing. The stage keeps that
  place itself (`<av-zoom>`'s `remember`, told at the focus before
  anything moves, then `hold` on every size): its height changes more
  than once on the way (the bar gone and the keyboard not yet up, it is
  briefly taller, which clamps a scroll near the image's end), so a
  place read afterwards would be the clamped one. Only a scroll by
  hand moves the place kept: any while a finger is on the stage, however
  long the drag (known by its touch events: the pointer's stop once the
  browser takes the touch for its scroll), or within three seconds of a
  touch or the wheel (a flick's glide); a tap on the note ends a glide.
  The stage says no
  size while a note is written on a phone (the dock's height is the
  note's), and says it again after. From 700px wide (a tablet, a
  desktop) nothing is changed, and what the review sends is unchanged.
  A window 600 to 699px wide gets the phone's layout whatever points at
  it, a mouse too: the rule is the width, as it is under 600.
* The **tray's button**, with the number of rows the tray has (its room
  kept at zero).

Each button is one box whatever it says. Moving between cells keeps what
was entered. The mini-map marks a picked cell with a dot (8px) and a
noted cell with a bar along its foot (3px), as large as its 20 by 16
cells hold (two shapes, and each cell's name says "picked" and "has a
note"); a variant picked whole is one unbroken bar down its column.

The tray is laid over the viewer (a sheet from the foot on a phone, a
panel at the side from 700px; the image never moves, and the tray's
height is its own). Its rows (`Review.trayRows`): each variant picked
whole is one, first ("Calm modern, all 5 pages", the Picked chip); a
noted page of such a variant is a row of its own with its note and no
chip; any other page marked is a row ("Variant · Page", the chip if it is
picked, the note). A row goes to its cell; its cross takes away what the
row says and no more (a variant's picks, its notes staying; such a page's
note, its pick staying; else the page). Under them one optional comment
(2,000 characters), **Discard** and **Send review** (disabled with
nothing marked and no comment). An image that is no grid's cell has the
viewer it always had.

**In the thread** each variant's name stands over its column, with its
pick under it (`Review.gridPick`: "Pick all 5", "2 of 5", "Picked"; the
same press as the dock's), and a picked page has a ring and a check on
its thumbnail. A reader who may not review sees the names alone.

The draft is `Page`'s `reviewDrafts` (by the grid's message) and pure
(`Review.update`). It is kept in this browser until it is sent or
discarded, per account and per grid message, beside the forms' drafts
(`workspaceStash`, `localStorage` key `av-review-<account>-<message>`,
`Review.encodeDraft`): at most 24 cells, 500 characters a note, 2,000
the comment, and never over 40,000 characters stored (a longer value is
not written). `Review.decodeDraft` reads it back when the thread loads
(and an older page of it): anything that is not a draft is none, a mark
that is not one is left out, and the same bounds are applied on the way
in. A tab in the comment is made a space (the server takes none). The
note and the comment are cut by whole characters
(`Review.cut`: code points, never half a surrogate pair; the server
counts what a person counts, which is never more). **Signing out
leaves a draft in this browser**, as it leaves a form's: both are kept
under the account's id, so another account on this browser never reads
them, and the same person signing in again finds theirs. Under the
grid in the thread one quiet line always keeps its room:
"Pick one here, or open a mock to leave a note", or "Review in progress:
1 variant and 2 pages picked, 1 note" (`Review.tally`), which reopens the
viewer's tray.

**A draft's id.** A draft carries a random id (`Draft.id`, 128 bits as
hex, minted by `workspace.js` and handed over as `fresh` with every
answer about a review's kept draft and every forgetting of one). The
draft takes it as it starts, keeps it in the browser's copy and sends
it as `draft_id`, so a retry after a lost answer, or a second tab that
read the same kept draft, posts nothing twice (docs/api.md, "Sent twice
is sent once"). The id is spent when the review is sent; the draft
after a send or a discard takes the next. Where the browser gives none
(no `crypto`), a draft has no id and is sent without one.

**A draft is cleared only by a `200`**, which the server gives only for
this very review. If the id already has a review that is not this one
(`409 draft_sent`: a send whose answer was lost, then an edit), the
draft stays exactly as it is (`Review.resent`), takes a fresh id, and
the tray's line says "An earlier version of this review was already
sent. Send review sends this one as a new review."

**Two tabs.** `workspace.js` passes on the window's `storage` event for
a review's key (`stash_changed`). With the viewer shut on that grid the
tab follows the browser's copy: a draft sent or discarded in the other
tab is dropped here, one edited there is shown here. With the viewer
open on that grid, what is being written here is never replaced: an
edit elsewhere is ignored, and if the kept copy is gone (sent or
discarded elsewhere) the draft stays, takes a fresh id and the tray
says "This review was sent or discarded in another tab. Send review
sends what is here as a new review." (`Review.goneElsewhere`).

Send posts `POST threads/:id/grids/:message_id/review` (docs/api.md, "A
review of a grid"); the answer's message joins the thread, the draft is
forgotten and the viewer closes. A refusal is said in the tray and the
draft stays. A sent review is drawn for everyone by `Review.message`:
the comment, then rows as the tray's (`Review.sentRows`): a variant is
one row, "all 5 pages", when the grid is on the page and every page it
has was picked; without the grid each page is its own. A row opens the viewer on that
cell of the grid (the focus comes back to the row), or is a link to the
image when the grid is on an older page not loaded here; an item whose
image is gone keeps its names, pick and note and says "The image is
gone." Notes and comments are drawn as text, never Markdown or HTML.

**Keys** (`Review.key`, the review's part of the viewer's table: "The
image viewer", above): Escape leaves a text
field first (the words stay, the focus goes to the viewer or the tray),
then closes the tray, then a phone's opened map, then the viewer; Enter in the note leaves it
(never while an input method is composing: `isComposing`, or key code
229, and then no key in a field is the viewer's); the
arrows move across the grid only while no text field has the focus and
the tray is shut (in a field they move the caret); **P** picks the whole
variant or clears its picks, and **Shift+P** just the open page, under
the same condition (Shift is the key held: Caps Lock changes nothing;
P held down is one press),
never with Ctrl, Alt or the command key (on a grid under review the arrows do nothing with one of
those held either; on any other image, and for a reader who may not
review, the arrows move with or without them, as they always did). Tab
stays inside the viewer: its own controls (of the arrows, those that lead
somewhere), then the dock's; while the tray is open, the tray's alone. While a phone's
keyboard is up the viewer is the visual viewport's height (`--av-vh`),
so the dock sits on the keyboard.

## The archive card (`Workspace.Archive`)

A thread is closed with a record, its summary and the questions it
answers (docs/api.md, "The archive card"). The page's half is one
module, `Workspace.Archive`: what a card is now (`phase`), who is drawn
which button (`buttons`), the card (`cardView`), the archived thread's
head (`headView`) and its edit (`Draft`, `edited`), and where the pane
opens (`opensAt`). `Page` holds the requests and the model.

**The chip.** "Archive?" is the second shortcut over the composer, for
owners and members, from the server's list with the action `archive`
(a page from before the action sends the chip's words as a message).
It is not drawn on an archived thread or on a thread not yet begun
(`Page.shortcutsHere`). Pressed, it asks the server once (`archiveAsking`
holds a second press) and the card is in the thread at once, checking.
Pressed while the thread has a live card on this page, it asks nothing:
the focus goes to the card that is there, which scrolls it into view;
the server says the same of a card this page does not hold (409
`archive_open`, said at the foot).

**The card** is drawn where its message is (`ArchiveRow`), in the
approval card's frame with its own eyebrow, ARCHIVE, and never with a
ship card's words. A person's ask is their bubble, "Archive?", and the
card under it; the agent's answer is the card alone (its message's
words are the card's plain copy, for clients that know no card); the
tap's message is no row at all: the card's stamp says it.

| state | what is drawn |
|---|---|
| checking | "Checking whether this thread is ready to archive", who asked, two skeleton lines; Cancel |
| checking, ten minutes on (`Archive.staleMs`, by the page's clock, which ticks every 30 s) | "No agent has answered for 10 minutes; this fills in when one does."; Archive without a summary, Cancel |
| ready | "Archive this thread?", the summary, each question a chip, the releases as links; **Archive** (the wide button), Not yet |
| not ready | "Not ready to archive yet", what is open, a warning mark on each; **Keep open** (the wide button), Archive anyway |
| archived | "Thread archived", where the summary now is ("at the top of this thread"), and the stamp: who archived, a person, and when |
| kept, cancelled, withdrawn | "Kept open", "Archive request cancelled" ("Archive request closed" when the bar's button closed it), "Archive card withdrawn"; what it said, and a quiet stamp: "Kept open by", "Cancelled by", "Closed: the thread was archived", "Withdrawn" |
| a state this client does not know | no card: the message's words |

The title follows the state (`Archive.titleOf`): a live card asks, and a
closed one says what became of it, never the question it once asked.

The wide button is the safe one where the agent says the thread is not
ready. Archive's buttons are drawn for whoever may archive the thread
(its maker, an owner: `Archive.mayArchive`, the bar's button's rule);
the keeping ones for them and for whoever asked; everyone else reads the
card with a line in their place, "The thread's maker and the owners can
archive it." The server decides again (`Aveline.Chat.Archive.Rules`).
A tap sends the message the card stood on as it was drawn (`at`); while
it is on its way the buttons wait where they are. A refusal (closed
already, changed by the agent, still checking) is said at the foot and
the thread is read again, so the card is as it is.

**After the tap** the reader stays in the thread: the card closes, the
thread's bar says "Archived today · name" and offers Unarchive, the
chip goes, and the head is at the top. (The bar's own Archive button
goes to the list, as it always did.)

**The head** (`#av-arch-head`) is the first thing in an archived
thread's log, drawn as a doc's head is: the title large, one quiet line
(Archived when, by whom, a person; the releases recorded from the
thread, as links; how many messages), the summary as a doc's lead, the
questions as chips. A thread archived by the bar's button has the title
and that line alone. **Edit** is there for whoever may archive: the
summary and the questions, one a line, in place; Save sends once, a
refusal is said under the fields, and what was typed stays. **Two
people editing:** a save names the record it replaces (`at`, its
`written.at_ms`), and the server refuses one made from a record written
since. So when someone else saves while the form is open, heard live or
learnt from that refusal (the thread is then read again), theirs is
drawn under the fields with who saved it ("olga saved this while you
were editing. Theirs is below; Save replaces it with yours."), what was
typed stays, and the next Save is made from theirs: it replaces what
its writer has seen, never what they have not (`Archive.overtaken`,
`Archive.saving`). The record
is heard live (`record`), so an edit or an archive by someone else is on
every open page of the thread; a read sent before it does not put the
old one back (`Since.Recorded`).

**Where it opens.** An archived thread that has a summary or questions
opens at its head, the top, the first time it lands on a page
(`workspaceScroll "top"`); every other thread, and every later read of
that one, goes where it always went ("What is read"). The thread is
read as it opens, as any thread is.

Nothing moves when a card changes state but the card itself: its
buttons give way to a stamp of one line. At 390 and 320 wide a long
button ("Archive without a summary") takes a row of its own.

## An agent's searches (`Workspace.SearchLines`, `Workspace.SearchAddress`)

An agent that searches for a thread (docs/api.md, "An agent's searches
in a thread") leaves a quiet centred line where it happened, between the
messages, as a doc's change does (`Page.rowsWith`): "The deployer
searched docs for “zoom” · 1 found" (the place is `threads`, `docs`,
`questions` or `skills`: "searched skills for “archive” · 2 found").
It is an event, not a message: no
bubble, no author's head, nothing unread. The owner on the picked mock:
"quiet, simple, not in the way, but easy to introspect if you want to
see".

- **Neighbours fold** into one line that counts them: "The deployer
  searched 5 times: crop, 44px, handle size narrow screen, +2" (the
  first three different searches, each cut at 40 characters, then how
  many more). Two searches are neighbours when the same agent made them
  and nothing stands between them in the thread: no message, no doc
  line, no other agent's search (`SearchLines.join`, asked by the row
  builder only for the line just before; `SearchLines.runs` is the same
  rule over a list). The order is never changed to make a fold.
- **The fold is a button** (`aria-expanded`, `aria-controls`): a click,
  Enter or Space opens the list, one row a search: the words, where
  ("in docs"; on a phone the row wraps) and how many. The list is 280px
  tall at most (about ten rows) and scrolls in itself, so a thread's
  hundred searches are never taller than the screen; at its ends the
  wheel and the finger go on to the thread. A fold opened as the last
  thing in the thread is brought into view by its nearest edge
  (`workspaceScroll "into:<id>"`; looked for over the next frames until
  it is drawn, since a busy machine may not draw it in the first, and
  for a second brought again whenever the pane's height changes, the
  frame it does and the two after; a scroll the hold did not make,
  the height as it was, is the reader's and ends it); one in view moves nothing. Which folds are open
  is the open thread's (`Open.unfolded`, by the fold's first search), so
  a search arriving live grows an open fold in place.
- **Nothing found** is said ("nothing found", never a zero) and dimmed
  (`is-none`).
- **Live**: `search_event` on the thread's topic adds the line, or folds
  it into the one before; a reader at the bottom stays at the bottom. A
  read of the thread that was on its way while a search was heard does
  not take it away (`SearchLines.readAgain`: those held that are newer
  than any the read found, and stand after the read's newest message,
  are kept; one held from before the read's page is not, so a thread
  that moved on while the socket was cut has no old line on top of its
  newest page). A doc's quiet lines are kept by the same rule.
  "Earlier" brings the older pages' searches with their messages.
- **A screen reader** hears one sentence a line when it is reached (the
  button's `aria-label`, or the line's own words; the icons are hidden
  from it), and nothing as lines arrive or a count grows: each line is
  `aria-live="off"` inside the log's polite region. Each query is in a
  `<bdi>`: its direction is its own.
- **The time** is in the line's tip (`data-tip`, "Open in Search: as it
  is now, not as it was at 4:02 pm"): a single line is a link, so the
  keyboard's focus shows it, and a finger's tap pins the tip. An open
  fold is two stops, its button and the list itself, however many rows
  it holds: the rows are links no Tab stops at (`tabindex="-1"`), Down
  and Up go through them (`SearchLines.step`; from the list, Down or
  Enter is the first row and Up the last), Home and End are the first
  and the last (left to the browser they would scroll the thread), the
  row the arrows reach is brought into the list's view, and Enter on a
  row opens it in the Desk. A row's time is in its tip under a mouse or a finger, and
  hidden text for a screen reader.

**Opening a search in the Search Desk.** `Workspace.SearchAddress` builds
the one address:

    <base>/search?q=<words>&in=<threads|docs>&agent_search=<id>

`q` is the words, percent-encoded; `in` is where the Desk should look (a
search of the docs' questions looks in the docs); `agent_search` is the
search's id. The Desk shows what the search finds **now**, and reads
`GET agent-searches/<id>` for its banner: who searched (`by`), when
(`at_ms`), in which thread (`thread_id`), where (`in`) and how many it
found then (`found`), so it can say "the deployer's search, 12:22 pm;
results as of now". An id that names nothing (the search dropped past
its thread's hundred, or another workspace's) is the unknown answer:
the Desk then shows the search with no banner.

**A line is a link** to the Search Desk ("The Search Desk"), with "Open
in Search" as its tip: `SearchAddress.link` answers the address because
`Route.fromPath` knows `<base>/search`, and the Desk opens with that
search and its banner (read from `GET agent-searches/<id>`, never from
the address). Each row of a fold is a link too.

## The threads' views (`Workspace.ThreadList`)

Chat's list is found as Docs' is (the owner: "like docs ... product
consistency"). `Workspace.ThreadList` holds the rules and the rows;
`Page` keeps `listView`, `listMenu` and `records`.

- **The views.** The rail's title is the view shown and a button
  (`#av-threads-view`): Open threads, Archived, All threads. It opens a
  menu (`#av-threads-menu`, rows `#av-threads-view-open|archived|all`,
  the one shown ticked) with Docs' menu's keys: the focus lands on the
  view shown, the arrows, Home and End move, Enter or a click picks,
  Escape or a click outside closes and the focus goes back to the
  button. There is no "Show archived" switch. Picking a view reads its
  list (`?archived=1`, `?archived=all`, or none) and pages as before.
- **An archived thread's row** (`recordRow`) is a doc's row, drawn from
  its record: the title, the summary on two lines, the first question
  it answers as a chip and "+N" for the rest, then its releases and
  "archived today" (or the day: "Dec 18", with the year when it is not
  this one). With no record (archived by the bar's button), the title
  and the day. An open thread's row is as it was; the "Archived" tag it
  wore in the old mixed list is gone, since the row's shape says it.
- **Live.** The list stays right in each view (`Since.rows` keeps what
  the view keeps: open, archived, or both; fuzzed over the three). A
  thread archived leaves Open and has Archived and All read again; one
  brought back leaves Archived; a record rewritten has them read again
  (the lobby's `archived`). The open thread's own record, when the
  thread is on the page, wins over the list's copy.
- **No search box.** The list is not searched here: in the head, beside
  New thread, a magnifier (`#av-threads-search`, a link to
  `<base>/search?in=threads`) opens the Search Desk set to threads and
  their messages ("The Search Desk"). The server's `GET threads?q=`
  stays for agents and the CLI; the page no longer asks it.
- At 390 and 320 wide the same, one column: nothing is cut but a long
  question chip, which ends in an ellipsis beside its "+N".

## Text fields (`Ui.Field`, `Ui.TextArea`)

Every box a person types in is one of two shared parts, so that what a
phone needs is there by construction and not remembered box by box. Each
is a pure view over one record: the `id`, the `kind` of words, how the
box is `named`, the `look` (the classes that draw it: a part has no look
of its own), the `value`, `onInput`, and `attrs` for anything else.

- **`Ui.Field`**: one line.
- **`Ui.TextArea`**: many lines. `Fills`: it takes the room its place
  gives it and scrolls inside itself (a doc's text, a query's SQL).
  `Grows { from }`: it starts at `from` lines and grows with its words
  (`TextArea.rows`, and `field-sizing` where the browser has it), then
  scrolls inside itself. Its cap is the look's `max-height`, in the
  sheet: one place decides it.

**The checklist** each box keeps (the audit's ten points):

1. Type is 16 px or more on a phone, so iOS does not zoom the page when
   the box takes the caret (`.av-field, .av-area`, the sheet). "On a
   phone" is under 700 wide, or wherever the pointer is a finger
   (`pointer: coarse`: a phone on its side, a tablet). A laptop with a
   touch screen reports a fine pointer and is drawn as a desk.
2. What a finger meets is 44 px high or more (`.av-field`).
3. It has a name: a label drawn for its `id` (`ByLabel`), or an
   `aria-label` (`Aria`). A placeholder is not a name.
4. The keyboard fits the words (`Kind`, below).
5. Focus is visible, from the tokens.
6. A box of many lines grows to a cap and then scrolls inside itself.
7. Nothing moves when it takes the caret.
8. With a phone's keyboard up the line being typed is over it.
   `workspace.js` sets `data-keyboard` on the document while three things
   hold (`keyboardOn`, `workspace_field.js`): the pointer is a finger,
   the visual viewport is shorter than the layout one, and the caret is
   in a text field. Never for a pinch zoom at a desk or a phone's bars
   moving with no caret; it goes when the caret leaves, with or without
   a word from the viewport. While it is on, the field is brought into
   what can be seen of its scroller over the keyboard (`fieldBring`):
   whole if it fits, else the line being typed (`brought`, `caretShift`;
   the caret's line is measured in a copy of the box). When it is done
   is one pure rule (`brings`): when the caret arrives or the keyboard
   comes up under it, after a key, and, unless the person has scrolled
   away, when the visible height really changes or the layout does (a
   `ResizeObserver` on the field, all it is inside up to the frame, and
   what lies beside it in its scroller, whether or not it overflows
   yet; and a `MutationObserver` on that scroller, for a line drawn
   above the field a frame later, which changes no watched size: acted
   on at once, before the frame is painted). Never on a timer, never for a
   viewport event with the same height, and never on the viewport's
   `scroll` (on an iPhone that fires while the page pans under a
   finger). **The reader is not pulled back**: a scroll of the field's
   scroller that `fieldBring` did not make, within a second of a finger
   dragging or a wheel (`byHand`), means the person scrolled away, and
   from then only their own key or a new focus brings the line back
   (`returns`): a message arriving, the keyboard growing or the page
   settling move nothing. In a thread, a form's box with the caret is
   what is kept in view: the thread is not put on its end under it. The
   rules go off, and nothing is watched, when the field is taken off the
   page with the caret in it (a doc left with the keyboard up).
9. A box at the bottom of the screen keeps clear of the home indicator
   and sits on the keyboard (`--av-vh`, `--av-vo`), as the composer does.
10. At a desk with a mouse it is drawn exactly as it was: the phone
    rules are under 700 wide, under a finger, or under `data-keyboard`,
    only.

**The kinds** (`Field.hints`):

| kind | for | `autocapitalize` | `spellcheck` | `autocorrect` | `autocomplete` | `inputmode` | `enterkeyhint` |
|---|---|---|---|---|---|---|---|
| `Words` | prose | sentences | true | | | | |
| `Name` | a name, a title | none | false | off | | | |
| `Search` | a search box | none | false | off | off | search | search |
| `Email` | an email address | none | false | off | email | email | |
| `Code` | SQL, code, a slug, a key | none | false | off | off | | |
| `Url` | a web or database address | none | false | off | off | url | |
| `Number` | digits | none | false | off | off | numeric | |

A name is not capitalised: names here are often lower case (a thread's,
a tag's), and a caller that wants capitals says so in `attrs`. What the
caller passes in `attrs` comes last and wins (a form's "Other" box says
`enterkeyhint="next"`).

**A doc's editor on a phone** scrolls as one, and its text is never fewer
than five lines however much is written over it (`flex: 1 0 160px`: the
basis is those lines, never what is in it, so a long doc's text and
preview scroll inside and Save stays on the screen, on a phone and on a
tablet). **With the keyboard up** (`data-keyboard`) its text takes the
whole of what is left of the screen (it was the 32 px left under the
title, the tags and the answers); a query's SQL is no taller than what
is left; and the Why and Save row is not held at the foot (`position:
static`), so it never lies over the line being typed: Save is a scroll
away until the keyboard goes. On a phone on its side (170 px left) the
doc's text then shows two lines (62 px) and the SQL nearly four, really
seen; before, the held row lay over them.

**How to test.** `fieldOk(page, selector, { visible })`
(`playwright/lib/browser.js`) puts the caret in the box, takes the
keyboard's room (the visual viewport made `visible` px high) and answers
with what is wrong, in words: type under 16 px, a target under 44 px, no
name, the caret's line not wholly over the keyboard, or something lying
over that line (a head, a bar). The page must be a finger's
(`hasTouch`). A smoke asserts it
answers nothing, at 390 (330 in view) and 320 (250 in view), and that
the box at 1280 is drawn as it was. The parts' own rules are in
`assets/tests/TextFieldTest.elm`.

**Where each box stands.** On the parts now: the form's "Other" box, a
doc's answers, a doc's text, a query's SQL, a thread's rename box, a
doc's title and why, a view's name, a tag's name and meaning. The composer and the mock
viewer's note keep the same rules with code of their own
(`Workspace.Composer`, `Workspace.Review`) and move later, when they
have settled. The rest (the other one-line fields of docs, tags, views,
queries and connections, the Desk's and the lists' search boxes, an
archive's record, sign-in and a new workspace) already meet
the measurable points and move in later stages, a few at a time, each
with its desk proved unchanged. **Stage two** moved a thread's rename
box (it was 26 px high; under a finger it is the 44 px of the head's two
lines, laid over the line under it so nothing in the head moves; `Name`
kind), a doc's title (its look is bigger than 16 px and keeps its own
size) and its why, a view's name, and a tag's name (`Code` kind: a slug)
and meaning. A read-only box that only shows a link
or a key to copy is not a text field.

## The composer (`Workspace.Composer`)

The box a message is written in, under a thread and in a new thread. Its
rules are pure and in `Workspace.Composer` (tested in `ComposerTest`);
`Page.footView` draws what they say and `workspace.js` measures and does
the rest. They are kept apart from the page so a shared text area can
take them as they are.

**The composer on a phone.** `workspace.js` measures the pane the
composer is in and tells the page whenever it changes (`{type:
"composer"}` on `workspaceIn`: whether the main pointer is a finger,
whether the keyboard is up, the height the thread's head, the thread, the
foot's line, the chips, the images waiting and the box share, and the
head's height). The rows the rules themselves take away or make small are
part of that room, so what they decide never changes what is measured.
From that:

- **The box grows only so far** (`Composer.cap`, the box's `max-height`):
  the smaller of 160 px and the room that still leaves the thread a strip
  of 56 px (`Composer.strip`: two lines of a message, enough to see what
  is being answered), and never under one line (44 px). Under 160 px it
  is a whole number of lines, so none is cut in half at the box's edge.
  Past that the words scroll inside the box. Before anything is measured
  the sheet's 160 px stands. On a 320 px phone and on a phone on its side
  the box is one line with the keyboard up: there is no more room.
- **The chips are away while the keyboard is up** (`Composer.chips`),
  whatever is in the box, so nothing moves between one message and the
  next; they are back when the keyboard goes.
- **On a phone on its side the thread's head and the foot's line give
  way** with the keyboard up (`Composer.head`: with them a box of one
  line would leave the thread less than its strip; never while the
  thread is being renamed), and the images waiting to be sent are drawn
  small (30 px). They are back when the keyboard goes. With an image
  waiting there the thread has less than its strip: the box and the send
  button come first.
- **The frame never scrolls.** `.av-chat` clips (`overflow: clip`), so a
  browser bringing the caret into view cannot carry the composer off the
  keyboard; with the cap, the box and the send button are always wholly
  in the visual viewport.
- **The thread stays on its end as the box grows** if the reader was at
  the end (a `ResizeObserver` on the foot, and the frame after words are
  put in the box; their place, from the scroll's own record, is left
  alone when they had scrolled up).
- **Sending keeps the caret in the box**, so the keyboard stays up: a
  press on the send button, or on a failed message's Retry, does not take
  the focus (its `pointerdown` and `mousedown` are prevented; the click
  still acts), and after it the box is focused again (`Composer.refocus`:
  over a keyboard and at a desk; on a touch screen with no keyboard
  showing it is left alone, so none comes up unasked).
- **Enter says what it does** (`Composer.enterHint`, the box's
  `enterkeyhint`): "enter" on a touch screen, where Enter is a new line
  and the button sends; "send" where Enter sends.
- **The picker** (`@`, `#`) is never taller than the room over the box
  (`--av-above`, set by `workspace.js`; it scrolls inside itself) and its
  rows are 44 px.

**A draft for each thread.** The words in the box belong to the thread
they were written in. After every step of the page (`Page.draftFollows`,
its pure part `Page.follow`):

- When the thread shown changes, the words in the box are put by under
  the thread they were written in and the box takes the new thread's own
  (`Composer.switch`): from the page's own copy (`drafts`, so a browser
  that keeps nothing loses nothing while the page is open). The device
  is asked for a thread's kept words once, the first time the thread is
  opened in the page's life (`asked`, `workspaceUnstash`); after that the
  page's own copy stands. The answer is taken only by a box its person
  has not typed in (`touched`, `Composer.takes`), after whatever the box
  already holds (`Composer.took`). The new thread's box is a place of its
  own (0).
- The box's input says which thread it was drawn for (`DraftChanged`'s
  place). A key that arrives after the thread changed and before the box
  is drawn again carries the old thread's words: they are put by under
  their own thread (`Composer.typed`) and never reach the box now shown.
- The device keeps two things for a thread, apart, each written when it
  changes (`Composer.writes`, `workspaceStash`):
  `av-draft-<slug>-<the reader's account id>-<thread id>`, the words in
  its box, written only for a box this tab's person has had a hand in (a
  key in it, or its send: `Page.own`), and forgotten at the tap of send;
  and `av-unsent-<the same>`, the words of its messages not yet answered
  (on their way, or failed), a JSON list of `{ref, words}`
  (`Composer.encodeUnsent`), which
  typing never touches. **A send is forgotten only when it is answered**
  (or discarded): a message that fails keeps its words in its own row,
  with Retry and Discard (both leave the caret in the box), and on the
  device. Images are not kept.
- **Unanswered words go back to a box only when the page starts**
  (`Page.init` asks once; `workspace.js` answers for every thread of the
  person's in the workspace): they are put in their thread's box, before
  its own words, a blank line between (`left`, `Composer.box`), and stay
  kept until the person types there or sends. They go to the box and not
  to a failed row because the page cannot tell, after a reload, whether
  the server took the message (`client_ref` is echoed, not kept): words
  in the box are plainly the person's to send or delete. When the
  thread's log is read, those that equal a message of the reader's in
  that thread from the last two minutes are forgotten
  (`Page.forgetSent`, `Composer.unanswered`, `Composer.rebox`): the send
  was taken and only its answer was lost, so one tap cannot send it
  twice. A tab already open never takes them: a failed message has its
  Retry in the tab that sent it.
- A thread's row in the list says "Not sent" (`Page.notSent`) while a
  failed message of the reader's waits there, or unanswered words put
  back at the start are still in its box. The mark and those words stand
  where the preview (or the agent's status) would, and the agent's work
  beside them is its mark alone, so the line is not squeezed on a phone.
- A message on its way belongs to its thread (`Pending.thread`): it is
  drawn there only, answered wherever the reader is by then, and Retry
  sends it to its own thread.
- **Two tabs.** `workspace.js` passes on the window's `storage` event
  for a draft's key and for the unanswered list's (`{type:
  "stash_changed"}`, the list's with what it held before). The rules, so
  that two tabs can never pass words back and forth (a tab slow to hear
  once put older words back under the tab being typed in, and letters
  were lost):
  - A tab writes a thread's words when its own person types in that
    thread's box, sends or discards. A step that only hears the device
    (`Page.hears`) writes nothing, but for the two cases below.
  - A box that has been typed in follows nothing another tab writes; no
    box is ever filled or changed by what another tab writes.
  - A thread's kept words went away in another tab (`Composer.follows`):
    a box never typed in here held only what the device kept, and
    empties.
  - The same, and this tab's box, typed in, holds words
    (`Composer.rewrites`): the device would keep nothing of them (the
    last writer's word stands, and a reload would give an empty box), so
    this tab writes its own back, once. It cannot go round: only a key
    going away is answered, never a key changed; what is written back is
    words, not a key going away; and a tab whose box is empty or was
    never typed in writes nothing.
  - A message was sent from another tab with exactly the words this box
    holds (`Page.sentAt`, `Composer.sentElsewhere`: an entry new to the
    unanswered list that is not this tab's): the box empties, typed in or
    not, and a typed-in box's kept words are forgotten, so one more tap
    cannot send them twice. A box that has moved on by a single character
    is left and its words stay kept: words are never lost.
  - The unanswered list is one key for every tab. Each entry carries its
    message's `client_ref` (`Composer.ref`: the page's count of its
    sends, the clock's last digits, and a few random characters made once
    when the page loaded, the `tab` flag from `app.js`, so two tabs' refs
    never meet); `workspace.js` reads the key and merges a
    tab's own entries into it on every write, and takes out only that
    tab's (those it wrote, and those the page took into its boxes as it
    started), so a send that fails in each of two tabs keeps both.
- Log out takes every such key away (`Device.forget`).

A new thread left unsent keeps its words for the next new thread (its
images and the camera's line are thrown away, as before). A thread begun
from the Search Desk takes the search's words first; words already
written for a new thread (in the page, or kept on the device) are kept
after them, a blank line between.

## Skills (`Workspace.Skills`)

`<pageBase>/skills` and `<pageBase>/skills/<name>`, a section on the
shared frame, read only (the server: docs/api.md, "Skills"). A
workspace's skills are what its project's repository holds under
`.claude/skills/<name>/SKILL.md`; the instance fetches nothing, the
workspace's deployer sends them, and the page reads `GET skills` and `GET
skills/<name>`. A name is the server's (lowercase letters, digits and
hyphens, a letter or a digit first, 64 at most: `Route.skillName`);
anything else is no address.

- **The rail.** Its head (the frame's, no height of its own) is one box:
  a line for what was said, a magnifier that opens the Search Desk over
  the skills (`#av-skills-search`, `<base>/search?in=skills`; under
  360px the slim bar's is the one), and the section's one action,
  **Sync** (the quiet button, `av-btn-secondary`: the section is for
  reading). A skill opened from the Desk has the search's strip under
  its head and its words marked ("The Search Desk", "Skills, a third
  kind"). The
  rows are the skills by name: the name (the folder's, in the mono face)
  and what its frontmatter says it is for, two lines at most ("No
  description" where it says none), links marked `data-rail-row`. Its
  foot is one fixed line, the last sync: "6 skills, synced 2 h ago from
  3f2a9c1" ("No skills, never synced" before the first).
- **Sync** asks; it fetches nothing. Any member may press it: `POST
  skills/sync-request`, a request the deployer hears. While one is
  pending (the list's `pending`, or the answer to the press) the head
  says "Asked 2 min ago by bo: waiting for the deployer" where the button
  was, the button gone: the head keeps its height, so nothing under it
  moves. Once the request is ten minutes old the server takes a new ask
  (`Skills.freshFor`), so the button is back beside "...: no answer
  yet". A refusal (`429 rate_limited`) is said on the same line, in the
  server's words. The agent is named as everywhere (`Config.deployerName`).
- **The content.** A skill's head: its name, and under it "Synced from
  3f2a9c1, 2 h ago, by the deployer" (the sync that added or last changed
  that skill; `Workspace.Actor`, `Workspace.Time`). Then the
  frontmatter's description as a lead line, `SKILL.md` from `body_line`
  on (`Skills.body`: the frontmatter is not drawn), "Other files in this
  skill" (each path and size, said to live in the repository: the
  instance holds their names alone, so none is a link) when there are
  any, and the record (decision 12): when, the agent with its AGENT chip,
  who made its key, who asked for that sync and their role then, the
  whole commit, `SKILL.md`'s size and sha256. It reads at a doc's measure
  and in a doc's type (the same classes: `av-docs-detail-head`, `av-doc`,
  `av-md`).
- **A skill's words are data.** They are drawn by `Workspace.Markdown.view`,
  the renderer Docs use: every piece is `Html.text`. Raw HTML is its
  characters, a link is its words and its address in brackets and never
  an anchor (as in a doc), a `chart` fence is code (a skill runs no
  query), and the doc chips (`#doc:`) are not resolved. Nothing on the
  page runs, follows or obeys what a skill says.
- **Nothing picked**: "Pick a skill to read it." **None yet**: "No
  skills yet." and what skills are and how they get here (the
  repository's path, the deployer sends them, Sync asks it to), said
  once: in the content from 1024px (the rail's list is blank there), in
  the rail under it, where the rail is all there is.
- **Not there.** A name that names no skill, or a skill a sync removed
  while it was open (`GET skills/<name>` answers the unknown answer), is
  the section's own "No skill of that name here." in the content, with
  the rail beside it: never the shell's unknown page, never an error.
- **Live.** The lobby's `activity` `{kind: "skills", event}`: `synced`
  reads the list and the open skill again (what is drawn stays until the
  answer lands), `requested` the list (for its `pending`), only while
  the section is open. **The bell hears neither** (`Bell.heard`): a sync
  and an ask write no bell entry on the server, so there is nothing new
  for it to read, and Skills has no count anywhere.
- Leaving the section drops its model; coming back reads it afresh.

A thread's head offers its starter (and any owner) "Move to my agent" or
"Move to the deployer" (`POST threads/:id/agent`) while the starter has
an agent; a builder's line is "<person>'s agent" from its `author.for`.

## The wire (PR 2's server; docs/api.md)

The Workshop's people's API at 0.15.0 (its docs/workshop.md "The API"),
under `apiBase`, every answer the `{ok, ...}` envelope, every request
with `x-csrf-token`. What the client reads of v2's additions is noted:

| request | |
|---|---|
| `GET <apiBase>?before=`, `GET <apiBase>?archived=1\|all&before=`, `GET search?q=&in=&state=&from=&prefix=1&exact=&offset=`, `GET threads/:id/matches`, `GET threads/:id?around=` | the Search Desk's ("The Search Desk"; docs/api.md, "Searching everything"); the list (`role`, `me`, `shortcuts`, `threads`, `more`, `people`; also `workspace`, which the shell does not need: it has the name and role from `<meta name="me">`) |
| `GET threads/:id?before=` | a thread (`thread`, `pinned`, `messages`, `more`, `people`, `reactions`, `doc_events`, `record`) |
| `POST threads`, `POST threads/:id/messages` | a message: JSON `{text, client_ref}` or multipart with `images[]`; answers `{message, thread}` |
| `POST threads/:id/read`, `/title`, `/archive`, `/unarchive`, `/pin`, `/unpin`, `/agent` | |
| `POST threads/:id/archive-card`, `POST threads/:id/archive-cards/:card/answer`, `POST threads/:id/record` | "Archive?" (answers `{message}`); a tap, `{answer: archive \| keep, at}` (answers `{message, answer}`); an archived thread's `{summary, questions, at}` (answers `{record}`) |
| `POST threads/:id/forms/:form/answer` | `{answers}`; answers `{message, answer}`: the form's own message, answered (read), and the answering one (it arrives on the thread's channel too) |
| `POST messages/:id/answer` | `{answer: approve \| decline}`; answers `{card}` (the card's message) |
| `POST messages/:id/react` | `{reaction}`; answers `{message_id, reactions}` |
| `POST docs/:doc/pin`, `/unpin`, `doc-views/:view/pin`, `/unpin` | `{kind, slug, pinned, doc}`; the first page of `GET docs` and `GET doc-views` carry `pins`, a doc and its history `pinned` |
| `GET releases?before=` | `{live, releases, more}`; a release's `by: {kind, name}` says who recorded it (`kind` `deployer`, `builder`, or `user`; the deployer's name "Agent"; absent: the deployer) |
| `POST agents/deployer` | an owner's: `{agent, key, revoked}` (the settings' Agents panel) |
| `GET agents`, `POST agents/mine`, `agents/requests`, `agents/requests/:id/approve\|decline\|cancel`, `agents/reveal`, `agents/mine/revoke`, `agents/:id/revoke`, `agents/route` | My agent (the settings' Agents panel) |
| `GET members`, `GET members/events`, `POST members/:id/role`, `DELETE members/:id`, `POST leave` | Team |
| `GET invites`, `POST invites`, `DELETE invites` | the settings' Members and invites |
| `GET skills`, `GET skills/<name>`, `POST skills/sync-request` | Skills: `{skills, last_sync, pending}`; `{skill}` (a 404 is the section's not-found); `{}` in, `{pending, asked}` out |
| `GET bell?before=`, `POST bell/read` | the bell's entries and count; `{items}` read, answers `{unread}` |
| `GET doc-links` | the `#` picker's docs, views, queries (asked only while Docs is shown) |

A 404 from the list or a thread (a thread id that names nothing, another
workspace's) is the unknown answer, and the page shows the shell's
unknown page (`Out.NotFound`), never an error line.

Images are fetched by the `url` each message carries.

The socket: `/socket` with `_csrf_token` as its connect param; topics
`w:<workspace uuid>:lobby` (`activity`, whose `kind` may be `skills`,
`members`, `agents`, `logo`, `photo`, `doc`, `docs`, `release`; and the reader's own `read`,
`note`, `pinned`, `doc_pinned`, `role`) and `w:<workspace uuid>:t:<thread id>` (`message`,
`card`, `status`, `thread`, `reactions`, `typing`, `doc_event`, `search_event`); the page
sends `typing` up the thread's channel. `workspace.js` joins only a topic
matching `^w:[0-9A-Za-z-]{1,64}$`, and leaves the old workspace's lobby
and thread before joining another's. A lobby the server closes after
letting the page in (the reader removed, or gone in another tab) is told
to the page as `left`; the page reads the list again, and the unknown
answer then means `Out.Gone`.

Every answered join of a thread's channel (the first included) reads the
thread again (`joined`), even while its first read is still on its way: a
message written between that read and the join came on no channel. A
read never takes a message off the page: one the page already holds,
newer than the read's newest, stays (two reads can answer out of order).

**A send the server was too busy to read** (`Workspace.Busy`). A message
with images takes an upload slot, two for an account, and an account's
own agents take theirs from the same two, so a person's picture can meet
their agents' uploads (`429 upload_busy`). The message stays drawn as on
its way and goes again by itself after two seconds (the refusal's
`retry_after_s`), three times; a fourth refusal is said in place with
Retry, as any other refusal is at once. Discarded meanwhile, it is not
sent again.

## Ports

| port | direction | module |
|---|---|---|
| `workspaceOpen : { topic : String, thread : Int } -> Cmd msg` | join the workspace's lobby and a thread (0: none) | `Workspace.Page` |
| `workspaceClose`, `workspaceScroll`, `workspaceFocus`, `workspaceTyping`, `workspaceViewer`, `workspaceGuard`, `workspaceStash`, `workspaceUnstash` | as the Workshop's (`workshop*`) | `Workspace.Page` |
| `workspaceIn : (Value -> msg) -> Sub msg` | channel events, whom the mouse is on, scroll, paste, viewer, connection, stash, the composer's pane measured | `Workspace.Page` |
| `workspaceBell : Maybe String -> Cmd msg` | the bell listens to a workspace's lobby (its topic prefix) or stops | `Workspace.Bell` |
| `workspaceBellIn : (Value -> msg) -> Sub msg` | the lobby's lines for the bell | `Workspace.Bell` |
| `photoDo : Value -> Cmd msg` | choose a file, cut the square, let the picture go | `Photo` |
| `photoIn : (Value -> msg) -> Sub msg` | a file chosen, opened, refused, cut | `Photo` |
| `zoneSeen : (Value -> msg) -> Sub msg` | the tab is looked at: this browser's time zone, and when | `Zone` |
| `workspaceNews : (List String -> msg) -> Sub msg` | the workspaces to look again at (none: all; it began to listen) | `News.Live` |
| `workspaceFind : { root, words, message, n, row } -> Cmd msg` | mark a search's words in a pane (`root`: its element's id) and bring a message (else the first mark) into view, once for each `n`: an asking repeated before that was done goes on waiting | `Workspace.Page` (the Search Desk, and a thread or a doc opened from it) |
| `workspaceDesk : String -> Cmd msg` | the Search Desk's pane: `pageup`, `pagedown`, `halfup`, `halfdown` scroll it; `hold` keeps what is on its screen where it is, in the frame older messages are drawn above | `Workspace.Page` (the Search Desk) |
| `deviceForget : () -> Cmd msg` | logged out: what the browser kept for the person outside the session (`av-searches-*`, `av-opened-*`, `av-draft-*`, `av-unsent-*`) is removed | `Device` (`Main`) |
| `deviceKeep : { key : String, value : String } -> Cmd msg` | the workspaces this person has opened on this device, kept under `av-opened-<id>` (the only keys it writes) | `Device` (`Main`) |
| `workspaceCopy`, `workspaceCameraAnswer` | a key's or a link's Copy; the camera (unwired) | `AgentPanel`, `Camera` |

`app.js` installs them: `installPhoto(app)`, and `installWorkspace(app, csrf, { Socket })`, with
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
