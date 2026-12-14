# Vendor notes: postgres-queries

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/postgres-queries/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Rewritten for this repository's hand-written, scoped SQL.

## Through the Workshop: third-party sources

Ideas only, restated in new words with new examples; the Workshop says
no sentence or code block was copied, and carries the notice as a
courtesy. It travels here too, in `LICENSE-upstream.txt` (the
Workshop's file, byte for byte):

> Portions of this skill are adapted from supabase/agent-skills
> (skills/supabase-postgres-best-practices, commit c9be0e9),
> Copyright (c) 2026 Supabase, licensed under the MIT License.

The Workshop checked each claim against the PostgreSQL 16 manual and
the Ecto, Ecto SQL, DBConnection and Postgrex docs, and ran every SQL
example on a scratch database (PostgreSQL 18.6) on 2026-12-02.

## What changed in this port

- The workspace-first rule frames every index; the examples are this
  repository's tables and its two existing indexes on `messages`.
- The Ecto preload section (N+1 through associations) was replaced by
  "one statement, not one per item" with `= ANY($1)`: the stores here
  write SQL by hand and declare no associations.
- Keyset pagination is shown as the `?before=` cursor the lists use.
- Counting: `Repo.exists?` and the `reltuples` estimate were dropped
  (no whole-table count is a product need here).
- Timeouts: the two places that set `statement_timeout` are named;
  `ALTER ROLE` and the idle-session settings were dropped (the
  operator's, `docs/deploy.md`).
- Pool: `POOL_SIZE`, and the shared Postgres of the test machine.
- Added section 8: a saved query is a different case
  (`docs/queries.md`).
- Dropped: the covering-index example, the expression-index detail,
  `Ecto.Adapters.SQL.explain`, `Repo.transact/2`.

## Checked against this repository (v2 at a20d4a3)

- `Aveline.Chat.Store.query!/3` binds `$W`
  (`lib/aveline/chat/store.ex`); `test/aveline/sql_lint_test.exs`.
- The first migration creates `index(:messages, [:workspace_id,
  :thread_id, :id])` and the partial index `messages_pending_cards`
  (`where: "approval_state = 'pending'"`), and a unique `(workspace_id,
  id)` on `messages`.
- `lib/aveline/chat/grids/store.ex` and
  `lib/aveline/chat/forms/store.ex` load by `= ANY($1)`.
- `SET LOCAL statement_timeout` in `lib/aveline/docs/search.ex` and
  `lib/aveline/queries/runner.ex`.
- `POOL_SIZE` (default 10): `lib/aveline/boot_config.ex`,
  `docs/deploy.md`.

## Not verified

- No plan was read and no statement timed for this port: the planner
  facts are the Workshop's, from PostgreSQL 16's manual and runs on
  18.6.
- "A statement whose cost depends on what a person typed gets a limit
  and a refusal as data" describes the docs' search as read; it is
  advice for new code, not a rule a test holds.
- The DBConnection queue behaviour is described without its default
  numbers (the Workshop cited 50 ms and 2000 ms from db_connection
  2.10.2; `config/test.exs` overrides them for the tests).
- The SQL in sections 1 and 4 is illustrative: the column names exist,
  the statements are not copied from a store.
