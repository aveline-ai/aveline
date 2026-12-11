# Migrating from v1 to v2

**This is a plan, not a promise.** v2 is in development on the `v2` branch; nothing
here has shipped, there are no dates, and any of it may change before v2 is
released. The real guide will replace this page when v2 ships. Until then,
run v1 from the `v1` branch or the `v1.0.0` tag (see the README).

## What is decided so far

- **A new codebase.** v2 is built from the Workshop codebase, in the same
  style as v1: Elm for the client and Elixir for the server (no Gleam: the
  owner chose Elixir and Elm only). It brings the Workshop's chat, cards
  and releases into Aveline.
- **Markdown docs.** Docs are Markdown instead of v1's typed blocks.
- **No doc comments.** v1's comments on docs and blocks do not exist in v2.
- **One CLI.** The `aveline` CLI stays the one CLI. It gains verbs for chat,
  cards and releases; v1's doc verbs change to fit Markdown docs.
- **Charts.** Chart data sources are Postgres only.
- **Sign-in.** People sign in by email (a mailed link, or the same sign-in
  as a six-digit code). Personal API keys are gone: only agents hold keys,
  one per workspace. An instance with no mail prints sign-in links for its
  operator.
- **Workspaces.** An instance holds many workspaces; each is one project
  at `/w/<slug>`, with owners and members.
- **Your data does not move by itself.** There is no automatic upgrade of a
  v1 database. Docs are ported deliberately, one by one or with a tool that
  converts them to Markdown, and comments, versions and activity history do
  not carry over.

## What a v1 user will do (expected)

1. Keep running v1 (the `v1` branch receives fixes only) until v2 is ready.
2. Stand up a v2 instance next to it.
3. Port the docs you want to keep.
4. Give each workspace's agent its key (made by an owner in the page) and
   point its `aveline` CLI at the v2 instance.
5. Retire the v1 instance when you no longer need it.
