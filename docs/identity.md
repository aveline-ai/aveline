# Identity: accounts, signing in, sessions, mail

Who is reading, and how a browser becomes an account. Lifted from
ermwut's identity (its docs/identity.md), with every rule kept; what
differs is said under "Not like ermwut". Decisions live in pure modules
(`Aveline.SignIn.Rules`, `Aveline.SignIn.SignupMode`,
`Aveline.Accounts.UsernameRules`); the doors in `Aveline.SignIn`; the rows
in `Aveline.SignIn.LoginTokens`, `Aveline.Accounts.Users` and
`Aveline.Accounts.Sessions`.

## Accounts

`users` (uuid `id`, `email` citext unique, `username` citext unique,
`last_login_at`). An account is an email address and nothing else: no
password, so nothing to reset or leak. **People have no keys**; only
agents will (PR 2).

**An account shows up by its username, never its email.** A new account
is named at its first sign-in (`UsernameRules.candidates_for/1`): `user`
and a two-digit number drawn from the account's id (`user42`), a few
draws, and last a piece of the id (`user_3f2a9c`); never a count. The
win says "You'll show up as user42 · Change" (`Ui.Username`, `POST
/papi/me/username`). A typed username is trimmed, 3 to 24 graphemes,
printable (no control, format or private-use characters), holds no `@` in
any form, and is not a voice of the site's (agent, claude, aveline,
system, admin, support, moderator, deployer, builder, or anything that
folds to one through case, separators, lookalikes and affixes). Unique
regardless of case: the column decides a race.

## Who is reading

`AvelineWeb.Plugs.Reader` reads the session cookie's token once a request
and looks it up in `sessions`: a live row (not revoked, not expired) names
its account (`Aveline.Accounts.Reader`); anything else is nobody (`nil`).

Every page is the shell (`AvelineWeb.Shell`), which carries
`<meta name="me">`:

```
{"signed_in": true,  "username": "arie", "workspaces": [{"id", "slug", "name", "role"}]}
{"signed_in": false, "username": null,   "workspaces": []}
```

**No email**: the shell is HTML a saved page or a cache can keep. So the
shell is `private, no-store`. The app asks `/papi/me` on every boot too,
which brings the email and the session's current CSRF token.

## Sessions

The session cookie `_avl_session`: encrypted and signed, host-only (no
`domain`), `SameSite=Lax`, `HttpOnly`, `secure` in every build but dev's,
a year long. It holds:

- `token`: a signed-in browser's session token (32 random bytes). Its
  sha256 is a `sessions` row (`user_id`, `expires_at` a year on,
  `revoked_at`); **the row is the truth**.
- `browser`: a random key minted when the browser starts a sign-in (see
  "The code").
- `_csrf_token`.

