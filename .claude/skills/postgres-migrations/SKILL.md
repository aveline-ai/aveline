---
name: postgres-migrations
description: Use when writing or reviewing an Ecto migration for this repo, which migrates production while the previous release is still serving. Covers the old-code-on-new-schema test, locks, lock_timeout, concurrent indexes, constraint and NOT NULL recipes, backfills, and what to list before it ships. Not for query tuning (use postgres-queries) or for the frozen first migration, which is never edited.
---

# Safe migrations on PostgreSQL (the old release keeps serving)

The repo's rules come first and win: `AGENTS.md`, "The first migration
is frozen" and "Tenancy"; `docs/deploy.md`, "Upgrades" and "Rollback";
`docs/testing.md`, "The one migration". In short: never edit the first
migration (`priv/repo/FROZEN`; `test/aveline/frozen_migration_test.exs`
fails on any edit); every schema change is a new, **expand-only**
migration; every workspace table has `workspace_id NOT NULL`, a unique
key that holds it, and composite foreign keys to other workspace tables
(`test/aveline/schema_test.exs`); a migration is never rolled back on
production. This skill is how to write one that keeps those promises.

## 1. Apply the test first: old code on the new schema

A deploy runs the new migration (the `release_command` of
`fly.toml.example`, which calls `Aveline.Release.migrate/0`) before the
new code starts, so the previous release serves on the
migrated schema, and after an emergency rollback it serves there for
good. A migration is acceptable only if **the previous release works
unchanged on the migrated schema**:

- Old code that names a column breaks when it is dropped or renamed.
- Old code inserts without the new column: a new `NOT NULL` column
  needs a default.
- A new constraint, unique index or column type also applies to old
  code's writes.

So: tables, nullable or constant-default columns, indexes, constraints
old code satisfies. Removing or renaming is a later release, once no
running code uses the old shape.

## 2. Know the lock each statement takes

Every lock is held until its transaction ends. Conflicting requests
queue: an ACCESS EXCLUSIVE request waiting behind one long query also
holds up every later query on the table, reads included.

| Statement | Lock | Blocks |
|---|---|---|
| `SELECT` | ACCESS SHARE | only ACCESS EXCLUSIVE |
| `INSERT` / `UPDATE` / `DELETE` | ROW EXCLUSIVE | SHARE and stronger |
| `CREATE INDEX` | SHARE | all writes, for the whole build |
| `CREATE INDEX CONCURRENTLY` | SHARE UPDATE EXCLUSIVE | other DDL, VACUUM, another concurrent build; not reads or writes |
| `VALIDATE CONSTRAINT` | SHARE UPDATE EXCLUSIVE (plus ROW SHARE on the referenced table for a foreign key) | other DDL; not reads or writes |
| `ADD FOREIGN KEY` (validated or `NOT VALID`) | SHARE ROW EXCLUSIVE on **both** tables | writes on both tables |
| `CREATE TABLE ... REFERENCES parent` | SHARE ROW EXCLUSIVE on the parent | writes to the parent, until commit |
| Other `ALTER TABLE` forms (`ADD/DROP COLUMN`, `SET/DROP DEFAULT`, `SET/DROP NOT NULL`, `ADD CHECK`, `USING INDEX`, `RENAME`, `TYPE`); `DROP TABLE`, `TRUNCATE`, `REINDEX`, `VACUUM FULL`, plain `DROP INDEX` | ACCESS EXCLUSIVE | everything, reads included |

ACCESS EXCLUSIVE is fine when brief and metadata-only, an outage when
it scans or rewrites; the recipes keep it metadata-only. To check a
statement, run it on a scratch database inside `BEGIN; ... ROLLBACK;`
and before the rollback read `SELECT relation::regclass, mode FROM
pg_locks WHERE pid = pg_backend_pid();`. With `SET client_min_messages
= debug1` a rewrite logs `rewriting table` and a full scan `verifying
table`.

