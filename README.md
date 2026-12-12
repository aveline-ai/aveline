# aveline

Aveline is a self-hosted place where a project's people and its agents
work together: workspaces, each with its people (owners and members), its
agents, a chat with approval cards that gate deploys, releases, Markdown
docs, views and saved queries.

## Versions

- **v1** is the current self-hosted Aveline: what runs at
  charlie.aveline.ai today. It is maintained on the
  [`v1` branch](https://github.com/aveline-ai/aveline/tree/v1) (fixes only)
  and tagged [`v1.0.0`](https://github.com/aveline-ai/aveline/releases/tag/v1.0.0).
  The hosted instance deploys only from the `v1` branch.
- **v2** is in development on the
  [`v2` branch](https://github.com/aveline-ai/aveline/tree/v2), in pull
  requests into it. It is a rewrite that brings the Workshop's chat,
  cards and releases into Aveline. It is not ready to run: today it has
  sign-in by email, sessions and workspaces (the skeleton); pushing to
  `v2` deploys nothing.
- **Staying on v1:** build and deploy from the `v1` branch
  (`git clone -b v1 https://github.com/aveline-ai/aveline.git`) or the
  `v1.0.0` tag.
- **Moving to v2:** a migration guide will ship with v2; the plan so far
  is in [MIGRATING.md](./MIGRATING.md).

## Developing v2

Elixir and Erlang as in `.tool-versions`, Node 22, Postgres.

```bash
mix setup
AVELINE_DEV_DATABASE=aveline_v2_dev mix ecto.setup
PORT=4780 mix phx.server        # http://localhost:4780; mail at /dev/mailbox
bin/check                       # every suite
```

[AGENTS.md](./AGENTS.md) holds the rules and commands; `docs/` the rest.

## Self-hosting v2 (when it is ready)

`docker compose up -d --build` with a `.env` from `.env.docker.example`.
A production instance starts with `SIGNUP=closed`, so nobody can make an
account until you say so: make your own first account with a one-time
link the operator prints (this is also how anyone signs in when no mail
is configured):

```bash
docker compose exec app bin/aveline rpc 'Aveline.Release.sign_in_link("you@example.com", create: true, write: true)'
```

Open it, press Log in, and set `SIGNUP=open` only if strangers should be
able to make accounts.

## License

See [LICENSE](./LICENSE).
