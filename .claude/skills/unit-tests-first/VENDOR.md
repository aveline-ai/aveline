# Vendor notes: unit-tests-first

Written here on 2026-12-14 from this repository's own practice. No
third-party text, and nothing taken from the Workshop's skills library.
It is under this repository's licence.

## What it rests on

- `docs/testing.md` (the suites, tenancy, the test rules, the smokes)
  and `AGENTS.md`, "Functional Elixir": "every pure function
  unit-tested, table-driven over its state space; a rule comes from
  what the product should do, not from the code".
- The owner's words in the brief for this port: unit tests are "the
  best bang for your buck and if you keep things as pure as possible
  you can unit test ... everything and they run fast".

## Checked against this repository (v2 at a20d4a3)

- The table test quoted is `test/aveline/cards_rules_test.exs` as
  written (the `@cards` comprehension and "every card x every action x
  every caller", with its `24 * 5 * 5` count).
- `test/aveline/limiter_rules_test.exs` passes the time as an argument
  (`Rules.reserve(%{"a" => {990, 1}}, [@a], 1_000)`).
- The file patterns in the first table exist: `*_rules_test.exs`,
  `*_commands_test.exs`, `*_refusal_test.exs` under `test/aveline/`;
  `assets/tests/*.elm`; `test/aveline_web/chat/door_matrix_test.exs`;
  `playwright/test-*/test.js`; `playwright/lanes.txt`.
- `Aveline.Concurrently.run/2`: `test_support/concurrently.ex`.
- `stableBox`, `stableProp`: `playwright/lib/browser.js`
  (`docs/testing.md`, "Test rules"). `frameHolds`:
  `playwright/lib/frame.js`.
- The commands: `bin/check`, `bin/check --changed`, `bin/smokes-for -v`
  as their own headers describe them; `AVELINE_TEST_DATABASE=... mix
  test` as in `AGENTS.md`.

## Not verified

- The "Cost" column is orders of magnitude, not measurements.
- "One or two door tests per door is enough when the rules have their
  own table" is advice. The repository's door tests are in places far
  more thorough than that (every refusal a request reaches, byte for
  byte); where a brief or `docs/testing.md` asks for more, do more.
- Section 7 (changing or deleting a test) is advice; no check enforces
  it.
