# Connections, saved queries and charts

For whoever runs an Aveline instance and for a workspace's owners. A
workspace's owners **connect** a Postgres database of their own project
through a read-only login; anyone in the workspace (people and agents)
then **saves queries** against it, runs them, and draws them as charts in
docs and messages (a ```` ```chart ```` block whose `query:` line names
one). Saved queries are the Workshop's, lifted; the difference is where
they run: never against the instance's own database, always against a
connection a workspace owner made.

## Connecting a database

An owner of the workspace gives a connection:

- **a name** (`analytics`: lowercase, digits and hyphens) and a one-line
  description;
- **a URL template** with the literal text `<password>` where the
  password goes, for example
  `postgres://reader:<password>@db.example.com:5432/app?sslmode=require`
  (`sslmode` may be `disable`, `require` or `verify-full`; none means
  `require`);
- **the password**, apart. It is stored encrypted (AES-GCM, the
  instance's `CLOAK_KEY`), used only to dial, never shown again by any
  page or door, and never logged. "Rotate password" replaces it.

Members and agents see a connection's name, description, host, port and
database (useful, and not secret to them); the template and its user are
the owners' to read. Only an owner, in a browser, creates, edits,
rotates, deletes or tests one. "Test" dials it now and reports what the
guard found (below). A connection a current query names cannot be
deleted.

### A read-only login for your project's database

Make a login of its own for queries, granted `SELECT` on what queries may
read and nothing else:

```sql
-- as a superuser of your project's database
CREATE ROLE aveline_reader LOGIN PASSWORD '...'
  NOSUPERUSER NOCREATEDB NOCREATEROLE NOREPLICATION NOINHERIT CONNECTION LIMIT 4;
ALTER ROLE aveline_reader SET statement_timeout = '5s';
ALTER ROLE aveline_reader SET temp_file_limit = '100MB';
ALTER ROLE aveline_reader SET work_mem = '16MB';
GRANT CONNECT ON DATABASE app TO aveline_reader;
GRANT USAGE ON SCHEMA public TO aveline_reader;
GRANT SELECT ON orders, plans, signups TO aveline_reader;
-- Postgres 17 and later (16 and earlier: the same without the last boolean)
REVOKE EXECUTE ON FUNCTION pg_logical_emit_message(boolean, text, text, boolean) FROM PUBLIC;
REVOKE EXECUTE ON FUNCTION pg_logical_emit_message(boolean, text, bytea, boolean) FROM PUBLIC;
```

Then check that it is a member of no other role (`\du aveline_reader`),
that no `dblink` or `postgres_fdw` is usable by it, and which of your own
`SECURITY DEFINER` functions `PUBLIC` may call (`SELECT p.oid::regprocedure
FROM pg_proc p WHERE p.prosecdef AND has_function_privilege('aveline_reader',
p.oid, 'EXECUTE')`): a query could call them. The login can still read the
catalog (table and column names, function sources): keep no secrets there.

## What the guard refuses

Before a connection's first run (and after every edit or rotation), the
guard asks the database what the login may do, for the role it is and
every role it can become (its memberships, inheriting or not, and the
session user). Queries on that connection are **off**, with no override,
when the login is or can become:

- a **superuser**: server files, every role's password hash, ending any
  session, replication slots that outlive the rollback;
- **REPLICATION**: replication slots and the log stream;
- a member of `pg_read_server_files`, `pg_write_server_files`,
  `pg_execute_server_program` (the server's files and programs),
  `pg_signal_backend` (ending other roles' sessions), `pg_monitor` (every
  session's SQL and the server's settings), `pg_read_all_data` (every
  table of every database it can reach) or `pg_checkpoint`;
- able to use **dblink** or a **foreign server** (postgres_fdw): a second
  connection that is not read-only and commits its own writes.

A login that may call `pg_logical_emit_message` (every login, unless
revoked as above) is a **warning** the owners read on the connection's
test: it can write to the database's log from a read-only query.

## How a query runs

On a fresh connection, dialled for that run alone and closed after it:
the saved SQL is first prepared on its own in a short read-only
transaction (so it is one statement, a query, and cannot close the
wrapper around it), then run in a read-only transaction under a
savepoint, with a 5 s statement timeout, a 1 s lock timeout and an idle
timeout, inside a wrapper whose names are fresh each run, that sends at
most 1,000 rows and about 1 MB, each row as its JSON text. Session
advisory locks it took are released inside the transaction, and the
transaction is always rolled back. A run that has not answered 2 s past
its time (and its dial) is killed with its connection.

At most two runs at once a node; a result is kept 60 s (an error 10 s)
per workspace, query version and connection version, and shared; each
caller has 60 runs and 20 s of running time a minute, and 10 "Run again"
a minute.

## Where a connection may point

The instance dials an address a workspace owner names, so by default it
reaches only the public internet. It refuses, at dial time, the address
the host name resolved to (and it then connects to that very address, so
a DNS answer cannot change in between):

- loopback (`127.0.0.0/8`, `::1`), private ranges (`10/8`, `172.16/12`,
  `192.168/16`, `100.64/10`, `fc00::/7`), link-local (`169.254/16`,
  `fe80::/10`) and the cloud metadata address (`169.254.169.254`),
  unspecified, multicast and reserved addresses;
- any port but 5432, 5433 and 6432 (`QUERY_CONNECTION_PORTS`, comma
  separated, to change the list);
- **always** the instance's own database server, whatever the allow
  list says: its host name as configured, every address that name resolves
  to at dial time, at **any** port and **any** database name (and, when it
  is on a loopback address, every loopback address), so no owner can point
  a connection at the server with another database name or port and guess
  passwords through the test door; and a session whose database and
  cluster identifier are the instance's, however it was reached. (The
  suite and dev compile in a narrower rule, the exact database only,
  because their scratch query databases share the local server; a release
  never has it.) This check fails closed: a
  session that will not say which database and cluster it is
  (`current_database()`, `pg_control_system()`), or a moment when the
  instance cannot read its own, refuses the run ("Could not tell whether
  that is this Aveline instance's own database"); the instance's own
  identity is kept once read, a failed read never;
- without TLS (`sslmode=disable`), every address the operator did not
  allow.

**Your projects on a private network** (the normal case for a
self-hoster): allow them, by name or range, with the instance's setting
`QUERY_CONNECTION_ALLOW`, comma-separated:

```
QUERY_CONNECTION_ALLOW=db.internal,10.0.0.0/8,fd00::/8
```

An allowed address may also use `sslmode=disable`. Allow only what your
workspaces' owners should reach: an allowed range is every database in it. **Never allow the range (or the host) your Aveline database is on**:
the instance refuses its own database server by name and by every address
it resolves to (an IPv4-mapped IPv6 address, `::ffff:a.b.c.d`, compared as
the IPv4 address it is), but an allowed range is the owners' to reach,
neighbours of your Aveline database included.

**What a failed dial says** is one of a few fixed sentences, never the
driver's or the server's own words: "Could not connect to that database:
it did not answer, or it refused the sign-in." (a closed port, a wrong
password, a database that does not exist and a role that does not exist
all read the same), "That database did not answer in time.", "TLS with
that database failed.", "That did not answer as Postgres.", or one of the
rules' refusals above. So the test door (10 a minute) says reachable or
not, and nothing a scanner or a password guesser could use.

## A hostile server

A connection's server is the workspace's, not the instance's: it is
treated as hostile, and the instance bounds what it accepts.

- **The byte cap is not the server's to undo.** The wrapper names the
  schema of everything it uses (`pg_catalog.octet_length`,
  `pg_catalog.sum`, `pg_catalog.row_to_json`, `OPERATOR(pg_catalog.<=)`,
  `CAST(... AS pg_catalog.text)`; its numbers are literals), and both
  transactions first put `pg_catalog` at the head of `search_path` (then
  the role's own path, so the saved SQL's names still resolve). A role
  that creates `public.octet_length` returning 0 and sets its
  `search_path` to `public, pg_catalog` no longer lifts the cap (it
  brought ~105 MB into the node from one run before; ~2 MB now).
- **The instance's own bound.** A server that does not speak honestly
  needs no SQL at all, so each run's task, the connection's processes and
  the test door's task have a heap limit (`Rules.run_heap_bytes/0`,
  64 MB, binaries they reference counted): past it that process is
  killed, never the node, and the caller is told "That result was too
  large: the run was stopped." (or, when it was the connection's process,
  the plain dial sentence). A legitimate run at the 1 MB cap needs about
  8 MB. A message the server declares larger is read 64 MB at a time at
  most, so a lie about a message's length costs at most that.