## 3. Never a weaker lock on a table, then a stronger one, in one transaction

A migration that creates `child` with `REFERENCES parent` holds SHARE
ROW EXCLUSIVE on `parent` to commit. If it later runs DDL on `parent`
(an ACCESS EXCLUSIVE step), it is upgrading its lock. A request that
has read `parent` and then writes it now waits for the migration while
the migration waits for it: a deadlock, and Postgres aborts whichever
asked second. Fix: inside one transaction take the strongest lock on
each table first, take tables in one fixed order, or split into two
migrations. The existing migrations say in their moduledoc which
tables they lock and in what order
(`priv/repo/migrations/20261217000000_default_workspace.exs`), and
`test/aveline/skills_migration_test.exs` reads the skills' migration's
source to hold its order. Do the same for a migration that touches a
table requests write.

## 4. What Ecto wraps around a migration

- Each migration is one transaction unless `@disable_ddl_transaction`:
  every lock is held to its end. One risky operation per migration.
- The migration lock keeps two runners apart. The default
  (`:table_lock`) wraps the run in a transaction; `:pg_advisory_lock`
  does not and allows concurrent index builds.
- `after_begin/0` runs only inside a transaction. `modify/3` always
  emits `ALTER COLUMN ... TYPE`: to change a default or nullability use
  `execute/2`.

## 5. A lock_timeout on every transactional migration

Ecto has no option for it. Write the callback in the migration, as the
existing ones do (no shared macro module: `AGENTS.md` allows no
metaprogramming beyond Phoenix's and Ecto's):

```elixir
def after_begin do
  repo().query!("SET LOCAL lock_timeout TO '5s'")
end
```

`SET LOCAL`: a plain `SET` stays on the pooled connection. On timeout
the migration rolls back and the deploy fails instead of queueing every
request behind it; find the blocker in `pg_stat_activity` and deploy
again.

A role's `statement_timeout` applies to migrations too and would cancel
a long VALIDATE: where the database's login has one, also `SET LOCAL
statement_timeout TO 0` (or a generous limit) in `after_begin`. With no
transaction `SET LOCAL` only warns: run a concurrent build with
`repo().query!` inside `repo().checkout(fn -> ... end)`, in `up/0` and
`down/0`, never `change/0`.

## 6. Recipes

**A new workspace table.** `workspace_id` NOT NULL, a unique key
`(workspace_id, id)`, and every reference to another workspace table
composite, so a statement that forgot its scope still cannot join
across workspaces; `test/aveline/schema_test.exs` fails otherwise. The
store functions then take the workspace first and every statement says
`workspace_id` (`test/aveline/sql_lint_test.exs`), and each new door
gets its row in the door matrix.

**Add a column.** Nullable, or with a non-volatile default, is
metadata-only (no rewrite since PG 11): `add :approved, :boolean,
default: false, null: false`. `now()` is STABLE, so `default:
fragment("now()")` is also metadata-only. A VOLATILE default
(`clock_timestamp()`, `gen_random_uuid()`) rewrites the table under
ACCESS EXCLUSIVE: add the column nullable, backfill (section 7), then
set the default with `execute/2`.

**Index** on a table that already holds rows. One index per migration,
nothing else in it:

```elixir
@disable_ddl_transaction true
@disable_migration_lock true   # only when the migration lock is :table_lock

def change do
  create_if_not_exists index(:posts, [:workspace_id, :slug], concurrently: true)
