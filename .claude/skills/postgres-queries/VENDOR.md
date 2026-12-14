# Vendor notes: postgres-queries

First ported 2026-12-14 from the Workshop's skills library:
amilner42/workshop 0.15.0 (commit 3b54a189..., 2026-12-11),
`skills/postgres-queries/`, MIT, Copyright (c) 2026 Arie Milner
(`LICENSE-workshop.txt` in the folder above). Rewritten the same day
around this repository's own stores, indexes and plans: little of the
Workshop's text is left.

## Through the Workshop: third-party sources

Ideas only, restated; the Workshop says no sentence or code block was
copied and carries the notice as a courtesy. It travels here too, in
`LICENSE-upstream.txt` (the Workshop's file, byte for byte):

> Portions of this skill are adapted from supabase/agent-skills
> (skills/supabase-postgres-best-practices, commit c9be0e9),
> Copyright (c) 2026 Supabase, licensed under the MIT License.

What still descends from those ideas: equality columns before the range
column in an index, a partial index needing its predicate as a literal,
paging by key, one statement instead of a loop.

## What changed

- Every SQL statement in the skill is now either a statement of this
  repository, cited by file and function, or one run for this port with
  its plan shown.
- Removed because they stayed generic (nothing in this repository to
  anchor them): expression and covering indexes, the foreign-key index
  note, counting, the general notes on reading a plan, the pool's queue
  settings, idle transactions, and the section on a saved query's SQL
  (`docs/queries.md` is the place; the description now says so).
- Added from the repository: the shape of its indexes, the partial
  index for pending cards and the generic-plan trap, the three keyset
  lists and the two that use OFFSET, the docs' search as the pattern
  for bounding a statement, and how to fill a database of your own
  inside a transaction that is rolled back.

## Run for this port

On PostgreSQL 18.6 (Homebrew), in a dev database built by `mix
ecto.setup` from v2 at 06bc3e7, filled inside one transaction and
rolled back (20 workspaces, 1,000 threads, 295,056 messages, 200,040 of
them in one workspace, 40 cards of which 2 pending), after `ANALYZE`:

- The fill-and-explain script of section 1 was run as printed; its plan
  is the first plan of section 2 (with `id < 1000000000` it read 45
  buffers; the plan shown, with a cursor mid-thread, read 42).
- Plans 1 to 5 of the skill are the output of `EXPLAIN (ANALYZE,
  BUFFERS, COSTS OFF, TIMING OFF, SUMMARY OFF)`, with the planning
  lines, `Index Searches: 1` and the inner node's repeated `Buffers`
  line cut and the workspace's uuid shortened. Statements were run with
  two columns (`m.id, m.body`) in place of the store's column list, and
  the thread list cut to the `threads` table; the skill says so where
  it matters.
- The generic plan of section 3 was forced with `SET LOCAL
  plan_cache_mode = force_generic_plan` on a prepared statement; it
  chose `messages_one_card_a_ref` for a bitmap scan and removed 200,038
  rows by filter.
- `SET LOCAL statement_timeout` outside a transaction: "WARNING: SET
  LOCAL can only be used in transaction blocks", and the setting stays
  0.

## Checked against this repository (v2 at 06bc3e7)

- `messages/5` and `inbox/4`: `lib/aveline/chat/store/messages.ex`;
  `listed` and `pending_threads/2`: `lib/aveline/chat/store/threads.ex`;
  `list/4`, `history/4` and `view_list/2`: `lib/aveline/docs/store.ex`;
  `question_list/2` and `bounded/1`: `lib/aveline/docs/search.ex`.
- The indexes named are in
  `priv/repo/migrations/20261215000000_create_aveline.exs`.
- `SET LOCAL statement_timeout` appears only in
  `lib/aveline/docs/search.ex` and `lib/aveline/queries/runner.ex`.
- `POOL_SIZE`, default 10: `lib/aveline/boot_config.ex`,
  `docs/deploy.md`.

## Not verified

- One fill, one machine, one Postgres version. On 18 a query that skips
  an index's leading column may skip-scan; `docs/deploy.md` asks for 15
  or newer, where it cannot. The plans' numbers are an illustration of
  shape, not a benchmark.
- The deployer's inbox statement was run with its heard-by subquery
  left out; with a cursor near the top the planner walked the primary
  key and filtered 233 rows. It is not shown in the skill, since the
  cut statement is not the store's.
- The docs' search itself (its GIN indexes, its ranking) was read, not
  planned.
