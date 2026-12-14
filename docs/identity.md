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
and looks it up in `sessions`: a live row (`Aveline.Accounts.SessionRules`:
not revoked, not past its year, used within 30 days) names its account
(`Aveline.Accounts.Reader`); anything else is nobody (`nil`).

Every page is the shell (`AvelineWeb.Shell`), which carries
`<meta name="me">`:

```
{"signed_in": true,  "username": "arie", "workspaces": [{"id", "slug", "name", "role", "logo", "default"}], "signup": "invite"}
{"signed_in": false, "username": null,   "workspaces": [],                                "signup": "invite"}
```

`signup` is the instance's sign-up mode (below), the same for every
reader and no secret: a signed-out page words itself by it ("What a
signed-out person reads").

**No email**: the shell is HTML a saved page or a cache can keep. So the
shell is `private, no-store`. The app asks `/papi/me` on every boot too,
which brings the email and the session's current CSRF token.

## Sessions

The session cookie is `__Host-avl_session` wherever it is `Secure` (every
build but dev's), so a browser refuses it a `Domain`, a path but `/`, or
plain http; where it cannot be Secure (dev, and a compose build over
http) it is `avl_session` (`AvelineWeb.SessionCookie.name/1`, the one
place). Encrypted and signed, `SameSite=Lax`, `HttpOnly`, a year long. It
holds:

- `token`: a signed-in browser's session token (32 random bytes). Its
  sha256 is a `sessions` row (`user_id`, `expires_at` a year on,
  `last_seen_at`, `revoked_at`); **the row is the truth**.
- `browser`: a random key minted **fresh at every start** (see "The
  code"): only the newest mail's code redeems in this browser, and a key
  that leaked is worth nothing after the next start.
- `limit_tag`: a random name kept across starts, so the browser's rate
  bucket counts them (not a credential).
- `_csrf_token`.

A session is nobody once revoked, past its year, or **idle for 30 days**
(`SessionRules.state/2`); a live session's `last_seen_at` moves forward at
most once an hour. A sign-in **clears the session** and starts a fresh one
holding only the new token (and a fresh CSRF token, returned in the
answer): whatever the cookie held before is worth nothing after. **Log
out** (`POST /papi/auth/logout`) revokes this browser's row and clears the
session (agent keys are not sessions: Log out everywhere never revokes
one; "Revoke my agent keys" does, docs/agents.md); **Log out everywhere** (`POST /papi/auth/logout-everywhere`, the
account menu) revokes every session of the account. A cookie as it was (a
copy someone kept) is nobody from then on. (Sockets arrive in PR 2:
sign-out will drop that browser's sockets too.)

The daily sweep (`Aveline.Sweeper`) deletes spent sign-ins and those
expired a day, and sessions revoked, expired or idle a month, in bounded
batches.

## Signing in (`/papi/auth/*`)

Every one is a POST through `:papi`, with the page's CSRF token: **a GET
never signs anyone in** (except the dev-only `/dev/login-as`, compiled out
of prod).

- **Start** (`Aveline.SignIn.start/2`): the address is trimmed and
  lower-cased; only its shape is ever refused ("That doesn't look like an
  email address"). Otherwise the answer is `{"ok":true}` whether the
  address has an account, has none, is over its rate limit, or may not
  become an account under SIGNUP: **no enumeration**. Within the caller's
  limits the sign-in's row (link and code) is written **for every address
  alike**, so a code tried next answers the same for an address with an
  account and one without (`Rules.decide_start/3`); only whether a mail
  goes differs: always for an account, within everybody's budget for an
  address that may become one, never for one that may not. The mail is
  posted **off the request**, by a task (`Aveline.Mail.dispatch/2`), so
  the request's time says nothing either.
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
  constant time under a row lock. **Ten wrong codes for one address in an
  hour** (counted in `code_strikes`, so a restart forgets nothing) kill
  every live code for that address; its mailed links still work
  (`Rules.strike_verdict/1`). A code from another browser, one out of
  tries, one killed, one spent and an expired link all answer one
  sentence: "That sign-in link has expired. Ask for a new one."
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
the **browser key** in the encrypted session cookie, minted fresh at every
start, whose hash the token row holds. It gives the same guarantee (only
the browser that asked can redeem the code), and the rotation's job is done by
clearing the session at sign-in and by the `sessions` row being the truth.
There is one colour scheme, dark (decision 15): no cookie, no preference.

## Sign-up mode (`SIGNUP`)

Read at boot (config/runtime.exs; `Aveline.SignIn.SignupMode`). **A
production instance defaults to `closed`**; development defaults to
`open`. A fresh instance's first account is made by its operator:
`Aveline.Release.sign_in_link("you@example.com", create: true)` (below).

| mode | an unknown address | an existing account |
|---|---|---|
| `open` | becomes an account | signs in |
| `invite` | becomes an account **only for a sign-in started from a browser holding a valid workspace invite link** (and the link still valid when the sign-in is spent); otherwise as `closed` | signs in |
| `closed` | gets its row like any other, but no mail; no account is made, invite or not | signs in |

A token minted while open (or holding an invite revoked since) that is
spent after the mode closed cannot make the account ("Sign-up is closed on this instance."; whoever sees that has
proved the address is theirs, so it reveals nothing).

## What a signed-out person reads

The page words itself by the mode and by whether this browser holds an
invite link, **never by the address** (`Ui.SignIn`; docs/client.md). The
start's answer is the same bytes for every address in every mode, so the
page after a submit is too, but for the address the person typed
(`signup_mode_api_test.exs`, `assets/tests/SignInTest.elm`).

| | `open` | `invite` | `closed` |
|---|---|---|---|
| home, the line | Aveline: where a project's people and its agents work together. | This Aveline is private: people join by an owner's invite link. | This Aveline is private: its operator makes the accounts. |
| under the email | New or returning, it's the same: we email you a link and a code. No password. | Sign in with your email: we send a link and a code, no password. | the same as `invite` |
| check your email | We sent a link and a code to <address>. | If <address> has an account here, a link and a code are on their way. | the same as `invite` |
| an invite link's page | You've been invited to <name>. Sign in with your email to join it. | the same as `open` | You've been invited to <name>. Sign in with your account's email to join it. |

With an invite link held, `invite` reads as `open` under the email and
after the submit (a stranger holding it gets a mail and an account);
`closed` does not change. Where a stranger gets no mail, "Check your
email" never says a mail was sent: it says one goes if the address has an
account here, for every address alike. The sign-in box's own words ("Sign
in to Aveline", "Email me a link", "Check your email", "Use a different
email", "Send again", "Type your email address first.", "That doesn't
look like an email address", "The code is six digits.", "That sign-in
link has expired. Ask for a new one.", "Sign-up is closed on this
instance." once a code or link is spent) are the same in every mode.

## Invites

An owner makes a workspace's invite link (`POST
/papi/workspaces/<slug>/invites`): `<instance>/invite/inv_<random>`.
Like v1's, **one link a workspace, for many people**: it works for anyone
who holds it until an owner revokes it, makes a new one (which revokes
the old), or 14 days pass. One shareable link is the simpler shape and
safe because a link only ever makes **members** (never owners), an owner
can revoke it and remove anyone it let in, every join is recorded with
who made the link, and in `SIGNUP=invite` it opens sign-up for no one
who does not hold it. (Single-use per email was weighed and not taken:
it needs mail or a typed address for each invitee, and gains nothing
against a person who forwards their own link.)

- **The token** is shown in the answer that made it, once; only its
  sha256 is kept (`invites.token_hash`). The link's path is never logged
  (`Endpoint.log_level/1`).
- **The link's page** (`/invite/<token>`, `AvelineWeb.Plugs.InviteDoor`)
  says only the workspace's name, and the reader's role there if any
  (`<meta name="invite">`, `GET /papi/invites/<token>`). A wrong, revoked
  or expired token gets the unknown answer, byte for byte, as an address
  that names nothing. The page writes nothing.
- **Joining** is `POST /papi/invites/<token>/accept` with the page's CSRF
  token (a GET never joins anyone), signed in: a member, recorded with who
  made the link; someone already in keeps their role.
- **Signed out**, the page signs in first: it starts the sign-in with the
  link's token (`POST /papi/auth/start {email, invite: <token>}`). That
  start's row keeps only the invite's id (`login_tokens.invite_id`),
  **never its token**: a `next` under `/invite/` is never stored
  (`Rules.stored_next/1`), so no row and no page (the mailed link's
  included) holds the token. In `SIGNUP=invite` the invite is what lets the
  sign-in make the account: bound to this start, from the browser that
  holds the link (and its code to that browser), never to an address
  someone types elsewhere later, and only while the invite is still valid
  when the sign-in is spent.
- **Back to the join page.** When that sign-in finishes in the browser
  that started it (the code, or the mailed link opened there) and the
  invite is still valid, the answer's `next` is `/invite/continue` and the
  new session carries the invite's id (`Rules.carry_invite/2`). The
  join page at `/invite/continue` (and `GET /papi/invites/continue`) is
  that invite's, by no token; Join is `POST /papi/invites/continue/accept`
  with forgery protection, and it drops the carried id. Another browser
  that opens the mailed link is signed in but carries nothing (`next` is
  `/`). An invite revoked or expired meanwhile, and a browser carrying
  none, get the unknown answer. The request logs still filter `invite`
  and `next` (a client may send either).

## No mail: the operator's link

An instance with no `POSTMARK_TOKEN` sends no mail (`Aveline.Mail.Off`;
the start still answers the same, and the log says the mail was not
sent). Its operator prints a one-time link instead:

    bin/aveline rpc 'Aveline.Release.sign_in_link("you@example.com", write: true)'
    bin/aveline rpc 'Aveline.Release.sign_in_link("you@example.com", create: true, write: true)'
    mix aveline.sign_in_link you@example.com [--create] --write   # from a checkout

(Without `write: true` / `--write` each only says what it would do.)

The link is a token like a mailed one (15 minutes, single use, spent by
the page's POST) with no code and no browser, and **no rate limit applies
to it** (it is the operator's, at the machine): whichever browser opens it
and presses Log in is signed in. It makes the account only if SIGNUP
allows, or with `create: true` (how the first account of a closed
instance is made).

## Rate limits

A start reserves **the caller's buckets** (all or none). Over any of them,
nothing is written and nothing is mailed, for every address alike, so a
refusal says nothing about who exists:

| bucket | default | counts |
|---|---|---|
| `start:browser:<limiter tag>` | 10 an hour | starts from this browser |
| `start:address:<email>` | 30 an hour | starts for this address, from anywhere |
| `start:source:<key>` | 20 an hour | starts from this client IP (only with `CLIENT_IP_HEADER`) |

and **everybody's bucket**, asked only for the mail to an address with
**no account** (a would-be account's first mail):

| bucket | default | counts |
|---|---|---|
| `start:global` | 200 a day | mail to strangers: it caps the mail spent on them |

An address with an account never touches everybody's bucket, so spending
it (200 starts to made-up addresses) locks nobody out; over it, a
stranger's row is still written and only its mail is skipped. An address
someone exhausts keeps every code and link it was already mailed (a limit
only stops new starts), and the operator's printed link has no limit.

**A browser that has signed in to the account before is exempt from the
address's bucket** (its own browser bucket still applies), so a stranger
spending the address's 30 an hour cannot lock the account's own browsers
out of new mail. At every sign-in the browser keeps a tag for the account
in a cookie, `avl_known` (`__Host-avl_known` where cookies are Secure;
host-only, HttpOnly, SameSite=Lax, a year, up to five accounts, kept
across log-outs): an HMAC of the account's id under the instance's
secret, so nobody can make one for an account they have not signed in to.
It is not a credential: it signs nobody in and only skips that one
bucket. A start from it for the same account is answered exactly as any
other.

Beside the mail:

| limit | default | store |
|---|---|---|
| wrong codes per address | 10 an hour, then its live codes die | Postgres (`code_strikes`) |
| workspaces made per account | 5 an hour | this node's memory |
| workspaces per account | 20 | Postgres (counted under a row lock) |

(`config :aveline, :sign_in_mail_budget`; `Aveline.Limiter`, arithmetic in
`Aveline.Limiter.Rules`.) The buckets in memory are best effort: per
node, emptied by a restart (ermwut counts its global bucket in Postgres
for a cluster; an instance is one node).

`source` is a per-boot HMAC of the client IP read from the header named by
`CLIENT_IP_HEADER` (`AvelineWeb.ClientSource`). **None is named by
default**: trusting a header means believing whoever set it, and a
visitor can send any header they like, so name one only when a proxy in
front always sets it and drops a visitor's own copy (on Fly:
`CLIENT_IP_HEADER=fly-client-ip`). Without one the bucket is left out. No
raw IP is stored or logged. A refusal logs only the policy ("sign-in mail:
address limited"). The limiter not answering fails open. None of this is
a security control on its own: a token is still hashed, single use,
fifteen minutes and five tries.

## HTTPS

Where the instance's address is https (`PHX_SCHEME`, default `https`), every
request is HTTPS only, with HSTS (`AvelineWeb.Plugs.ForceSSL`, `Plug.SSL`
behind the proxy: `x-forwarded-proto`). An instance served over plain http
(docker compose on localhost: `PHX_SCHEME=http`) has neither.

## Mail

`Aveline.Mail.sign_in/4` builds the one mail ("Sign in to Aveline", the
link, the code spaced "482 913", "Both work for 15 minutes");
`Aveline.Mail.dispatch/2` hands it to a supervised task, off the request;
`Aveline.Mail.deliver/2` posts it through `Aveline.Mailer` and never
raises: a failure is logged with neither the address nor the token. Production:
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
