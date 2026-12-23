# Deploying an instance

How the owner of an Aveline v2 instance stands it up on Fly, by hand, in
order. Nothing in the repo names anyone's instance: the app's name lives
in your untracked `fly.toml` and `.aveline-deploy`. Each step says what it
does and how to undo it. Read "Settings" and "Before going live" first.

## Settings

Read once at boot (config/runtime.exs) and checked together
(`Aveline.BootConfig`): a missing required setting or a malformed one
stops the boot with every problem named (never a value); a degraded mode
boots, and the boot logs one line for it (`config: ...`), as does
`Aveline.Release.doctor()`.

| setting | required | default | without it / notes |
|---|---|---|---|
| `DATABASE_URL` | **yes** | | the boot stops. `ecto://USER:PASS@HOST:PORT/DB` (or `postgres://`); connections use unnamed prepared statements, so a pooler in transaction mode is fine |
| `SECRET_KEY_BASE` | **yes** | | the boot stops. 64+ characters: `mix phx.gen.secret` (or `openssl rand -base64 64`) |
| `PHX_HOST` | **yes** | | the boot stops. The host name people use (`arie.aveline.ai`), no scheme |
| `PHX_SCHEME` | no | `https` | `https`: HTTPS forced with HSTS (the health check excepted). `http` only for compose on localhost |
| `PHX_URL_PORT` | no | 443 (80 for http) | the port in links the instance writes |
| `PORT` | no | 4000 | the port the release listens on (fly.toml.example: 8080) |
| `POOL_SIZE` | no | 10 | database connections, 1..200 |
| `ECTO_IPV6` | no | off | `true` on Fly (rel/env.sh sets it there) |
| `CHECK_ORIGIN` | no | `<scheme>://<host>` | allowed websocket origins, comma-separated |
| `CLOAK_KEY` | no | | **degraded**: connections and charts are unavailable (docs/queries.md, "The key"). 32 bytes, base64: `openssl rand -base64 32`. Losing it loses every saved connection password |
| `SIGNUP` | no | `closed` | `closed`, `invite` (only with an invite link) or `open` (logged as a warning) |
| `CLIENT_IP_HEADER` | no | none | **on Fly: `fly-client-ip`** (fly.toml.example sets it). Without it every request through the proxy shares one address for the sign-in and agent-door budgets (logged on Fly). Name a header only if your proxy always sets it and strips a visitor's copy |
| `POSTMARK_TOKEN` | no | none | **degraded**: no mail; people sign in by the operator's link (below; logged) |
| `MAIL_FROM` | no | `aveline@<host>` | the sender; a Postmark sender signature must exist for it |
| `POSTMARK_STREAM` | no | `outbound` | Postmark's message stream |
| `QUERY_CONNECTION_ALLOW` | no | none | hosts and CIDRs a connection may reach though not public (`10.0.0.0/8, db.internal`); malformed stops the boot (docs/queries.md) |
| `QUERY_READ_ALL_HOSTS` | no | none | hosts and CIDRs whose read-only logins may be members of `pg_read_all_data` (Fly Managed Postgres's `reader`); nothing else the guard refuses is accepted there; malformed stops the boot; logged, naming the hosts (docs/queries.md, "Managed Postgres whose read-only logins read everything") |
| `QUERY_OWN_SERVER` | no | `refuse` | `refuse`: the server Aveline's database is on is never dialled. `other_databases`: other databases on it may be connected (its address still allowed by `QUERY_CONNECTION_ALLOW`), Aveline's own database never; anything else stops the boot; logged (docs/queries.md) |
| `QUERY_CONNECTION_PORTS` | no | `5432,5433,6432` | ports a connection may use; malformed stops the boot |
| `FILE_STORE` | no | `database` | where file bytes (the chat's images, a workspace's logo) live: `database` (the row holds them; Postgres alone) or `s3` (a bucket: "File storage", below). Anything else stops the boot. The boot logs one line saying which (and the bucket's name and host) |
| `BUCKET_NAME` | with `s3` | | the bucket. `fly storage create` sets it. With `FILE_STORE=s3`, each of these four missing stops the boot, named |
| `AWS_ENDPOINT_URL_S3` | with `s3` | | the bucket's endpoint, `https://host` and no path (`fly storage create` sets `https://fly.storage.tigris.dev`) |
| `AWS_ACCESS_KEY_ID` | with `s3` | | the bucket's key pair (`fly storage create` sets both); never logged |
| `AWS_SECRET_ACCESS_KEY` | with `s3` | | |
| `AWS_REGION` | no | `auto` | the region requests are signed for (Tigris: `auto`) |
| `S3_ADDRESSING` | no | `virtual` | `virtual` (`<bucket>.<host>`: what Tigris requires of buckets made since February 2025) or `path` (`<host>/<bucket>`: MinIO, the tests' fake) |
| `PHX_SERVER` | set by `bin/server` | | serve HTTP |

Health: `GET /api/heartbeat` answers 200 (`{ok, service, version,
min_cli}`) while the server runs; it reads no database and is never
redirected.

## The runbook

Commands run on your machine, in a checkout of `v2` (or `main` once v2
ships), with `flyctl` logged in. Replace `YOUR-APP`, `arie.aveline.ai`,
`you@example.com`.

### 1. The Fly app

    fly apps create YOUR-APP
    cp fly.toml.example fly.toml            # then set app = 'YOUR-APP' in it
    echo 'AVELINE_FLY_APP=YOUR-APP' > .aveline-deploy

Makes an empty app (nothing runs yet). Both files are untracked. Undo:
`fly apps destroy YOUR-APP`.

### 2. The database: a new database and a login that owns only it

On your existing Postgres cluster, as its superuser (`fly postgres connect
-a YOUR-PG-APP`, or `psql` to your provider):

```sql
CREATE ROLE aveline_arie LOGIN PASSWORD 'GENERATED'   -- openssl rand -base64 24
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION;
CREATE DATABASE aveline_arie OWNER aveline_arie;
REVOKE CONNECT ON DATABASE aveline_arie FROM PUBLIC;
GRANT CONNECT ON DATABASE aveline_arie TO aveline_arie;
-- the citext extension the migration creates needs it present on the server;
-- if the login may not create extensions, create it now:
\c aveline_arie
CREATE EXTENSION IF NOT EXISTS citext;
```

Then the two checks, still as the superuser:

```sql
SELECT rolsuper, rolcreaterole, rolcreatedb, rolreplication FROM pg_roles WHERE rolname = 'aveline_arie';
-- all four: f
SELECT datname FROM pg_database WHERE has_database_privilege('aveline_arie', datname, 'CONNECT');
-- only aveline_arie (and template1/postgres only if PUBLIC still has CONNECT there:
-- REVOKE CONNECT ON DATABASE postgres FROM PUBLIC; if you want it closed)
```

Undo: `DROP DATABASE aveline_arie; DROP ROLE aveline_arie;`.

### 3. Secrets

    fly secrets set --app YOUR-APP --stage \
      DATABASE_URL='ecto://aveline_arie:GENERATED@YOUR-PG-APP.flycast:5432/aveline_arie' \
      SECRET_KEY_BASE="$(openssl rand -base64 64 | tr -d '\n')" \
      CLOAK_KEY="$(openssl rand -base64 32)" \
      PHX_HOST='arie.aveline.ai'
    # optional, for mail:
    fly secrets set --app YOUR-APP --stage POSTMARK_TOKEN='...' MAIL_FROM='aveline@aveline.ai'

`--stage` keeps them for the first deploy (nothing runs yet). Keep a copy
of `CLOAK_KEY` in your password manager: without it saved connection
passwords cannot be read. Undo: `fly secrets unset NAME`.

### 4. DNS and the certificate

At your DNS provider: a `CNAME` record `arie` -> `YOUR-APP.fly.dev`
(Cloudflare: **DNS only**, the grey cloud, so Fly terminates TLS). Then:

    fly certs add arie.aveline.ai --app YOUR-APP
    fly certs show arie.aveline.ai --app YOUR-APP     # until it says Issued

Undo: `fly certs remove arie.aveline.ai`, delete the record.

### 5. The first deploy

    bin/deploy --dry-run          # every guard, and what it would run
    bin/deploy                    # or: bin/deploy --expect <the tip's full sha>

`bin/deploy` refuses without an app name, refuses `aveline` (the v1
instance), refuses a dirty checkout or a moved trunk, and checks your
`fly.toml` from step 1, which is the app's config on this and every later
deploy (an app with no machines has no config of its own for Fly to fall
back on): it must exist, stay untracked, say `app = 'YOUR-APP'`, and set
nothing under `[build]` (the image is always the gated commit's
Dockerfile). Anything else you changed from `fly.toml.example` (region,
memory, env) is yours: the dry run lists those keys in one line and
refuses none of them. It then runs the full gate (`bin/gate`: every suite
and every smoke) on the trunk's tip unless that tree passed, then

    fly deploy ../aveline-deploy --config <checkout>/fly.toml --dockerfile ../aveline-deploy/Dockerfile ... --app YOUR-APP --ha=false --remote-only

building from a clean worktree of that commit (named as the build
context; your checkout supplies only the config, and a `fly.toml` edited
during the gate is refused). Fly runs `bin/migrate` once (the release
command) and starts one machine; it then checks one machine runs that
image and the home page answers 200. Undo: see "Rollback".

**Then freeze the migration** (see "Upgrades"):

    shasum -a 256 priv/repo/migrations/20261215000000_create_aveline.exs | cut -d' ' -f1 > priv/repo/FROZEN
    # commit it in a pull request into the trunk

### 6. Bootstrap: the first account, the workspace, the agent

    fly ssh console --app YOUR-APP -C "/app/bin/aveline rpc 'Aveline.Release.doctor()'"
    fly ssh console --app YOUR-APP -C "/app/bin/aveline rpc 'Aveline.Release.sign_in_link(\"you@example.com\", create: true, write: true)'"

The second prints a one-time link (15 minutes, single use): open it,
press **Log in**, keep or change the username you are given. (Each
operator task without `write: true` only says what it would do.) Then in
the page: **New workspace** (or `Aveline.Release.create_workspace("acme",
"Acme", "<your username>", write: true)`), then **Settings -> Mint the
deployer key** (or `Aveline.Release.mint_deployer("acme", write: true)`):
the key is shown once. On the agent's machine:

    printf '%s\n' "$KEY" | aveline login --api-url https://arie.aveline.ai --workspace acme
    aveline whoami

### 7. Charts: connecting a project's database

Make the project's read-only login with docs/queries.md, "A read-only
login for your project's database", then in the workspace's Settings add
the connection. A database on a private address (Fly's `.flycast` or
`.internal`, a 10.x address) is refused until you allow it:

    fly secrets set --app YOUR-APP QUERY_CONNECTION_ALLOW='YOUR-DB-APP.flycast'

Allow your projects' databases only, never the range or host your Aveline
database is on (docs/queries.md, "Where a connection may point").

**Fly Managed Postgres** (its read-only logins are `fly mpg users create
--role reader`, which read every table of their database): list the
cluster as a read-all host too. If that cluster also holds Aveline's own
database, the three settings that chart the project databases on it are:

    fly secrets set --app YOUR-APP \
      QUERY_CONNECTION_ALLOW='YOUR-CLUSTER-HOST' \
      QUERY_READ_ALL_HOSTS='YOUR-CLUSTER-HOST' \
      QUERY_OWN_SERVER=other_databases

(`YOUR-CLUSTER-HOST` is the host in the cluster's connection string, the
same one in Aveline's `DATABASE_URL`.) Aveline's own database stays
refused; read docs/queries.md, "Managed Postgres whose read-only logins
read everything", for what a read-all login can read. Undo: `fly secrets
unset` the three.

## Operator tasks

`Aveline.Release` by `rpc` (`fly ssh console -C "/app/bin/aveline rpc '...'"`),
each a dry run unless `write: true`, each printing what it did; mix twins
for a checkout (`mix aveline.<task> ... --write`):

| task | does |
|---|---|
| `doctor()` | the degraded modes, the database, migrations not run, the key (writes nothing) |
| `sign_in_link(email, create: bool)` | a one-time sign-in link; `create: true` makes the account whatever SIGNUP says |
| `create_workspace(slug, name, owner_username)` | a workspace and its owner |
| `mint_deployer(slug)` | a new deployer key, shown once; the old one stops |
| `grant(slug, username, "owner" \| "member")` | a role (recorded as the operator's) |
| `revoke(slug, username)` | takes a role away, never the last owner's; their builders are revoked |
| `migrate()` | runs pending migrations (what every deploy's `bin/migrate` does); writes |
| `move_files(to: :s3 \| :database)` | moves the files that exist into the store FILE_STORE names (or `to:`); the dry run counts what each store holds ("File storage") |
| `sweep_files()` | lists the bucket's objects no row names, over an hour old; deletes them with `write: true` |

## File storage

By default (`FILE_STORE=database`) a file's bytes live in its row, and
Postgres is all an instance needs. With `FILE_STORE=s3` new files' bytes
go to an S3-compatible bucket (Tigris on Fly) and the row names the
object (`files.store`, `files.object_key`; the bytes' sha256 kept in
`files.sha256`). Nothing changes on the wire: images are still served by
the instance's own file route after the same session and workspace
checks, with the same headers; the bucket is private and no browser is
ever given its address or a signed URL. Each object's key is
`w/<workspace id>/<random uuid>`, never a file's name; a person's photo
(`user_photos`, docs/api.md, "A person's photo") is kept the same way,
under `u/<account id>/<random uuid>`, and everything below (the mover,
the sweep, the doctor) counts photos with the files, as "people's
photos".

Writing: the upload's limits and image checks run first; then each image
is put in the bucket; then the message and its rows are written. A put
that fails refuses the post ("The images could not be stored just now.",
429 `images_unavailable`) and writes no row; a post refused after its
put deletes the objects it put. A delete that fails leaves an orphan
(logged): `sweep_files()` lists and deletes those. A row never names an
object that was not written. Reading: the object is read whole (6 MB at
most a file), capped at its row's size, and served only at that size and
sha256; a bucket that fails or answers wrong is a 500 and a log line,
never another file.

On Fly:

1. `fly storage create --app YOUR-APP` (a private bucket; it sets
   `BUCKET_NAME`, `AWS_ENDPOINT_URL_S3`, `AWS_ACCESS_KEY_ID` and
   `AWS_SECRET_ACCESS_KEY` as the app's secrets, which restarts it; the
   instance still keeps new files in the database until step 2).
2. `fly secrets set FILE_STORE=s3 --app YOUR-APP` (restarts it). Deploy
   the release that has this section first: an older release ignores
   `FILE_STORE`. The boot logs `config: files: kept in the bucket ...`;
   `doctor()` prints the same line.
3. Move what exists: `move_files()` (a dry run: the counts), then
   `move_files(write: true)`. Each file is copied, read back and compared
   (size and sha256) before its row names the object and drops its
   bytes; small batches, a pause after each file (`pause_ms:`, default
   250) so the one CPU keeps serving. It stops at the first failure,
   saying which file and why; run it again to resume. The database's
   space comes back after Postgres's autovacuum (or a `VACUUM FULL files`
   at a quiet time).

Leaving the bucket: `fly secrets set FILE_STORE=database`, keep the
bucket's four secrets, run `move_files(write: true)` (each file read,
checked, written into its row, read back, then deleted from the bucket),
then unset the secrets. While any row is in the bucket, the bucket's
settings must stay: `doctor()` says how many files cannot be served
without them.

**Rolling back** past the release that added the bucket, with files in
it, leaves those images unreadable (500) on the old code: move them back
first. Deleting: nothing in the app deletes a file or a workspace yet;
when a workspace is removed by hand, its objects are orphans for
`sweep_files()`, and so is an account's photo when its row is.

**Rolling back past people's photos** loses none: the older code shows
initials, does not read `user_photos`, and its `sweep_files()` lists only
`w/`, so it leaves the photos' objects alone. Its `move_files()` does not
know them either: do not leave the bucket on such a release, or the
photos in it are not served until the bucket's settings are back.

## Backups

The one database holds everything (accounts, workspaces, chat, files,
docs, queries; connection passwords encrypted under `CLOAK_KEY`); with
`FILE_STORE=s3`, the files' bytes are in the bucket instead, so **a
backup is the dump and the bucket** (copy it with any S3 tool, e.g.
`aws s3 sync s3://BUCKET ./aveline-files --endpoint-url
https://fly.storage.tigris.dev`, using the app's bucket secrets). Take a
dump on a schedule, from a machine that can reach it:

    pg_dump --format=custom --no-owner --dbname="$DATABASE_URL_FOR_BACKUPS" > aveline-$(date +%F).dump
    # restore into an empty database: pg_restore --no-owner --dbname=... aveline-YYYY-MM-DD.dump

Keep `CLOAK_KEY` with the backups' secrets: a restore without it has
unreadable connection passwords (owners can set them again).

## Upgrades

Until the first production deploy, v2 has one migration file edited in
place. **The first production deploy freezes it**: write
`priv/repo/FROZEN` (step 5) and from then on every schema change is a new
migration, **expand-only** (add tables and nullable columns, backfill,
switch readers; drop only in a later release), because a deploy runs the
new migration while the old code still serves.
`test/aveline/frozen_migration_test.exs` fails on any edit of a frozen
migration. An upgrade is then step 5 again: `bin/deploy`.

An index built `CONCURRENTLY` in a migration (the threads' search's
and the messages') waits for every transaction already open when it
starts, so a deploy can sit there while one long transaction ends; and
a build that is
interrupted leaves an invalid index, which the next deploy's run of
that migration drops and builds again.

The messages' search (`message_search`) is three migrations: the table
and its triggers, a backfill of the messages that exist (batches of a
thousand, outside a transaction, safe to run again), then the index.
Between the first and the last a search is right and unindexed; a
message written during the deploy, by either release, is stored by the
trigger.

**Postgres 15 or newer.** The workspace logo's migration
(`20261217000001_workspace_logos.exs`) uses `ON DELETE SET NULL
(file_id)`, a column list on a foreign key's action, which Postgres 15
added; on 14 or older that migration fails and the deploy stops there.

## Rollback

    fly releases --app YOUR-APP                         # find the image of the release before
    fly deploy --app YOUR-APP --image <that image> --ha=false

Expand-only migrations mean the old code runs on the new schema; a
migration is never rolled back on production (fix forward). `bin/deploy`
is the normal path; this is the emergency one.

Rolling back to a release from before the workspace logo while a
workspace has one: the old chat file door (`GET /files/:id`) does not
know a logo's file from a chat image, so that workspace's own members and
its deployer key can fetch the logo's bytes by file id there (nobody
outside the workspace can). Remove the logos first if that matters.

## Uploads on their way

An uploaded image is a file in the machine's temporary directory while
its request is read, in a directory only the server's user can open, and
is removed when the request ends. A server killed outright (`kill -9`)
can leave such files there until the machine or container is replaced.

The server takes a body at the pace of whoever sends it. Nothing in
`fly.toml` or in this guide has the proxy in front hold a request back
until it is whole (it ends TLS and passes requests on), so a slow sender
is taken to be the server's to wait for, and it does, a piece at a time
(docs/api.md, "How slowly a body may come"). Behind a proxy that does
hold bodies back, they arrive fast and none of this is reached.

What a slow sender can cost, at the worst:

- **signed out**: a body under `/papi` outside a workspace that says it
  is over 64 KB is refused before any of it is read; one within that,
  or one that says no length, has 92 seconds at most, so a connection
  that only drips holds 64 KB for a minute and a half;
- **uploads**: at most four are read at once on a machine, two for one
  account, and a key counts as the account that minted it, in whatever
  workspace: one person with every key they minted holds two, half.
  Holding all four takes two accounts, each connection sending at about
  4.4 KB a second or more (a piece in its 15 seconds), 55 minutes a
  request at most and then again;
  others' uploads are `429 upload_busy` meanwhile, and messages without
  images are not held up. A workspace is not counted: its people and its
  agents upload side by side, two each;
- **JSON behind a door**: 1.5 MB for 13.5 minutes at most, from someone
  the door let in.

**Upgrading Bandit or Thousand Island.** The clock ends a read that
never comes back by shutting the reading side of the server's own
socket, which it finds inside those libraries' structs
(`AvelineWeb.BodyClock`). If they move, it falls back to killing the
request 15 seconds later, and a dripped body is held that much longer.
`mix test test/aveline_web/slow_body_test.exs` says so ("did not reach
its refusal"): run it, as the whole suite does, on any upgrade of
either.

## Logs

    fly logs --app YOUR-APP

Look for `config:` lines at boot (degraded modes; where files live), `files:`
lines (a put to the bucket that failed, an orphan), `sign-in mail` lines
(mail failures, by kind only), `limited` lines (a rate budget refused). No
line ever holds a token, a code, a key or an invite link.

## No mail

Without `POSTMARK_TOKEN` the instance mails nothing; a sign-in started in
the page answers as usual and the log says the mail was not sent. Every
sign-in is then the operator's link (step 6, without `create: true` for
an existing account). Invite links still work: the person opens the link,
the operator prints their sign-in link, they come back to the link.

## Before going live

- [ ] `SIGNUP` is `closed` or `invite` (`doctor` warns on `open`).
- [ ] `CLIENT_IP_HEADER=fly-client-ip` (fly.toml.example sets it).
- [ ] HTTPS forced: `PHX_SCHEME` unset (https) and `force_https` in fly.toml;
      `curl -sI http://arie.aveline.ai/` answers a redirect.
- [ ] `curl -s https://arie.aveline.ai/api/heartbeat` answers 200.
- [ ] The CSP is present: `curl -sI https://arie.aveline.ai/ | grep -i content-security-policy`.
- [ ] `CLOAK_KEY` set and saved in your password manager.
- [ ] Two-factor on the owner's email account: whoever reads that inbox can
      sign in as the owner, and an owner's tap approves a deploy.
- [ ] `doctor()` reports nothing you did not choose.
- [ ] `priv/repo/FROZEN` committed after the first deploy.
