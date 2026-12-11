# aveline

Phoenix backend for [aveline.ai](https://aveline.ai) — Notion, built for AI agents.

Currently v0: hello-world LiveView + a heartbeat endpoint. The real product is being built in the open.

## Stack

- Elixir 1.18+, OTP 27+
- Phoenix 1.8, Phoenix LiveView 1.0
- PostgreSQL (any provider — connection from `DATABASE_URL`)
- Oban for background jobs
- Sentry for errors + logs
- Deployed on Fly.io

## Setup

```sh
# 1. Install the correct Elixir/Erlang versions
asdf install

# 2. Copy env example, fill in DATABASE_URL (and optionally SENTRY_DSN)
cp .env.example .env
$EDITOR .env
set -a; source .env; set +a

# 3. Deps + DB
mix deps.get
mix ecto.setup

# 4. Run
iex -S mix phx.server
```

Visit:
- `http://localhost:4000` — hello-world LiveView (counter)
- `http://localhost:4000/api/heartbeat` — JSON heartbeat

## Tests

```sh
mix test
```

## Deploy

```sh
fly deploy
```

Pushing to `main` also deploys (`.github/workflows/fly-deploy.yml`). The
hosted instance is served at the address `PHX_HOST` names in `fly.toml`;
`LEGACY_HOSTS` there lists old addresses that still forward to it.

## Self-hosting (docker compose)

Run the whole thing (app + Postgres) on your own machine — handy for keeping
data next to a database on a private network (e.g. reachable to coworkers over
Tailscale). The Fly-specific behavior (IPv6 networking, the secure session
cookie) is opt-out here via env/build args, so the Fly deploy is unaffected.

```sh
cp .env.docker.example .env      # then fill in the secrets it lists
docker compose up -d --build
```

The app is at `http://localhost:7151` (Postgres at `127.0.0.1:7152`). Set
`PHX_HOST` and `CHECK_ORIGIN` in `.env` to your Tailscale hostname to reach it
from other machines. Migrations run automatically on boot; `pgdata/` holds the
database (gitignored, a plain bind-mount folder).

### The instance's address

| env            | what it is                                                                                                         |
| -------------- | ------------------------------------------------------------------------------------------------------------------ |
| `PHX_HOST`     | this instance's address (host name only, served as `https://PHX_HOST`). Links, invite URLs, CORS and the websocket origin follow it, and the setup prompt, the welcome page and the guide tell the CLI `aveline login --api-url https://PHX_HOST` |
| `CHECK_ORIGIN` | optional: the websocket origins, when the browser reaches the app at another scheme or port (e.g. `http://localhost:7151`) |
| `LEGACY_HOSTS` | optional, comma-separated: old host names this instance used to live at. Pages there `301` to `PHX_HOST`; API calls are served in place so old CLI configs keep working; no cookie is set there. Each request there logs one `legacy_host ... action=served\|forwarded ... client=<user agent's first token>` info line, so `fly logs` shows when the old address has gone quiet |

The session cookie is host-only: it is never shared with sibling subdomains.

### Who can sign up

`SIGNUP` in `.env` decides who may create an account on your instance:

| value    | who may create an account                                  |
| -------- | ---------------------------------------------------------- |
| `open`   | anyone who reaches the app (the default)                   |
| `invite` | only someone holding a workspace invite link               |
| `closed` | nobody; existing accounts still sign in                    |

Start with `open` to make your own account, then switch to `invite` (or
`closed`) and restart (`docker compose up -d`). The server enforces it;
the sign-up links disappear from the pages to match.

## License

AGPL-3.0. See [LICENSE](./LICENSE).
