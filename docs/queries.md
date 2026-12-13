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

**A saved password goes only to the address it was entered for.** An
edit that changes where or as whom the connection dials (its host,
port, database or user, or a weaker `sslmode`: `verify-full` to
`require`, or anything to `disable`) needs the password again in the
same request; without it the edit is refused and nothing changes.
Otherwise one owner could point a connection another owner made at a
server of their own and catch its password at the next test or run (v1
refused this too). A new description, a stronger `sslmode`, or the same
address written differently (the host's case, the default port spelled
out) keeps the saved password. The settings' Edit form marks the
password required, and says why, as soon as the URL readdresses the
connection.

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
- **REPLICATION** (replication slots and the log stream), **CREATEROLE**,
  **CREATEDB** or **BYPASSRLS** (reads past row-level security);
- a member of `pg_read_server_files`, `pg_write_server_files`,
  `pg_execute_server_program` (the server's files and programs),
  `pg_signal_backend` (ending other roles' sessions), `pg_monitor` (every
  session's SQL and the server's settings), `pg_write_all_data` or
  `pg_checkpoint`;
- a member of `pg_read_all_data` (every table of the database it
  connects to), **unless** the operator listed the server in
  `QUERY_READ_ALL_HOSTS` (below, "Managed Postgres whose read-only logins
  read everything"); the owners are told so;
- able to use **dblink** or a **foreign server** (postgres_fdw): a second
  connection that is not read-only and commits its own writes.

These hold on every server, listed or not: a listed server accepts
`pg_read_all_data` and nothing else. The decision is pure
(`Aveline.Queries.GuardRules`, on the facts the database gave and whether
the address dialled is listed); every sentence is
`Aveline.Queries.Refusal.guard_off/1`.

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
- the instance's own database server (unless the operator sets
  `QUERY_OWN_SERVER=other_databases`, below; its own database is refused
  always), whatever the allow list says: its host name as configured, every address that name resolves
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
neighbours of your Aveline database included. (Its server shared with
your projects on purpose: `QUERY_OWN_SERVER`, next.)

**The instance's own database server, shared** (`QUERY_OWN_SERVER`): an
operator whose Aveline database sits on the same managed cluster as the
project databases he charts sets `QUERY_OWN_SERVER=other_databases`.
Then a connection to that server is allowed to any database **but the
instance's own**, which is still refused always, decided twice: at dial
time by the database name the connection names (compared exactly, as
Postgres takes a connection's database name), and after connecting by
what the server says (`current_database()` and its cluster identifier,
the check above; it fails closed when either cannot be read). Nothing
else about the dial changes: the server's address must still be allowed
by `QUERY_CONNECTION_ALLOW` if it is private (that is how the operator
opts the address in: nothing is allowed automatically), and the ports and
TLS rules hold. Unset, or `refuse`, the server is refused whole as above.
The cost, plainly: the connection test door (10 a minute per owner, in
the node's run slots) can now dial the server Aveline's database is on,
so an owner of any workspace can try logins against it at that rate.

**What a failed dial says** is one fixed sentence for each kind of
failure, never the driver's or the server's own words
(`Aveline.Queries.DialFailure`, said by `Aveline.Queries.Refusal.dial/1`):
the host name does not resolve; the connection was refused or nothing
answered in time; the server offers no TLS; its TLS certificate could
not be read (below, "TLS"); its certificate could not be verified
(`verify-full`); another TLS failure; the sign-in was refused (a wrong
user and a wrong password read the same, 28P01 or 28000);
there is no database by that name (3D000); too many connections
(53300); another refusal from the server; or it did not answer as
Postgres. Or one of the rules' refusals above. A failed dial logs one
line, `query dial failed: <reason> host=<host>`: never the URL, the user
or what the server said.

So the test door (10 a minute) says whether a server answered and why it
would not let the connection in. It never says which of the user or the
password was wrong, and a server's words go nowhere. **On the instance's
own database server** (reachable only with
`QUERY_OWN_SERVER=other_databases`, above) every refusal the server sends
at sign-in reads the same, "That database refused the connection.": a
missing database, a connection limit or a missing `CONNECT` privilege is
answered only after the password was accepted, so telling them apart
there would tell an owner the password of a role on Aveline's own server
was right. (On any other server it tells nothing a successful dial would
not.)

## TLS

- `sslmode=require` (and `prefer`, `allow`, `verify-ca`, read as it, and
  no `sslmode` at all) encrypts and does **not** verify the server's
  certificate, as libpq's `require`: it keeps the line private from
  anyone watching it, not from a server pretending to be yours.
- `sslmode=verify-full` checks the certificate against the system's CA
  store (`:public_key.cacerts_get/0`), and the host name the URL gives
  against the certificate.
- `sslmode=disable`: no TLS, only for an address the operator allowed.

**A certificate Erlang cannot read.** Even `require` reads the server's
certificate (TLS needs its key). Erlang/OTP 28's certificate decoder
enforces size limits from the X.509 standard on the certificate's
names, and a certificate that breaks one cannot be used at all ("That
database's TLS certificate could not be read"). Aveline runs OTP 28.5,
which accepts the common case: a CommonName longer than the standard's
64 characters, up to 255 (relaxed in OTP 28.4.2, OTP-20049; OTP 28.1
refused it). Crunchy's
postgres-operator names a cluster's server certificate after its
primary service's host name, `<cluster>-primary.<namespace>.svc.cluster.local`,
which is easily longer. Still refused by every
released OTP (28.5.0.2 checked; OTP 29.2's lenient decoder is not used
by its TLS), and no TLS option of Erlang's relaxes it: a country name
(`C=`) that is not two or three letters (an empty one included); an
email address in the name that is empty or longer than 255 characters;
and, written as a PrintableString (as Go writes ASCII), an organization
or unit name over 64 characters, a locality or state over 128, or a
CommonName over 255.
For such a server, on a private network, the operator's alternative is
to allow its address (`QUERY_CONNECTION_ALLOW`) and connect it with
`sslmode=disable` (Fly's private network, 6PN, carries traffic between
its hosts over WireGuard). On the public internet there is no
alternative but a certificate the server's owner reissues.

## Managed Postgres whose read-only logins read everything

Some managed providers make no narrower login than "reads everything".
On **Fly Managed Postgres**, `fly mpg users create --role reader` makes a
login that is a member of a `reader` role, itself a member of
`pg_read_all_data`; nobody gets a superuser, and no login with only
`SELECT` on chosen tables can be made. The guard refuses such a login
everywhere by default, so charts cannot work there at all.

The instance's operator (no page, no door, no workspace switch: an
environment setting read at boot) may accept them for named servers:

```
QUERY_READ_ALL_HOSTS=YOUR-CLUSTER.flycast,fdaa::/16
```

Hosts and CIDRs, comma-separated, the allow list's shape; malformed stops
the boot. A connection whose **dialled address** matches an entry (the
same matcher as `QUERY_CONNECTION_ALLOW`: a host name entry by the host
the template names, whose address is the one dialled; a range by the
address dialled, an IPv4-mapped IPv6 address as its IPv4 address) has
`pg_read_all_data` accepted, and nothing else: every other refusal in
"What the guard refuses" holds there, and the run is still the read-only,
rolled-back transaction it always is. The boot log and
`Aveline.Release.doctor()` say one line naming the listed hosts. It does
not let the connection reach the server: that is still
`QUERY_CONNECTION_ALLOW`'s (and `QUERY_OWN_SERVER`'s, for the instance's
own server).

**What it gives up**: such a login reads **every table in the database
it connects to**, not only the ones an owner meant to chart. Anyone in a
workspace that has the connection (members and agents included) can save
a query that reads any of them, password hashes of the project's own
users and its secrets tables included. It is per server, and the
operator's, because it is a property of how that server's logins are
made, and because it widens what every workspace on the instance can
read there: a workspace owner cannot turn it on.

**With both settings on** (one cluster holding Aveline's own database and
the project databases, `QUERY_OWN_SERVER=other_databases` and the cluster
listed in `QUERY_READ_ALL_HOSTS`), what remains possible, plainly:

- a read-all login reads every table of the **one database it connects
  to**; another project's database on the cluster is another connection;
- it **cannot reach Aveline's own database through Aveline**: a
  connection naming it is refused at dial time and again after
  connecting;
- Postgres has **no query across databases** without an extension:
  `dblink` and `postgres_fdw` are not trusted extensions (only a
  superuser, or the provider's admin, may `CREATE EXTENSION` them), a
  read-all login has no `CREATE` on the database, and a run's read-only
  transaction refuses `CREATE EXTENSION` anyway. **Caveat for the
  operator**: if either is already installed in a project database, the
  guard sees that the login may use it and turns queries off there (a
  `REVOKE EXECUTE` on dblink's functions, or no `USAGE` on the foreign
  server, turns them back on); check with `\dx` in each project
  database you connect;
- the test door can try logins against the cluster at 10 a minute per
  owner (above, "Where a connection may point").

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
