# Vendor notes: elm-client

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/elm-client/`, MIT,
Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the folder
above). Rewritten for this repository.

## Through the Workshop: third-party sources

The Workshop's `VENDOR.md` (drafted 2026-12-02) says no prose was copied
from any source. Sources it read and restated, with their licences:

- rtfeldman/elm-spa-example @ cb32acd73c3d346d0064e7923049867d8ce67193,
  MIT, Copyright (c) 2017-2018 Richard Feldman and contributors (its
  notice is in `LICENSE-upstream.txt`): Main as a page union with
  `Html.map`/`Cmd.map`, opaque identifier modules, and a `Status a`
  type that the Workshop's skill followed closely (the reason its
  notice travelled).
- Richard Feldman's talks and "Tour of an open-source Elm SPA", Evan
  Czaplicki's "The Life of a File" (through an Elm Radio episode): ideas
  only.
- elm/json 1.1.4, elm/html 1.0.1, elm/browser 1.0.2,
  elm-explorations/test docs (BSD-3-Clause): API facts.
- NoRedInk/noredink-ui (BSD-3-Clause): one idea.

`LICENSE-upstream.txt` here is the Workshop's file, byte for byte.

## What changed in this port

- The `Status a` type was replaced by this repository's own `Load a`
  and `Open` (`assets/src/Workspace/Skills.elm`), so the one passage
  that followed elm-spa-example closely is gone. The MIT notice is
  kept anyway: the structure in section 2 still descends from that
  work's ideas, and carrying a notice costs nothing.
- The `optionalField` snippet was dropped in favour of a pointer to the
  same function in `assets/src/Workspace/Api.elm` (it came into this
  repository with the Workshop's client).
- The view test now quotes `assets/tests/DocsTest.elm` instead of a
  `Ui.Button` example this repository does not have.
- Dropped: the elm-review rule list (this repository has no elm-review
  config or dependency), avh4/elm-program-test (not a dependency), the
  rule that an outgoing port carries a `Value` (the ports here send
  typed records and strings: `docs/client.md`, "Ports"), opaque types
  for identifiers (not this codebase's practice).
- Added: where things live here (`Main`, `Route`, `Workspace.Route`,
  `Session`, `Workspace.Page` and its `Out`, `Ui.TwoPane`,
  `Workspace.Sections`), "Words are text", and the mistakes this
  repository's tests catch.

## Checked against this repository (v2 at a20d4a3)

- `assets/elm.json`: Elm 0.19.1, elm/http 2.0.0, elm-explorations/test
  2.2.0; no elm-review, no elm-program-test.
- `Main`'s `Page` union and message names (`PressedLogOut`, `UrlChanged
  Url`, `GotMe (Result Api.Error Auth.Me)`): `assets/src/Main.elm`.
- `optionalField`: `assets/src/Workspace/Api.elm`, with the doc comment
  "its default only when it is absent".
- `Html.Keyed` is used in `assets/src/Workspace/Page.elm`.
- `assets/build.js` sets `optimize: deploy`.
- The colour and `title` checks: "no Elm file writes a colour, and none
  uses a title for a tip" in `test/aveline_web/design_tokens_test.exs`.
- The local package cache path exists on the machine this was written
  on.

## Not verified

- The decoder behaviours (`Decode.maybe (Decode.field ...)` turning a
  wrong type into `Nothing`; `nullable` failing on an absent field) and
  the `Html.Lazy` equality rules were compiled and run by the Workshop
  (its specialist pass, 2026-12-02, Elm 0.19.1), not rerun here.
- "A message that arrives for a page no longer shown changes nothing"
  describes `Main.update` as read, not as tested.
- The Workshop summarised the talks from secondary sources.
