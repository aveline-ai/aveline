---
name: postgres-queries
description: Use when a store's SQL is slow, or you are adding a statement or an index on a table that grows with use (messages, threads, docs, files). Shows how this repo's stores are indexed and paged, with real plans, how to read a plan on your own database, and what bounds a statement. Not for migrations or locks (use postgres-migrations) or for the SQL of a saved query (docs/queries.md).
---

# Postgres queries

The stores write SQL by hand, and every statement on a workspace's
table names the workspace (`AGENTS.md`, "Tenancy"; the chat's stores
write `$W`, which `Aveline.Chat.Store.query!/3` binds;
`test/aveline/sql_lint_test.exs` fails a statement that does not). So
the indexes are shaped the same way: **the workspace first**. Before
you add a statement or an index, find the one already here that looks
like it, and read its plan.

Every plan below was run for this skill on PostgreSQL 18.6, on the
schema the migrations build, filled with 295,056 messages in 20
workspaces (one of them holding 200,040) and analysed. The planning
lines, `Index Searches` and a node's repeated `Buffers` are cut, and
the workspace's id is shortened to `...`; nothing else is changed.

## 1. Read a plan on a database of your own

Never on production, and never on a database that is not yours
(`docs/testing.md`, "Ports and databases"). Build one, then fill it
inside a transaction you roll back, so the database stays as it was:

```bash
AVELINE_DEV_DATABASE=aveline_<you> mix ecto.setup
psql -h localhost -U postgres aveline_<you>     # the login config/dev.exs names
```

```sql
BEGIN;
INSERT INTO workspaces (id, slug, name, inserted_at, updated_at)
SELECT ('00000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, 'fill-' || g, 'Fill ' || g, now(), now()
FROM generate_series(1, 20) g;
INSERT INTO threads (id, workspace_id, title, last_message_at, inserted_at)
SELECT 100000 + (g - 1) * 50 + t, ('00000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, 'thread ' || t, now(), now()
FROM generate_series(1, 20) g, generate_series(1, 50) t;
INSERT INTO messages (workspace_id, thread_id, author_kind, kind, body, inserted_at)
SELECT ('00000000-0000-4000-8000-' || lpad(g::text, 12, '0'))::uuid, 100000 + (g - 1) * 50 + 1 + (n % 50), 'user', 'text', 'message ' || n, now()
FROM generate_series(1, 20) g, generate_series(1, 200000) n
WHERE g = 1 OR n <= 5000;          -- workspace 1 is large, the other 19 small
ANALYZE threads;
ANALYZE messages;
EXPLAIN (ANALYZE, BUFFERS, COSTS OFF, TIMING OFF)
SELECT m.id, m.body FROM messages m
WHERE m.workspace_id = '00000000-0000-4000-8000-000000000001' AND m.thread_id = 100007 AND m.id < 1000000000
ORDER BY m.id DESC LIMIT 50;
ROLLBACK;
```

Write the statement as the store does, with the workspace's id where
it says `$W`. `ANALYZE` first: a plan from stale statistics, or from a
near-empty table, says nothing about a real one. Fill many workspaces
and make one large, because a plan that is fine for one workspace alone
can read every other workspace's rows.

## 2. The workspace first, and why

A thread's page, `messages/5` in `lib/aveline/chat/store/messages.ex`:

```sql
SELECT ... FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1
AND m.id < $2 ORDER BY m.id DESC LIMIT $3
```

is served whole by `index(:messages, [:workspace_id, :thread_id, :id])`
of the first migration: the two equalities, the cursor and the order
are all in the index, so it reads 50 rows and stops.

```
Limit (actual rows=50.00 loops=1)
  Buffers: shared hit=42
  ->  Index Scan Backward using messages_workspace_id_thread_id_id_index on messages m (actual rows=50.00 loops=1)
        Index Cond: ((workspace_id = '...'::uuid) AND (thread_id = 100007) AND (id < 589024))
```

The same page with the workspace left out (what the lint refuses)
cannot use it. It walks the primary key and throws rows away:

```
Limit (actual rows=50.00 loops=1)
  Buffers: shared hit=1753
  ->  Index Scan Backward using messages_pkey on messages m (actual rows=50.00 loops=1)
        Index Cond: (id < 589024)
        Filter: (thread_id = 100007)
        Rows Removed by Filter: 96451
```

What to look for in any plan here: the workspace in the `Index Cond`,
not in a `Filter`, and a small `Rows Removed by Filter`.

The shape to copy, as the migrations use it:

- every workspace table has `unique_index(:t, [:workspace_id, :id])`:
  it serves a lookup by id and is the key a child row points at
  (`docs/testing.md`, "Tenancy"). Do not add a second index for that;