A sign-in **clears the session** and starts a fresh one holding only the
new token (and a fresh CSRF token, returned in the answer): whatever the
cookie held before, a planted cookie included, is worth nothing after.
**Log out** (`POST /papi/auth/logout`) revokes the row and clears the
session; the cookie as it was (a copy someone kept) is nobody from then
on. Other browsers of the account stay signed in. (Sockets arrive in PR 2:
sign-out will drop that browser's sockets too.)

The daily sweep (`Aveline.Sweeper`) deletes spent sign-ins and those
expired a day, and sessions revoked or expired a month, in bounded batches.

## Signing in (`/papi/auth/*`)

Every one is a POST through `:papi`, with the page's CSRF token: **a GET
never signs anyone in** (except the dev-only `/dev/login-as`, compiled out
of prod).

- **Start** (`Aveline.SignIn.start/2`): the address is trimmed and
  lower-cased; only its shape is ever refused ("That doesn't look like an
  email address"). Otherwise the answer is `{"ok":true}` whether the
  address has an account, has none, is over its rate limit, or may not
  become an account under SIGNUP: **no enumeration**
  (`Rules.decide_start/3` says only whether a mail goes).
- **The token**: 32 random bytes (the link) and a separate six-digit code,
  both stored as sha256 and never logged, good for 15 minutes, single
  use. Several may be live for one address.
- **The link** (`GET /login/<token>`, `LoginController`) reads the token
  and writes nothing: it serves the shell with `<meta name="login">`
  (`{"state":"confirm","email","next"}` or `{"state":"expired"}`), is
  `noindex`, its request line is never logged (`Endpoint.log_level/1`), the
  shell's `no-referrer` keeps it out of any Referer, and its Log in button
  POSTs `/papi/auth/link`, the one thing that spends it (one statement: of
  two opens exactly one wins). A mail scanner that prefetches the link
  cannot burn it.
- **The code** (`POST /papi/auth/code`) redeems only from the browser that
  asked: the row keeps the sha256 of the asking browser's key, and the
  lookup needs the same key from this browser's session. Five tries (a
  wrong one counts on the row; the fifth kills the token), compared in
  constant time under a row lock. A code from another browser, one out of
  tries, one spent and an expired link all answer one sentence: "That
  sign-in link has expired. Ask for a new one."
- **A sign-in** (`redeem`): the account is found, or made and named if
  SIGNUP (or the operator's link) allows (`Rules.decide_redeem/3`); a
  session row is written; the answer is `{next, new, csrf, user}`.
- **`next`** is a local path or nothing (`Rules.local_path/1`: starts with
  one `/`, no `//`, no backslash, no space, no control character, at most
  200), so a sign-in can never be aimed off the site.

### Not like ermwut

ermwut gives every visitor a silent guest (a cookie and a `guests` row)
and ties the code to the guest; it rotates and retires the guest id at
sign-in so a stale request cannot answer as the account. Aveline has no
guests (nothing a stranger does is kept), so the minimum is kept instead:
the **browser key** in the encrypted session cookie, minted at a start,
whose hash the token row holds. It gives the same guarantee (only the
browser that asked can redeem the code), and the rotation's job is done by
clearing the session at sign-in and by the `sessions` row being the truth.
The colour scheme is a plain cookie (`avl_scheme`, written by app.js), not
an account preference.

## Sign-up mode (`SIGNUP`)

Read at boot (config/runtime.exs; `Aveline.SignIn.SignupMode`):

| mode | an unknown address | an existing account |
|---|---|---|
| `open` (default) | becomes an account | signs in |
| `invite` | **treated as closed until invites exist (PR 7)** | signs in |
| `closed` | no account; no mail goes, and the answer is the same | signs in |

A token minted while open that is spent after the mode closed cannot make
the account ("Sign-up is closed on this instance."; whoever sees that has
proved the address is theirs, so it reveals nothing).

## No mail: the operator's link

An instance with no `POSTMARK_TOKEN` sends no mail (`Aveline.Mail.Off`;
the start still answers the same, and the log says the mail was not
sent). Its operator prints a one-time link instead:

    bin/aveline rpc 'Aveline.Release.sign_in_link("you@example.com")'
    bin/aveline rpc 'Aveline.Release.sign_in_link("you@example.com", create: true)'
    mix aveline.sign_in_link you@example.com [--create]      # from a checkout

The link is a token like a mailed one (15 minutes, single use, spent by
the page's POST) with no code and no browser: whichever browser opens it
and presses Log in is signed in. It makes the account only if SIGNUP
allows, or with `create: true` (how the first account of a closed
instance is made).

## Rate limits

The sign-in mail's budget (`config :aveline, :sign_in_mail_budget`). A
start reserves all its buckets or none (`Aveline.Limiter`, arithmetic in
`Aveline.Limiter.Rules`):

| bucket | default |
|---|---|
| `start:browser:<hash of the browser key>` | 10 an hour |
| `start:address:<email>` | 30 an hour |
| `start:source:<key>` | 20 an hour |
| `start:global` | 200 a day |

All in this node's memory: best effort, emptied by a restart (ermwut
counts its global bucket in Postgres for a cluster; one instance is one
node here, so it is not). `source` is a per-boot HMAC of the trusted
client-IP header (`CLIENT_IP_HEADER`, default `fly-client-ip`,
`AvelineWeb.ClientSource`); without the header the bucket is left out
rather than shared by every visitor behind a proxy; no raw IP is stored or
logged. A refusal logs only the policy ("sign-in mail limited: address").
The limiter not answering fails open. None of this is a security control
on its own: a token is still hashed, single use, fifteen minutes and five
tries.

## Mail

`Aveline.Mail.sign_in/4` builds the one mail ("Sign in to Aveline", the
link, the code spaced "482 913", "Both work for 15 minutes");
`Aveline.Mail.deliver/2` posts it through `Aveline.Mailer` and never
raises: a failure is logged by address, never by token. Production:
Postmark (`POSTMARK_TOKEN`, from `MAIL_FROM`, stream `POSTMARK_STREAM`),
over Req. Dev: the local mailbox at `/dev/mailbox`; the link and code are
logged and `GET /dev/last-login` answers `{email, link, code}`. Tests:
Swoosh's test adapter.

## Dev: log in as anyone

    GET /dev/login-as/<username or email>?to=/path

Only where `:dev_routes` is on (config/dev.exs), compiled out of prod and
of `mix test` builds (`test/aveline_web/dev_routes_test.exs`). It mints a
real token and spends it through the mailed link's own door; an email
nobody has makes the account if SIGNUP allows.
