---
name: elm-client
description: Use when writing or changing Elm client code in assets/src (a page, an update, a decoder, a port, a route, an elm-test test). Covers state modelling, where things live, decoders that survive a deploy, ports, and APIs checked against the pinned package version. Not for what a screen should look like (use visual-hierarchy), which shared piece or token to use (use frontend-components), or other code.
---

# Elm client

Elm's compiler catches type errors, not wrong behaviour. No runtime
exceptions is not no bugs: a decoder that silently defaults, a catch-all
branch that eats a new case, a layout that jumps all compile.

Read `docs/client.md` first: it says what is where, how the shell mounts
a workspace's page, the frame every section uses, the wire and the
ports. Elm owns every view and every URL; there is no LiveView and no
server-rendered page but the one shell (`AGENTS.md`).

## 1. Check the API, do not remember it

- Read `assets/elm.json`. For every package you call, read that exact
  version's source or `docs.json` in the local Elm package cache
  (`~/.elm/0.19.1/packages/<author>/<name>/<version>/`). Remembered APIs
  are often from another major version (elm/http 1.x had `Http.send`;
  2.x, which this repo pins, does not).
- Add no dependency without the owner (`AGENTS.md`).
- Run the formatter, the compiler and the tests on what you touch;
  `bin/check` runs all three (`elm-format --validate`, `elm make`,
  `elm-test`), and `AGENTS.md`, "Commands", has the compile line alone.

## 2. Where things live

- **`Main`** owns the URL, the session and the page union (`Page`:
  `HomePage`, `WorkspacePage`, `LoginPage`, ...) and little else. It
  wraps a page's messages and commands with `Html.map` and `Cmd.map`;
  a message that arrives for a page no longer shown changes nothing.
- **`Route`** owns the app's addresses and **`Workspace.Route`** the
  addresses under a workspace (`fromUrl`, `toPath`). Links are built
  from a route; never concatenate a URL in a page.
- **`Session`** is who is reading and their workspaces. It lives once,
  in `Main`, and is handed down; a page never keeps its own copy.
- **A workspace's page** is `Workspace.Page`: `init`, `open`, `update`,
  `view`, `subscriptions`. It tells the shell what happened with a value
  (its `Out`: `Go path`, `NotFound`, `Gone`, `RoleChanged role`, ...),
  never by reaching into the shell's state.
- **A section** is drawn through the shared frame (`Ui.TwoPane.view`
  from `Workspace.Page`) and listed once in `Workspace.Sections`. A new
  section uses both; it never brings a frame of its own.
- **The wire** is `Workspace.Api` (decoders, encoders, requests) and
  `Workspace.Http` (the `{ok, ...}` envelope, the one CSRF retry).
- **Modules grow around a type, not a layer.** Keep a growing module
  whole until a data type emerges, then move the type with its decoder,
  helpers and small views into its own module (`Workspace.Actor`,
  `Workspace.Time`). No `Types.elm`, `Decoders.elm`, `Helpers.elm`.