- **What is kept from it is short**: a query's error is cut at 500
  characters, role names the guard reports at 200, the server's version
  at 80; a dial's error is a fixed sentence. Logs are cut by the logger.
- **Time** is bounded as before (the statement timeout, the dial's, the
  hard stop), and **one workspace holds one run at a time**
  (`Rules.workspace_concurrency/0`; the node holds two), so no workspace
  can hold every slot.

## The key (CLOAK_KEY)

Connection passwords are encrypted with the instance's `CLOAK_KEY`
(`Aveline.Vault`, base64 of 32 bytes; dev and test use a fixed public
key). **Missing or malformed in production, the instance still starts**
(never a crash loop) and logs one error: every connection door that needs
a password (adding one, setting a password, testing, running) answers 409
`connections_key`, "Connections are unavailable: this instance's
CLOAK_KEY is not set. Its operator sets it (docs/queries.md)."; nothing is
encrypted with a throwaway key. **A key that changed** (rotated without
re-encrypting) leaves the stored passwords unreadable: that connection
answers 409 `connections_key`, "This connection's password cannot be read
with this instance's key (CLOAK_KEY changed). An owner sets its password
again.", and setting it again mends it.

## Connection poolers

Transaction pooling (pgbouncer in `pool_mode = transaction`) works: a run
uses unnamed prepared statements, and every statement but the guard's
catalog query is inside one of two transactions (the prepare's, the
run's), so each reaches one server connection; nothing is set on the
session; advisory locks are released inside the run's transaction; a
killed run drops its client connection mid-transaction, which a pooler
answers by closing that server connection. The guard's query may reach
another server connection, but as the same login role, and what it reads
is the role's.

## What a run's answer says

`{run: {name, version, connection, columns, rows, truncated, ms, at_ms}}`,
or `{run: {..., error, at_ms}}` for a query that failed: the database's own
message and position for a mistake in the query, never anything about the
connection's credentials. A connection the guard refused is 409
`queries_off` (owners and the deployer read why; everyone else that it is
off).
