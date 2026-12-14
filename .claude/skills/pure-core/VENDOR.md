# Vendor notes: pure-core

Written here on 2026-12-14 from this repository's own practice. No
third-party text, and nothing taken from the Workshop's skills library.
It is under this repository's licence.

## What it rests on

- `AGENTS.md`, "Architecture" and "Rules that bite" ("Functional
  Elixir"), and `docs/decisions.md`, decisions 7 and 13. The skill
  restates none of their rules as its own; it points to them.
- The owner's words in the brief for this port: "I love functional
  programming, keeping things pure, love unit tests".

## Checked against this repository (v2 at a20d4a3)

- The door excerpt is `Aveline.Queries.create_json/3`,
  `lib/aveline/queries.ex`, as it stands (comments added); the same
  excerpt is in `AGENTS.md`.
- `Commands.parse_create/1` and `decide_create/2` are in
  `lib/aveline/queries/commands.ex`; their tests in
  `test/aveline/queries_commands_test.exs` use `ExUnit.Case, async:
  true` and no database.
- `Aveline.Cards.Rules` exposes `states/0`, `callers/0`, `actions/0`
  and returns `{:ok, {:answer, :approved, :owner}}` and the like
  (`lib/aveline/cards/rules.ex`).
- The reasons quoted (`:not_found`, `{:invalid, :sql, :not_a_query}`,
  `{:conflict, {:changed, base, current}}`) are in the `@type t` of
  `lib/aveline/queries/refusal.ex`.
- The marker "Pure: data in, data out." and what the guard forbids:
  `test/aveline/guards_test.exs` and `AGENTS.md`.
- `Ui.Chrome.update : Msg -> Chrome -> ( Chrome, Effect )` and the Elm
  test quoted: `assets/src/Ui/Chrome.elm`, `assets/tests/ShellTest.elm`
  ("a tap beside it closes it too"), copied as written.
- `Out` and its variants: `assets/src/Workspace/Page.elm`.
- Every path named exists (the port's path check).

## Not verified

- Section 2's table ("Getting an effect out of the middle") and section
  6 ("Signs you have left the path") are advice drawn from the code's
  shape, not rules any test holds. The limiter row describes
  `lib/aveline/limiter.ex` and `lib/aveline/limiter/rules.ex` as read,
  not as traced call by call.
- "A wasted read on a refusal is cheaper than a decision nobody can
  test" is a judgement.
