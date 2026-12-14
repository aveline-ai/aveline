---
name: pure-core
description: Use when adding or changing a door, a rule, a refusal or an Elm update in this repo, or when a function you are writing wants the database, the clock or a config value in the middle of a decision. Shows how to keep the decision pure and push effects to the edge so it can be unit-tested. Not for choosing which test to write (use unit-tests-first) or for store SQL.
---

# A pure core, effects at the edge

The rule is `AGENTS.md`, "Architecture" and "Functional Elixir" (the
owner's decision 13 in `docs/decisions.md`). This skill is how to do it
when the code in front of you resists. The pay-off is the reason: a
decision that takes data and returns data is tested as a table, in
microseconds, with no database, and a reader can see every case.

## 1. The shape of a door

`parse -> load -> decide -> write -> render`. Only load and write touch
the world. The worked example is `POST queries`,
`Aveline.Queries.create_json/3` in `lib/aveline/queries.ex`:

```elixir
with %{} <- body || {:error, :not_a_request},
     :ok <- may_write(who),                                   # IO: the account's minute
     {:ok, command} <- Commands.parse_create(body),           # pure: %CreateQuery{} or a reason
     connection_id = load_connection_id(scope, command.connection),  # IO, scoped
     {:ok, new} <- Commands.decide_create(command, connection_id) do # pure: %NewQuery{} or a reason
  scope |> Store.create(Map.from_struct(new), actor(who), cap(who)) |> written(who)
end
```

The pure steps live in `lib/aveline/queries/commands.ex` and are tested
with no database in `test/aveline/queries_commands_test.exs`.

When you add a door, write it in this order:

1. **The typed command.** A struct with `@enforce_keys` for what the
   request asks (`%CreateQuery{}`). Parse the raw map into it once, at
   the edge; inside, trust it and never re-check a field.
2. **The facts the decision needs**, as plain values or small structs
   (the connection's id or `nil`; `Aveline.Chat.Facts` for the chat).
   The door loads them through a store; the decision never loads.
3. **The decision.** A function from command and facts to `{:ok, what
   should happen}` or `{:error, reason}`. It returns a description of
   the write (`%NewQuery{}`, `{:answer, :approved, :owner}`), it never
   performs it.
4. **The write**, in a store, guarded in its own statement where two
   requests can race (`WHERE spent_at IS NULL`), because the decision
   was made on facts that may be stale by the time the write runs.
5. **The render.** The controller turns the value into the envelope.

## 2. Getting an effect out of the middle

A decision that seems to need IO halfway is two decisions with a load
between them, or one decision given more facts.

| The code wants | Do instead |
|---|---|
| `Repo` inside a rule ("is the name taken?") | Load the fact first and pass it in (`decide_create(command, connection_id)`), or let the store's unique index answer and return `{:conflict, ...}` |
| The time (`DateTime.utc_now/0`) | Take `now` as an argument; the door reads the clock once (`lib/aveline/sign_in/context.ex` carries it with every other hidden input) |
| Randomness (a token, a code) | The door makes it and passes it in; the rule decides what to do with it |
| `Application.get_env/2`, `System.get_env/1` | Read at the edge (`lib/aveline/settings.ex`) and pass the value |
| To write, then decide more | Return the first effect as data; the door writes, loads what changed, and calls the next decision |
| A process (the limiter) | The process holds runtime state only; what it should answer is a pure function (`lib/aveline/limiter/rules.ex`) it calls |

If a rule needs five loads to decide, load them all up front into one
facts struct. A wasted read on a refusal is cheaper than a decision
nobody can test.

## 3. States and reasons are closed sets

- A state is an atom in a list the module exposes
  (`Aveline.Cards.Rules.states/0`, `callers/0`, `actions/0` in
  `lib/aveline/cards/rules.ex`). Exposing the lists is what lets the
  test enumerate every combination instead of the ones someone thought
  of.
- Write a clause per case. No catch-all in a decision module: a state
  added later should crash in the table test, not fall into a default.
- A refusal is a reason, an atom or a tagged tuple (`:not_found`,
  `{:invalid, :sql, :not_a_query}`, `{:conflict, {:changed, base,
  current}}`), declared in the area's `@type`. It carries what the
  renderer needs (the cap, the version) and never a sentence.
- One pure renderer per area turns a reason into status, code and the
  person's sentence (`lib/aveline/queries/refusal.ex`), and
  `test/aveline/queries_refusal_test.exs` pins every reason's bytes.
  A new refusal is a new reason in the type, a new `render/1` clause
  and a new row in that test. Nothing else in the area holds a
  sentence (`test/aveline/refusal_tuples_test.exs` fails if a module
  does).
- No exception for product behaviour. "The name is taken" is a value;
  a broken invariant raises and is a 500.

## 4. Marking it, and what checks it

A pure module opens its moduledoc with "Pure: data in, data out.".
`test/aveline/guards_test.exs` walks every module so marked and fails if
it reaches for `Repo`, `Req`, `Ecto.Query`, `System`, `Application`, the
clock, randomness, process state or a store; it also requires the mark
on every rules module, a `@spec` on every public function and
`@enforce_keys` on every struct. If the guard objects, move the effect
out; do not unmark the module.

## 5. The Elm side

Elm is pure by construction, so the discipline is about where logic
sits, not whether it is pure.

- **Decide in plain functions over plain data**, called from `update`
  and from `view`. A function that takes the model and a message and
  returns the next model is testable without rendering anything.
- **Describe an effect as data when the caller should run it.**
  `assets/src/Ui/Chrome.elm` is the small example: `update : Msg ->
  Chrome -> ( Chrome, Effect )`, where `Effect` is `NoEffect | FocusOn
  String`, and `Main` runs the focus. `assets/tests/ShellTest.elm`
  asserts the pair directly:

```elm
Chrome.update Chrome.OpenDrawer Chrome.init
    |> Tuple.first
    |> Chrome.update Chrome.CloseDrawer
    |> Tuple.mapFirst .drawer
    |> Expect.equal ( False, Chrome.FocusOn "nav-open" )
```

  A page tells the shell what happened the same way: the `Out` type of
  `assets/src/Workspace/Page.elm` (`Go path`, `NotFound`, `Gone`, ...).
- **A view is a function of the model.** No decision in a view that the
  model could have made: compute it in `update` or a helper, store or
  derive it, and let the view draw it.
- **Decoders are the parse step.** They turn the wire into typed values
  once; a test decodes a fixture in the server's shape
  (`assets/tests/SkillsTest.elm`). The `elm-client` skill has the
  decoder rules.
- **JavaScript is the edge.** Ports carry values; the logic stays in
  Elm where it is typed and tested (`docs/client.md`, "Ports").

## 6. Signs you have left the path

- A rules function that takes a `conn`, a `Repo` result struct with
  preloads, or a `Scope` it then queries with.
- A test of a rule that needs `DataCase` or a fixture row.
- A `cond` on strings where a struct or a tagged tuple would make the
  wrong state unrepresentable.
- The same sentence for a person in two modules.
- A boolean argument that changes what a function decides: that is two
  cases of a sum type.
- An Elm `update` branch longer than a screen, or a view that pattern
  matches on raw server strings.

## What this is not

Not a rule book. `AGENTS.md` ("Architecture", "Rules that bite") and
`docs/decisions.md` (decisions 7 and 13) are the rules and win over
anything here; `docs/testing.md` says which suites hold them. For which
test to write once the core is pure, see the `unit-tests-first` skill.
