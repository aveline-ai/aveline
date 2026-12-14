# Vendor notes: postgres-migrations

Ported 2026-12-14 from the Workshop's skills library: amilner42/workshop
0.15.0 (commit 3b54a189..., 2026-12-11), `skills/postgres-migrations/`,
MIT, Copyright (c) 2026 Arie Milner (`LICENSE-workshop.txt` in the
folder above). Kept, edited for this repository; the migration parts of
the Workshop's `production-data` skill were merged into section 8.

## Through the Workshop: third-party sources

Short code passages come from an MIT guide, so its notice travels in
`LICENSE-upstream.txt` (the Workshop's file, byte for byte):

> Portions of this skill are derived from fly-apps/safe-ecto-migrations
> (commit 9a3646f41b356d736581a9b6b4cbc71be827e1f4), MIT License,
> Copyright (c) 2021 David Bernheisel; Copyright (c) 2013 Bob Remeika
> and David Waller, 2015-2021 Andrew Kane.

Still present here, near-verbatim from that guide: the `create
constraint(..., check: ..., validate: false)` / `VALIDATE CONSTRAINT` /
`SET NOT NULL` strings, the `@disable_ddl_transaction` +
`@disable_migration_lock` + `concurrently: true` index shape, and the
`after_begin` pattern (as `SET LOCAL` with `repo().query!`). Dropped in
this port: the rename-in-Ecto `field ..., source:` example.

Ideas only, restated by the Workshop (no licence text required; credited
as a courtesy): timescale/pg-aiguide (Apache-2.0, Copyright 2025
Timescale, Inc., d/b/a Tiger Data) and supabase/agent-skills (MIT,
Copyright (c) 2026 Supabase).

The Workshop re-derived the lock table and every recipe from the
PostgreSQL 16 and ecto_sql docs and ran them on a scratch database
(PostgreSQL 18.6, ecto_sql 3.13.5) in its specialist pass of
2026-12-02; its `VENDOR.md` lists the corrections it made to the
upstream sources.

## What changed in this port

- The repository's rules open the skill and are pointed to, not
  restated as the skill's own: the frozen first migration, expand-only,
  `workspace_id` and composite keys, never rolled back on production.
- The shared `MyApp.Migration` macro module was replaced by writing
  `after_begin` in each migration, which is what the existing
  migrations do (and `AGENTS.md` allows no metaprogramming beyond
  Phoenix's and Ecto's).
- Added: a recipe for a new workspace table; the lock-order practice of
  the existing migrations and the test that reads a migration's source;
  the repository's own NOT VALID then VALIDATE pair as the example.
- "Migrate on boot" became the release command; "operator task" names
  `lib/aveline/release.ex` and the card a production write needs.
- Section 8 took from `production-data`: list every statement and what
  it touches outside the feature's tables; the `down` is a hazard, the
  rollback is the previous release on the new schema.
- Dropped: `timestamp` to `timestamptz` (not used here), the unique
  constraint naming note, "up, down, up on realistic row counts" (the
  repository's migrations are expand-only and fixed forward).

## Checked against this repository (v2 at a20d4a3)

- `AGENTS.md`, "The first migration is frozen"; `docs/deploy.md`,
  "Upgrades" and "Rollback"; `priv/repo/FROZEN`;
  `test/aveline/frozen_migration_test.exs`.
- `fly.toml.example` sets `release_command = '/app/bin/migrate'`, which
  runs `Aveline.Release.migrate` (`rel/overlays/bin/migrate`).
- Every migration after the first carries `SET LOCAL lock_timeout TO
  '5s'` in `after_begin` (four files).
- `20261216000000_files_in_a_bucket.exs` adds `files_store` NOT VALID
  and `20261216000001_validate_files_store.exs` validates it.
- `20261217000000_default_workspace.exs`'s moduledoc states its lock
  order; `test/aveline/skills_migration_test.exs` reads the skills'
  migration's source.
- No `migration_lock` setting in `config/`: Ecto's default applies.
- `Aveline.Release` tasks are dry runs unless `write: true`.

## Not verified

- The lock table and recipes were not rerun here. They were run by the
  Workshop on PostgreSQL 18.6 against the 16 manual; `docs/deploy.md`
  asks for 15 or newer and `compose.yaml` uses 17. Version-specific
  claims (metadata-only `ADD COLUMN ... DEFAULT` since 11; skip scans
  are 18) should be re-checked on the server in use.
- `@disable_migration_lock` with a release command on one machine: the
  Workshop's caveat about two booting nodes does not arise here
  (`--ha=false`), and the combination was not run in this repository
  (no migration here builds an index concurrently yet).
- Whether the production login carries a `statement_timeout` is the
  operator's setting; the skill says "where the database's login has
  one".
- "Say in the pull request that the change carries a migration, so the
  deploy card's body can name it" is practice from the Workshop; no doc
  here requires the card to name a migration.
