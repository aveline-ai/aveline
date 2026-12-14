---
name: unit-tests-first
description: Use when about to write, change or delete a test in this repo, or when deciding how to prove a change works. Covers which kind of test to reach for (a unit test of a pure function by default, a door test, a race test, a browser smoke only for what the others cannot prove) and how to write each as a table. Not for making code testable (use pure-core) or for hunting a bug (use diagnosing-bugs).
---

# Unit tests first

Most of what this product does is a decision, and a decision here is a
pure function (`AGENTS.md`, "Functional Elixir"). So most of what needs
proving can be proved by calling a function with data and comparing the
answer: no database, no server, no browser, thousands of cases a second.
Reach for a slower kind of test only for what a unit test cannot see,
and say what that is.

`docs/testing.md` is the reference for the suites, the databases and the
commands; it wins over anything here.

## 1. Pick the cheapest test that can fail for the right reason

| What you need to prove | The test | Where | Cost |
|---|---|---|---|
| A rule decides correctly for every input | Unit test of the pure function, as a table | `test/aveline/*_rules_test.exs`, `*_commands_test.exs` | microseconds, `async: true`, no database |
| Every refusal says exactly these bytes | Unit test of the area's renderer | `test/aveline/*_refusal_test.exs` | microseconds |
| An Elm decoder, a route, an update step, a view's state | elm-test | `assets/tests/*.elm` | milliseconds |
| A door is wired right: the route, the pipeline, who gets in, the write lands, the envelope | Door test through the router | `test/aveline_web/**` | a request and a sandboxed database |
| Another workspace can never see or touch it | A row in the door matrix | `test/aveline_web/chat/door_matrix_test.exs` | one row |
| Two requests at once leave one winner | Race test with `Aveline.Concurrently.run/2` | beside the door's tests | several requests |
| It is drawn, fits a phone, and nothing moves | Browser smoke | `playwright/test-*/test.js` | a server, a browser, seconds to minutes |

Read the table top down and stop at the first row that can prove it.
Two questions decide:

- **Is the thing a decision or a wiring?** A decision (may this caller
  spend this card, is this name valid, what does this message say) is a
  unit test. A wiring (does the route reach the door, does the store's
  statement do what the decision named) is a door test, and one or two
  of them per door is enough when the rules have their own table.
- **Would the cheaper test still pass if the bug were there?** If a
  unit test of the rule would stay green while the page is broken (the
  bug is in CSS, in a port, in the socket's timing), the unit test is
  not the proof. Go down one row, not to the bottom.

If the only way to test a rule is through a door or a browser, the rule
is in the wrong place: move it into a pure module first (the `pure-core`
skill), then test it there.

## 2. A unit test is a table over the state space

Write the product's rule again, independently, as data or as clauses,
and compare the module against it for every combination. The model is
`test/aveline/cards_rules_test.exs` over `lib/aveline/cards/rules.ex`:

```elixir
@cards for state <- [:pending, :approved, :declined, :withdrawn],
           spent <- [false, true],
           role <- [nil, :owner, :member],
           do: %Rules{state: state, spent: spent, answered_role: role}

test "every card x every action x every caller" do
  cases = for card <- @cards, action <- Rules.actions(), caller <- Rules.callers(), do: {card, action, caller}
  assert length(cases) == 24 * 5 * 5

  for {card, action, caller} <- cases do
    assert Rules.decide(card, action, caller) == expected(card, action, caller),
           "#{inspect(card)} #{inspect(action)} by #{inspect(caller)}"
  end
end
```

What makes it worth copying:

- **The whole space, not examples.** Every state x every action x every
  caller. The count is asserted, so a state added to the module without
  a row here fails.
- **`expected/3` is written from the product's rule** (`docs/agents.md`),
  not by reading the module. A test derived from the code proves the
  code equals itself.
- **The failure message names the case**, so a red run says which
  combination broke without a debugger.
- **Then a few named tests** for the rules a person would state in a
  sentence ("only an owner's tap approves"), so the intent survives a
  refactor of the table.

For a parser or a validator the table is rows of input and expected
answer, including the first refusal when two fields are wrong
(`test/aveline/queries_commands_test.exs`). For a renderer it is every
reason and its exact bytes (`test/aveline/queries_refusal_test.exs`): a
new reason gets a row.

Time, randomness and config are arguments, so a unit test passes them:
`Rules.reserve(%{"a" => {990, 1}}, [@a], 1_000)` in
`test/aveline/limiter_rules_test.exs` is a rate limiter tested with no
clock and no sleep.

## 3. Elm

- A decoder: decode a fixture in the server's own shape and compare the
  typed value (`assets/tests/SkillsTest.elm`). One per wire shape, plus
  the absent-field and wrong-type cases for a field that is optional.
- A route: every address to its `Route` and back
  (`assets/tests/RouteTest.elm`).
- An update step: call `update` with a message and a model, compare the
  pair (`assets/tests/ShellTest.elm` for `Ui.Chrome`).
- A view's state: `Test.Html.Query` for what is drawn and
  `Test.Html.Event` for what a control sends, for the states that are
  easy to get wrong (a busy button sends nothing; a member sees no
  owner's control). Not a pixel: that is a smoke.

## 4. Door tests: the wiring, once

A door test goes through the router with a real session or key
(`AvelineWeb.ConnCase`, `AvelineWeb.ChatCase` in `test_support/`). Use
it for what only the assembled door can show: the caller's kinds (an
owner, a member, a builder at a deployer's door, a stranger getting the
unknown answer byte for byte), that a refused request wrote nothing,
that the write the decision named is the row that exists. Do not repeat
the rule's table through the door: one accepted case and the refusals a
request can actually reach.

A new door under a workspace also needs its row in the door matrix, or
the suite fails (`docs/testing.md`, "Tenancy").

## 5. Smokes: only what a browser can see

A smoke proves layout and liveness: the page at 390 and 1280, nothing
moving when a control changes, a message arriving live in a second
browser, the frame's measurements (`playwright/lib/frame.js`). It is the
slowest and the flakiest kind, so:

- Add a step to the smoke that already walks that page before adding a
  smoke; a new smoke is a folder and a row in `playwright/lanes.txt`.
- Measure only what is drawn and still (`stableBox`, `stableProp` in
  `playwright/lib/browser.js`); wait for a condition, never a fixed
  time (`bin/test-lint` fails a sleep before an assertion).
- Do not assert a rule in a smoke that a unit test already holds.

## 6. Run them while you work

```bash
AVELINE_TEST_DATABASE=<yours> mix test test/aveline/cards_rules_test.exs   # one file
bin/check --changed          # only the suites your diff touches
bin/check                    # every suite but the slow tests and the smokes
bin/smokes-for -v            # which smokes your diff touches, and why
```

Use the test database and port your brief gives you (`docs/testing.md`,
"Ports and databases"). A pure module's tests need no database at all,
which is one more reason to keep the rule there.

## 7. When you change or delete a test

- A test that fails after your change is telling you the product's
  behaviour changed. Decide which is right from the rule (the doc, the
  owner's words), not from which is easier to edit.
- Never delete or skip a test to get green, and never loosen an
  assertion to "contains" where it pinned exact bytes. If the rule
  changed, change the table and say so in the pull request.
- A bug fix comes with the row that would have caught it, at the
  cheapest level that can (the `diagnosing-bugs` skill, section 4).

## What this is not

Not the list of suites or the rules for ports, databases and lanes:
`docs/testing.md`. Not a coverage target: the aim is every state of
every rule, which a table gives and a percentage does not.