end
```

A failed concurrent build (a duplicate in a unique build, a cancel)
leaves an INVALID index that serves no reads, may still slow writes,
and that `IF NOT EXISTS` skips: find it (`SELECT indexrelid::regclass
FROM pg_index WHERE NOT indisvalid`), drop it concurrently, retry.

**Foreign key.** Migration A adds it unvalidated (no scan); migration B
validates it (scans, under SHARE UPDATE EXCLUSIVE). Ecto names it
`"#{table}_#{column}_fkey"`:

```elixir
# A
alter table(:posts), do: add(:group_id, references(:groups, validate: false))
# B
execute "ALTER TABLE posts VALIDATE CONSTRAINT posts_group_id_fkey", ""
```

Index the referencing column: Postgres does not, and deletes on the
parent scan the child without it.

**Check constraint.** Same two steps: `create constraint(:products,
:price_positive, check: "price > 0", validate: false)` (brief ACCESS
EXCLUSIVE; checks new writes only), then `VALIDATE CONSTRAINT` in the
next migration. The repo's pair is
`priv/repo/migrations/20261216000000_files_in_a_bucket.exs` and
`priv/repo/migrations/20261216000001_validate_files_store.exs`.

**NOT NULL on an existing column.** `SET NOT NULL` alone scans the
table under ACCESS EXCLUSIVE, and an unvalidated CHECK rejects NULL
writes at once, the old release's included: first confirm no running
release writes NULL. Then: (1) add `CHECK (active IS NOT NULL)` with
`validate: false`; (2) backfill nulls; (3) validate it; (4) next
migration, `execute "ALTER TABLE products ALTER COLUMN active SET NOT
NULL", "ALTER TABLE products ALTER COLUMN active DROP NOT NULL"` (no
scan: the valid CHECK proves it), then drop the CHECK.

**Unique.** A concurrent unique index already enforces it. To make it
a constraint: `ADD CONSTRAINT posts_slug_index UNIQUE USING INDEX
posts_slug_index`.

**Rename or retype.** Not in place. Expand and contract: add, write
both, backfill, read the new, stop using the old, drop it in a later
release. No rewrite (brief ACCESS EXCLUSIVE): `varchar(n)` to `text`.
`int` to `bigint` rewrites.

**Drop.** Release 1 removes every use of the column from the code;
release 2, once the old release no longer runs, drops it. A migration
that drops or rewrites is on the list of changes not built for a member
without an owner's word (`docs/agents.md`).

## 7. Backfill outside the schema migration

Not in the deploy's migration (one transaction holding row locks; a
slow migration holds up the deploy). Keyset batches on the primary key,
each its own short transaction, in raw SQL:

```sql
WITH batch AS (
  UPDATE posts SET approved = false
  WHERE id IN (SELECT id FROM posts WHERE approved IS NULL AND id > $1
               ORDER BY id LIMIT 1000)
  RETURNING id)
SELECT max(id) FROM batch;   -- the next $1; stop when it is NULL
```

Here that is an operator task (`lib/aveline/release.ex`: a dry run
unless `write: true`), and running one that writes on production is a
production write with its own card (`docs/agents.md`).

## 8. Before you hand it over

- **List every statement** it runs, in order, the lock each takes, and
  what each touches that is not this feature's own tables (a foreign
  key into `workspaces` or `users`, an index on a busy table). Put the
  list in the moduledoc and the pull request; pick the shape with the
  least contact.
- The previous release works on the migrated schema (section 1), and
  you can say why for each statement.
- It applies from empty and on top of the previous migrations:
  `bin/check` rebuilds the test database when the migrations change
  (`bin/fresh-test-db`), and the smokes migrate from empty every run.
- No migration that has run anywhere was edited or deleted; no data
  change shares a transactional migration with DDL.
- The `down` is for a local database only. On production the rollback
  is the previous release on the new schema (`docs/deploy.md`,
  "Rollback"); read any `down` that drops as a hazard, not a plan.
- Say in the pull request that the change carries a migration, so the
  deploy card's body can name it.

## What this is not

Not the rules: `AGENTS.md`, `docs/deploy.md` and `docs/testing.md` are,
and they win. The lock levels and recipes were checked against
PostgreSQL 16's manual and run on 18; `docs/deploy.md` asks for 15 or
newer, so re-check anything version-specific on the server in use
(`VENDOR.md`).
