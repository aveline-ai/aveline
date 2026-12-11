# Testing

## The suites

`bin/check` runs them in order and stops at the first failure:

1. `mix compile --warnings-as-errors` (test env), `mix format
   --check-formatted`, `bin/test-lint`;
2. Elm: `elm-format --validate`, `elm make`, `elm-test` (`assets/tests`);
3. the asset build (`mix assets.build`: Tailwind, esbuild with Elm);
4. `mix test` (without `@tag :slow`).

`bin/check --changed` runs only the parts your diff touches (against
`origin/v2` and the working tree). `bin/check --all` adds the slow tests,
`bin/check-prod-release` (builds the release; no test support, no LiveView,
no dev routes; runs its own code) and the advisory audits (`mix hex.audit`,
with each ignored advisory's reason in mix.exs; `npm audit` of what ships).

## What the Elixir tests hold

- `test/aveline/*_rules_test.exs`, `signup_mode_test.exs`: the pure
  modules, table-driven over their state spaces (every allowance x
  account x mode for a start, every account x mode x create for a redeem,
  every code verdict).
- `test/aveline/guards_test.exs`: no LiveView, no Gleam; every module
  marked pure reaches for no IO or hidden input (an AST walk, itself
  tested); every rules module is marked; every public function has a
  `@spec`; every struct has `@enforce_keys`.
- `test/aveline_web/auth_api_test.exs`, `sessions_test.exs`,
  `signup_mode_api_test.exs`, `operator_link_test.exs`: every rule of
  docs/identity.md through the routes (ermwut's auth tests, translated).
- `test/aveline_web/workspaces_api_test.exs`: creation and roles, and the
  unknown answer's byte-equality for pages and JSON.
- `test/aveline_web/dev_routes_test.exs`: the dev routes are compiled out.
- `test/aveline_web/design_tokens_test.exs`, `envelope_test.exs`.

A rule comes from what the product should do, not from the code.

## Test rules

- **No fixed sleep before an assertion** (`bin/test-lint`): poll the
  condition, bounded. Waiting to see that something has NOT happened says
  so with `lint-ok: <why>` on the line above.
- A test that waits real seconds on purpose is `@tag :slow`.
- Test helpers live in `test_support/` (`AvelineWeb.ConnCase`:
  `with_csrf/1`, `carry_on/1`, `start_sign_in/3`, `signed_in/2`,
  `with_signup/1`).

## Ports and databases

The machine is shared. Dev and test read their database from
`AVELINE_DEV_DATABASE` (default `aveline_v2_dev`) and
`AVELINE_TEST_DATABASE` (default `aveline_v2_test`, suffixed by
`MIX_TEST_PARTITION`); the dev server's port is `PORT` (default 4780).
Use the port and databases your brief gives you.

## The browser walk

`playwright/walk/test.js` walks PR 1 in Chromium against a dev server of
yours: sign in by code and by link through the dev mailbox, the username
at first sign-in, a workspace made, a reload, log out, the scheme flip, a
stranger at the workspace's address; at 390 and 1280 wide, light and
dark, with stills at 320 and 844x390. It checks that nothing moves when a
menu opens or a control changes and that no page scrolls sideways.

    PORT=4780 AVELINE_DEV_DATABASE=aveline_v2_dev mix phx.server   # in one shell
    PORT=4780 node playwright/walk/test.js                           # screenshots in /tmp/aveline-v2-pr1

PR 8 turns it into the smoke suite (`bin/check --browser`).
