# The API

Every `/papi` answer is one envelope (`AvelineWeb.Envelope`):

    {"ok": true, ...payload}
    {"ok": false, "error": {"code": "...", "message": "..."}}

Writes are POSTs carrying the page's CSRF token in `x-csrf-token`; a stale
token is `403 {"code":"csrf"}`, which the client answers by asking
`/papi/me` for a fresh one and sending once more (`Api.send`).

## Pages (the Elm shell)

| path | what |
|---|---|
| `/` | home: your workspaces, or signing in |
| `/new` | a new workspace |
| `/w/<slug>`, `/w/<slug>/...` | a workspace, behind the door |
| `/login/<token>` | the page a mailed link opens (reads, never spends) |
| anything else | the unknown page: the shell, 404, `noindex`, no CSRF token |

## People's API (`/papi`, pipeline `:papi`)

| door | body | answer |
|---|---|---|
| `POST /papi/auth/start` | `{email, next?}` | `{}` always (docs/identity.md) |
| `POST /papi/auth/link` | `{token}` | `{next, new, csrf, user}` |
| `POST /papi/auth/code` | `{email, code}` | `{next, new, csrf, user}` |
| `POST /papi/auth/logout` | | `{csrf}` |
| `POST /papi/auth/logout-everywhere` | | `{csrf}`; every session of the account ends (`401 signed_out` for a stranger) |
| `GET /papi/me` | | `{csrf, user: null | {email, username, workspaces}}` (`no-store`) |
| `POST /papi/me/username` | `{username}` | `{user}` |
| `POST /papi/workspaces` | `{name, slug?}` | `{workspace: {id, slug, name, role: "owner"}}` |

`workspaces` are `[{id, slug, name, role}]`, role `owner` or `member`, by
name. A workspace's slug is v1's rule (`[a-z0-9][a-z0-9-]*`, 1 to 60),
derived from the name when none is given, and never changes (a database
trigger refuses). A taken slug is `409 slug_taken`. An account makes at
most 20 workspaces (`422 workspace_cap`) and 5 an hour (`429
rate_limited`). A signed-out caller of
a door that needs an account is `401 signed_out`.

## A workspace's API (`/papi/workspaces/<slug>/...`, pipeline `:papi_workspace`)

| door | answer |
|---|---|
| `GET /papi/workspaces/<slug>` | `{workspace: {id, slug, name, role}}` |

The door (`AvelineWeb.Plugs.WorkspaceDoor`) runs before forgery
protection: a signed-out reader, a non-member and a slug that names
nothing all get **the unknown answer**, `404 {"ok":false,"error":
{"code":"not_found","message":"Nothing is here."}}`, byte for byte the
answer of any `/papi` address that names nothing
(`test/aveline_web/workspaces_api_test.exs`). Pages under `/w/<slug>` do
the same with the unknown page.

## Agents' API (`/api/...`, pipeline `:agent`)

Not built yet (PR 2: a bearer agent key, no session). Every address under
`/api` is the unknown answer.