- **Not every widget needs its own Model and Msg.** Start with a view
  function taking data and message constructors; give it state and an
  `update` only when it owns state the page should not see
  (`Ui.Chrome`: the drawer's open state and nothing else).

## 3. Make impossible states impossible

- A custom type, not booleans and Maybes that can disagree.
  `assets/src/Workspace/Skills.elm` models what the section can be
  showing as two closed types, and the view has one branch for each:

```elm
type Load a
    = Loading
    | Loaded a
    | Failed String


type Open
    = NonePicked
    | Waiting
    | Got Skill
    | Missing
    | Refused String
```

- Store a fact once and derive the rest; no `count` beside the list it
  counts.
- Narrow arguments: a function receives the few fields it needs (a
  small record, or an extensible record `{ a | name : String }` for
  arguments only), not the whole model.
- Reserve the loaded content's space while waiting, so nothing moves
  when it arrives (`AGENTS.md`, "UI").

## 4. Messages and update

- Name messages for what happened: `PressedLogOut`, `UrlChanged Url`,
  `GotMe (Result Api.Error Auth.Me)`; not `SetLoading True`.
- Keep each `update` branch a few lines: call a helper returning the
  next model and its command. Never call `update` recursively to "send"
  a message.
- Write every case of your own custom type out. A `_ ->` over it
  silently swallows the variant someone adds next month.
- Logic sits in plain functions that tests can call; an effect the
  caller should run is returned as data (the `pure-core` skill,
  section 5).

## 5. Decoders that survive a deploy

During a deploy an open page built from the old client meets the new
server, and a fresh page can meet a server that is still the old one.

- A field you add is optional on the client until every server sends
  it. Use `optionalField` in `assets/src/Workspace/Api.elm`: it gives
  the default only when the field is **absent**, and a present field of
  the wrong shape still fails.
- Do not use `Decode.maybe (Decode.field "x" d)` for that: it also
  turns a present field of the wrong type into `Nothing`, hiding a real
  bug.
- `Decode.field "x" (Decode.nullable d)` means present and maybe null;
  it still fails when `x` is absent.
- A string the server may extend (a kind, a state): decode an unknown
  value to an explicit variant where the screen can degrade, and fail
  loudly where a wrong guess would mislead.
- The server decides; the client draws. Do not re-make a decision the
  server owns (who may answer a card, whether a name is valid): read
  the server's answer, and show a refusal in the server's words.
- Test a decoder against a fixture in the server's shape
  (`assets/tests/SkillsTest.elm`).

## 6. Ports

Only for what Elm cannot do: the socket, scroll and focus, the
clipboard, the viewer, charts (`docs/client.md`, "Ports", lists every
one and which module owns it). An incoming port carries a
`Json.Decode.Value`; decode it in Elm and handle the error branch. Keep
ports few, each with one owner on the JavaScript side
(`assets/js/workspace/`), and keep the logic in Elm, where it is typed
and tested. No inline script and no second bundle (`AGENTS.md`, "CSS/JS").

## 7. Html.Lazy and Html.Keyed

- `lazy` skips work only when every argument is the same as last time:
  primitives by value; records, lists and custom types by reference.
  Pass a stored model field, not a record or list built in `view`, and
  do not build the function inline (a fresh lambda never matches).
  Measure before adding it.
- `Html.Keyed` key: a stable, unique id from the data, never the list
  index. Use it where items are inserted, removed or reordered and
  focus, input text or scroll must follow the item (a thread's
  messages).

## 8. Words are text

A person's or an agent's words are drawn with `Html.text`. Markdown goes
through `Workspace.Markdown.view`, which draws every piece as text, and
a message's words through `Workspace.Text`; neither produces markup from
what was written (`docs/client.md`, "Skills"). Never
set `innerHTML` through a port to draw someone's words.

## 9. Tests (elm-explorations/test, `assets/tests/`)

Test what the compiler cannot see: decoders against fixtures, routes to
addresses and back, the result of an `update` step, and the states of a
view that are easy to get wrong: what is drawn in each state, and what a
control sends. From `assets/tests/DocsTest.elm` (a tag chip filters the
list):

```elm
start DocList
    |> withList
    |> html
    |> Query.findAll [ class "av-doc-filter" ]
    |> Query.first
    |> Event.simulate Event.click
    |> Event.expect (DocsMsg (Docs.Filter "area:ci"))
```

A rule from the product gets a test written from the rule, not from the
code. Which kind of test to reach for is the `unit-tests-first` skill.

## 10. Common mistakes

- An API recalled from another version.
- `_ ->` over your own type.
- `Maybe.withDefault` hiding a failure the reader should see.
- `Debug.log` left in `assets/src` (the deploy build in
  `assets/build.js` compiles optimized, which refuses `Debug`).
- A colour written in a view, or a `title` used for a tip: both fail
  `test/aveline_web/design_tokens_test.exs` (tips are `data-tip`).
- A head given its own height, or a section given its own frame
  (`docs/client.md`, "Every section's frame").

## What this is not

Not the client's reference: `docs/client.md` is, with
`docs/design-system.md` for the sheet and `AGENTS.md` for the rules that
bite. Where this skill and they disagree, they win.
