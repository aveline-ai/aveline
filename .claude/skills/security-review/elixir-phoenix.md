# Elixir, Phoenix, Ecto, Elm: what to check and what is already safe

Read the section for what the diff touches. Each point says what the framework
does for you, so you do not flag it, and what it leaves to the code. This is
general stack knowledge, a reference file of the `security-review` skill; what
this repo decided on each subject is in `docs/identity.md`, `docs/api.md` and
`AGENTS.md`, and those win.

## Router pipelines and CSRF

- `Plug.CSRFProtection` (`protect_from_forgery` in a Phoenix router) checks a
  token from the `_csrf_token` param or the `x-csrf-token` header against the
  session. GET is not protected, on the rule that GET changes nothing. It
  also refuses non-XHR GET requests for JavaScript, so a page cannot pull your
  generated JS into a cross-site `<script>`.
- Its docs recommend the protection whenever a session is used, even for JSON.
  Why it matters: generated endpoints usually parse `:urlencoded`,
  `:multipart` and `:json` bodies for every route, so a cross-site HTML form
  can deliver params to an action meant for a JSON client.
- Finding when all hold: the route changes state, the identity comes from a
  cookie, the pipeline has no CSRF check, and the session cookie is not
  `same_site: "Lax"` or `"Strict"`. With Lax, mention that sites on the same
  registrable domain (a sibling subdomain) are not cross-site, and that
  state-changing GET routes are covered by neither defence.
- Not a finding: a pipeline that authenticates only by an `Authorization`
  header or a token in the body, with no cookie identity; the browser does
  not attach those by itself.

## Sessions and cookies

- `Plug.Session.COOKIE` signs the cookie with a key from `secret_key_base`
  and `:signing_salt`; it also encrypts only when `:encryption_salt` is set.
  A signed-only session can be read by the client. Flag secrets or private
  data put into it.
- `put_resp_cookie/4`: `http_only` defaults to true; `secure` defaults to
  true only when the connection is HTTPS (behind a proxy that terminates TLS,
  check it is set explicitly); `same_site` is omitted unless given. Signed or
  encrypted cookies last one day unless `max_age` is set.
- The cookie is the whole session. Deleting it logs out that browser; a
  copied cookie stays valid until it expires unless the app also checks a
  server-side value (a per-account stamp or version). A diff that adds
  "log out everywhere" or reacts to a stolen account needs that server-side
  check, and should disconnect live sockets (see Channels).
- When the identity in the session changes (sign-in, privilege change), call
  `configure_session(conn, renew: true)` (or clear the session) and
  `Plug.CSRFProtection.delete_csrf_token/0`, which Plug's docs recommend after
  sign-in against CSRF-token fixation.
- A secret in `config/*.exs` that is not `runtime.exs` reading the
  environment ends up in the repo. `secret_key_base`, signing salts used as
  keys, mail and API keys belong in the runtime environment.

## Tokens

- `Phoenix.Token.sign/4` signs but does not encrypt: anyone holding the token
  can decode the payload. Put an id in it, never a secret or an email the
  holder should not see. `encrypt/4` and `decrypt/4` hide the contents.
- `verify/4` takes `:max_age` in seconds; if omitted it uses the age set at
  signing, one day by default. A token for a sensitive action (sign-in link,
  email change) wants a short age and single use, which needs a stored row:
  a signed token alone can be replayed until it expires.
- Use distinct salts or namespaces per purpose so a token minted for one
  door is not accepted at another.

## Sockets and channels

- `check_origin` (endpoint or `socket/3`) defaults to true: when an `Origin`
  header is present it must match the configured host; a list or MFA is fine.
  `check_csrf` (default true) applies only to a session loaded through
  `connect_info: [session: ...]`, which then needs `_csrf_token` as a connect
  param. Phoenix raises if both are off. `check_origin: false` is cross-site
  WebSocket hijacking when identity comes from the cookie session without the
  CSRF check; a socket that authenticates only by a token param is not exposed
  that way.
- `connect/3` returns `:error` or `{:error, reason}` to refuse. Verify a
  `Phoenix.Token` there with an explicit `max_age` and assign only the id.
- `id/1` names a user's sockets so the server can broadcast `"disconnect"`
  to that id on sign-out or ban. A diff that adds sign-out or bans without
  it leaves live sockets connected.
- A route like `channel "room:*"` lets a socket ask for any room. `join/3`
  must authorize that specific topic for that socket's identity and refuse
  with `{:error, %{reason: ...}}`. A topic name is attacker input.
- `handle_in/3` runs with no authorization of its own beyond the join. Each
  event that acts on a resource checks the caller may, and validates the
  payload's shape and size. Ids in the payload are IDOR candidates just like
  URL ids.
- Broadcasts go to every subscriber of the topic. Per-viewer secrets must be
  filtered per subscriber (`intercept` and `handle_out/3`) or pushed to one
  socket, never broadcast and hidden by the client.

## Ecto and raw SQL

- Query syntax binds pinned values (`^x`) as parameters: not a finding.
- `fragment("lower(?)", ^x)` binds `x` as a parameter. Interpolating into the
  fragment string itself raises a compile error, so that form cannot ship.
- `Ecto.Adapters.SQL.query/4` takes a SQL string and a params list
  (`$1`, `$2` on PostgreSQL). Any `#{...}` in that string built from input
  is SQL injection. The same holds for `Repo.query/3`.
- `identifier/1` and `constant/1` put values into the query text with Ecto's
  quoting. They are not an injection hole by themselves, but input choosing a
  column or table lets the caller read or sort by fields you never meant to
  expose. Allowlist: `%{"name" => :name, "date" => :inserted_at}`.