- a list's index is the workspace, then what the list is of, then what
  it is ordered by: `[:workspace_id, :thread_id, :id]` (messages),
  `[:workspace_id, :last_message_at]` (threads),
  `[:workspace_id, :doc_slug, :inserted_at]` (a doc's mentions).

A new index on a table that already holds rows is built concurrently:
the `postgres-migrations` skill has the recipe.

## 3. A partial index needs its condition written as a literal

The first migration keeps the cards waiting for an owner in a small
index: `index(:messages, [:workspace_id, :thread_id], where:
"approval_state = 'pending'")`. `pending_threads/2` in
`lib/aveline/chat/store/threads.ex` asks for them with the state
written into the SQL:

```sql
SELECT p.thread_id FROM messages p WHERE p.workspace_id = $W AND p.approval_state = 'pending'
```

```
Index Only Scan using messages_pending_cards on messages p (actual rows=2.00 loops=1)
  Index Cond: (workspace_id = '...'::uuid)
  Heap Fetches: 2
  Buffers: shared hit=2
```

Pass the state as a parameter instead (`p.approval_state = $2`) and a
prepared statement's generic plan cannot prove the index applies. Run
that way (`plan_cache_mode = force_generic_plan`), the same two rows
cost a read of the whole workspace:

```
Bitmap Heap Scan on messages p (actual rows=2.00 loops=1)
  Recheck Cond: (workspace_id = $1)
  Filter: (approval_state = $2)
  Rows Removed by Filter: 200038
  Buffers: shared hit=4149 read=2329 written=2121
```

So a statement that relies on a partial index (`NOT superseded` on
`docs` and `queries` are the others) writes that condition as the
index does, in the SQL, never as a parameter.

## 4. Page by a cursor

The lists here page by key, not by `OFFSET`: the cursor is the last
row's key, and the statement asks for what is below it.

- One unique column: `m.id < $2 ORDER BY m.id DESC` (a thread's
  messages, above); `d.version < $2 ORDER BY d.version DESC` (a doc's
  history, `lib/aveline/docs/store.ex`).
- A sort column that is not unique takes the id as a tie-breaker, in
  the order and in the cursor, compared as a row. The docs' list
  (`list/4`, the same file): `(<inserted_at in ms>, d.id) < ($2, $3)
  ORDER BY d.inserted_at DESC, d.id DESC`. The thread list (`listed`,
  `lib/aveline/chat/store/threads.ex`): `(<activity>, t.id) < (...)
  ORDER BY <activity> DESC, t.id DESC`.

Both sort columns go the same way, and neither is null. The thread
list, cut to the `threads` table, on `[:workspace_id,
:last_message_at]`:

```
Limit (actual rows=20.00 loops=1)
  ->  Incremental Sort (actual rows=20.00 loops=1)
        Sort Key: last_message_at DESC, id DESC
        Presorted Key: last_message_at
        ->  Index Scan Backward using threads_workspace_id_last_message_at_index on threads t (actual rows=21.00 loops=1)
              Index Cond: ((workspace_id = '...'::uuid) AND (last_message_at <= (now() - '00:10:00'::interval)))
              Filter: (ROW(last_message_at, id) < ROW((now() - '00:10:00'::interval), 0))
              Rows Removed by Filter: 1
```

The index does not hold the id, so the tie-breaker is a filter and a
small sort on top of an index scan that still stops after a page. That
is fine. A `Sort` over the whole workspace would not be.

Two lists do use `OFFSET`: a saved view's docs (`view_list/2`,
`lib/aveline/docs/store.ex`) and the questions by doc
(`question_list/2`, `lib/aveline/docs/search.ex`). Copy the keyset
ones for a list that grows with use.

## 5. One statement, not one per item

A page of messages loads its grids and its forms in one statement
each, the ids as one array parameter, still scoped
(`lib/aveline/chat/grids/store.ex`):

```sql
SELECT message_id, variants, pages, cells FROM grids WHERE workspace_id = $W AND message_id = ANY($1)
```

A read inside `Enum.map` is a query per row. Load the set, then group
it in Elixir.

## 6. What bounds a statement

- **The pool** is `POOL_SIZE` connections, 10 by default
  (`docs/deploy.md`, "Settings"; `lib/aveline/boot_config.ex`). A
  connection is held for the whole of a transaction, so slow work (an
  outbound call, a file's bytes) happens outside one. The tests' pool
  and the machine's shared limit: `docs/testing.md`, "Ports and
  databases".
- **A statement whose cost depends on what a person typed** is bounded
  where it runs, and a trip is a refusal as data, never a 500. The
  docs' search (`bounded/1`, `lib/aveline/docs/search.ex`) takes a
  slot, opens a transaction, runs `SET LOCAL statement_timeout` (2
  seconds, `timeout_ms/0` there) and turns a cancelled statement
  into `{:error, :slow}`, a full house into `{:error, :busy}`. A new
  search or filter copies that.
- **`SET LOCAL` works only inside a transaction**; outside one it
  warns and does nothing.
- The app sets no `statement_timeout` of its own for ordinary
  statements. A saved query's run sets three limits on a connection of
  its own (`lib/aveline/queries/runner.ex`; `docs/queries.md`).

## What this is not

Not the tenancy rules (`AGENTS.md`; `docs/testing.md`, "Tenancy"): they
win. Not for a saved query's SQL, which runs on a database the
workspace's owners connected, where you can add no index:
`docs/queries.md`, and `docs/agents.md`, "Queries and charts". For the
lock an index build takes, the `postgres-migrations` skill.