- `field/2` accepts strings and bypasses the schema mapping; a string from
  input there is the same identifier problem.

## Responses, headers, redirects

- `put_resp_header/3` raises `Plug.Conn.InvalidHeaderError` on `\r` or `\n`
  in a value, so classic response splitting is blocked. Still flag a header
  name chosen by input, and a `content-type` chosen by input.
- `send_download/3` URI-encodes the filename by default; `encode: false` with
  an input filename is header trouble.
- `put_secure_browser_headers/2` sets `x-content-type-options: nosniff`, a
  `referrer-policy`, a CSP limited to `frame-ancestors` and `base-uri`, and
  `x-permitted-cross-domain-policies`. It runs only in pipelines that call it.
  A file served by `Plug.Static` in the endpoint is answered before the
  router, so router pipeline headers never reach it.
- `redirect(conn, to: path)` raises unless `path` starts with a single `/`
  and has no unsafe characters, so `//evil.example` is refused. `external:`
  takes any URL: input there is an open redirect unless checked against an
  allowlist of hosts.

## Uploads

- `Plug.Parsers` limits body size (8 MB by default, per parser `:length`);
  multipart files stream to a temp directory. The `%Plug.Upload{}` filename
  and content type come from the client.
- Sniff the first bytes and map them to an allowed format; reject anything
  else, including SVG and HTML, which execute script when served inline.
- Generate the stored name. A client filename in a path is traversal; a
  client filename echoed in a header or page is injection.
- Serve stored files with the sniffed content type and `nosniff`, ideally
  from a separate origin or with `content-disposition: attachment` for
  anything not an image you decoded. Check who may read each file (an upload
  id is an IDOR candidate).

## Outbound HTTP with Req

- If input picks the URL, it picks the target. Base URLs are not a security
  boundary: an absolute URL in the request overrides `base_url`.
- Req follows redirects by default (up to 10). Credentials are sent on a
  redirect only to the same host, scheme and port unless `redirect_trusted:
  true`. For any input-influenced fetch, pass `redirect: false` or check each
  hop.
- Blocking private ranges by string match fails on alternative spellings
  (decimal or hex IPs, IPv6, DNS that changes between check and request).
  Prefer a fixed host list; if a general fetch is truly needed, resolve,
  check the resolved address, and connect to that address.
- Set timeouts and a response size cap on anything input can point at.

## BEAM specifics

- Atoms are never collected; the table holds about a million by default and
  the node crashes when it is full. On input, flag `String.to_atom/1`,
  `List.to_atom/1`, `:erlang.binary_to_atom`, `Module.concat/1,2`,
  interpolated atom literals, and JSON decoding with `keys: :atoms` (Jason).
  Safe: a lookup map, `String.to_existing_atom/1`, `keys: :atoms!`,
  `Module.safe_concat/1,2`.
- `:erlang.binary_to_term/1` on input can create atoms and executable terms;
  the `[:safe]` option does not stop functions. Use
  `Plug.Crypto.non_executable_binary_to_term(bin, [:safe])`, and still sign
  or encrypt anything that came back from a client, because `{m, f, a}`
  tuples can still be smuggled in and executed by careless code.
- Compare secrets (tokens, codes, signatures, API keys) with
  `Plug.Crypto.secure_compare/2` or `:crypto.hash_equals/2` (OTP 25+, equal
  sizes), not `==` or a pattern match, which stop at the first differing byte.
  A six-digit code is better protected by a rate limit and attempt cap than
  by constant-time comparison; check both.
- Never pass input to `Code.eval_string/3`, `Code.eval_quoted/3`, EEx
  `eval_string`, `:os.cmd/1`, `System.shell/2`, or as the command of
  `System.cmd/3`. Arguments to `System.cmd/3` are passed without a shell, but
  a leading `-` can still be read as an option by the called program.

## Elm and browser code

- Elm view text (`Html.text`) is escaped.
- `elm/virtual-dom` renames the property keys `innerHTML`, `outerHTML` and
  `formAction` to `data-*`, renames attributes starting with `on` and
  `formAction`, replaces `script` tags with `p`, and blanks `javascript:` and
  `data:text/html` values. So `Html.Attributes.property "innerHTML"` and a
  `javascript:` href are blocked by the runtime. 1.0.6 adds `__proto__`,
  namespaced `script` tags and leading control characters; check the version
  in `assets/elm.json` (an indirect dependency; 1.0.5 when this was written,
  so those three additions are not there).
- What remains: ports that hand strings to JS which writes HTML or URLs;
  custom elements and plain JS files; packages that render HTML from text
  (markdown renderers: check their sanitize option); `Browser.Navigation.load`
  with an input URL (open redirect); and links to user-supplied `http:`
  hosts (phishing, not XSS).
- Data embedded in the server-rendered HTML shell (meta tags, inline JSON)
  must be escaped for that context; a `</script>` in inline JSON ends the
  script. Prefer fetching the data as JSON.
- Anything in the client is visible and editable by the user: an `isAdmin`
  flag in the client hides a button, it does not protect a door.

## Dependencies

- A new hex package runs code at compile time on every machine that builds
  the project. Check who publishes it, whether it is maintained, and whether
  the version is pinned in `mix.lock`. A git dependency should be pinned to a
  commit, not a branch.
- Retired or vulnerable packages: `bin/check --all` runs the audits this
  repo has (`mix hex.audit`, `npm audit` of what ships); do not add, fetch or
  install another for a review.
- Same for the client: a new npm or Elm package, and any change to how
  bundles are built or loaded.
