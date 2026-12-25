# The owner's decisions

The decisions the owner made for Aveline v2 (2026-12-11), copied from the
builders' brief with their numbers unchanged: code, tests and docs cite
them by number ("decision 12"). They are final; a new decision gets the
next number, and one that reverses another says so. A note in italics
says where the work has since moved on from what a decision describes.

1. **People sign in by email** (a mailed link and the same sign-in as a
   six-digit code), exactly as ermwut does (its docs/identity.md and its
   AGENTS.md, "Sign-in is the security surface": every rule there kept;
   here, docs/identity.md). **Only agents have keys**: there is no
   personal API key in v2. An instance with no mail configured gets an
   operator command that prints a one-time sign-in link.
2. One instance per person; **many workspaces** per instance; a workspace
   is one project with its own chat, cards, releases, docs, tags, views,
   queries and agents. Roles are per workspace: `owner` or `member`. The
   creator of a workspace is its owner. **An owner can promote a member
   to owner in the page** (and demote; never the last owner). Invites
   make members.
3. Docs are the Workshop's Markdown docs. No comments on docs. No blocks.
4. Charts: saved Postgres queries against databases a workspace connects
   through read-only logins (stored encrypted). The instance's own
   database is never queryable. No MySQL, Redshift or DuckDB.
5. The `aveline` Go CLI will be the one CLI (it learns the Workshop's
   verbs in a later stage). Until then the agent API keeps the Workshop's
   wire shape so the Workshop's bash script can drive it with
   `WORKSHOP_URL` and `WORKSHOP_API_PATH=/api/workspaces/<slug>`.
   *Since done: the CLI 1.x (aveline-ai/cli, branch `v2`) has every verb,
   and sessions use it (docs/agents.md).*
6. **No Telegram** (not wanted). Skills come later. *Since done: a
   workspace's skills are its repository's `.claude/skills` (docs/api.md,
   "Skills").*
7. **Elixir and Elm only. No Gleam in v2** (a second language is not
   worth it when the Workshop's logic is already tested Elixir). Keep the
   discipline Gleam enforced, in Elixir: decisions live in PURE modules
   (data in, data out; no Repo, no HTTP, no clock or randomness except
   passed in) that say so in their moduledoc, and a guard test fails if a
   module marked pure references `Repo`, `Req`, `Ecto.Query`, `System.`
   or `DateTime.utc_now`. IO lives in stores and web modules. The card
   state machine is a pure Elixir module tested exhaustively: every state
   against every action. v1's Gleam is deleted; where ermwut's sign-in or
   oskol's conventions are in Gleam, the rule is translated to pure
   Elixir with its tests.
8. v2 starts on an **empty database**; one fresh schema; no migration
   path from v1. A v1 user's docs are converted in much later.
9. No LiveView anywhere. No dual v1/v2 code paths. The simplest build
   that does the ask.
10. **The owner reviews the whole thing locally and ships it all
    together.** Nothing is deployed until he says. So v2 is built on the
    branch `v2` of aveline-ai/aveline (created from `main`); every PR
    targets `v2`; `main` and `v1` are not touched; pushing to `v2`
    deploys nothing (the deploy workflow fires only for `v1`, and its
    file is deleted on `v2`). *Since done: the owner shipped the first
    instance at d29e991 (docs/deploy.md); the first migration is frozen.*
11. Workspace slugs are immutable. Addresses: pages `/w/<slug>`, people's
    API `/papi/workspaces/<slug>/...`, agents' API
    `/api/workspaces/<slug>/agent/...`.
12. **Traceability is a core value** (the owner: "I like knowing human vs
    bot for traceability, traceability in general was a great part of
    aveline"). Because people sign in by email and only agents hold keys,
    every write is known to be a person in a browser or an agent with a
    key. Record it and SHOW it: every doc version, message, card answer,
    release, tag, view, query and connection change carries who (a person,
    or which agent and the person it works for), human or agent, when,
    and for docs and queries the required why. Never let a write lose its
    actor; keep the Workshop's `role_at_write` (the actor's role at that
    moment). History pages show it plainly.
13. **Style: functional Elixir** (the owner: "a very functional style,
    pure functions as much as possible, tests for everything, pass around
    data, it should be elixir code that feels like practical haskell and
    gleam in its spirit"). Concretely:
    - Functional core, thin shell: a door is `parse (pure) -> load (IO) ->
      decide (pure) -> write (IO) -> render (pure)`. The decide step takes
      plain data and returns a tagged result describing what should
      happen; it never does it.
    - Data as structs and tagged tuples used like sum types (`{:ok, x} |
      {:error, reason}`, reasons atoms or tagged tuples, never free
      strings; states atoms in a closed set), `@type`/`@spec` on every
      public function, `@enforce_keys` on structs. Illegal states
      unrepresentable where a struct's shape can do it; parse at the edge
      into a typed value and trust it inside (parse, do not validate
      twice).
    - Pattern matching in function heads with exhaustive clauses; no
      catch-all clause that hides a missed case in a decision module (a
      missing case should crash in a test). `with` for happy paths; no
      exceptions for product behaviour (a failure that is product
      behaviour is a value the handler turns into the person's sentence;
      anything else raises and is a 500).
    - No hidden inputs: the clock, randomness, config and the current
      actor are arguments. No process dictionary, no
      `Application.get_env` inside pure modules, no module attributes used
      as mutable config.
    - Small modules named for what they decide. Pipelines over nesting.
      No macros or metaprogramming beyond what Phoenix and Ecto require.
      Processes (GenServers) only for real runtime concerns (limits,
      slots, presence), never to hold product state.
    - Tests for everything: every pure function has unit tests
      (table-driven where there is a state space; every state x action
      enumerated for state machines); every door has its row in the door
      matrix; a rule comes from what the product should do, not from the
      code.
14. **Layout** (final after the owner saw the chat; this REVERSES an
    earlier sidebar decision): **no global sidebar.** Inside a workspace
    there is ONE top bar and no other chrome: the workspace switcher on
    the left, then every section side by side as equal top-level entries
    (**Chat**: never "Inbox"; Releases; Docs; Queries; Team, as each
    ships), then the bell and the account on the right. There is NO
    Connect agent control in the bar: agent keys live in a workspace
    **Settings** page (`/w/<slug>/settings`, reached from the account
    menu), a simple list of titled panels that later work adds to
    (Agents, Account, then Members/invites, Connections...). Releases is
    its own entry, never paired visually with Chat. Each section owns the
    full width below the bar and lays itself out (the chat keeps its own
    thread list on the left; other sections must not casually add a
    second left rail: "ugly stacked sidebars" is the thing to avoid).
    Under 768px (*under 1024px since decision 17*) the bar is slim (menu
    button, workspace name, bell) and
    the menu button opens a drawer listing the sections, Settings and the
    account. (*Since: the slim bar holds the switcher itself and a button
    for each of up to two other workspaces opened on the device;
    docs/client.md, "The phone's bar: the other workspaces".*) Sections stay data-driven in the one `Workspace.Sections`
    list. Aveline v1's look (dense, quiet, dark) is the reference for
    feel only, not layout.
15. **Dark only, and Chat is home** (the owner: "just do dark mode only
    like aveline, keep it easier to code"; "the home is now the chat").
    ONE colour scheme: dark, in Aveline v1's palette (its background,
    surface, border, text and accent values are v2's semantic tokens). No
    light theme, no scheme toggle, no `Scheme` module, no scheme cookie,
    no `light-dark()`, no `data-theme`. Colours still go only through the
    semantic tokens (one set), and the design-token test checks contrast
    for that one set. Inside a workspace there is no Home section:
    `/w/<slug>` opens the Chat. Wherever older text says "light and
    dark", read "dark".
16. **One layout for every section** (the owner: "reuse the same
    structure so the page is familiar ... the bar becomes the chat or the
    releases or the doc names ... and the center becomes the content").
    Every section uses the same shared two-pane frame: a list rail of the
    section's items (threads; releases; doc names with their views and
    tags; queries) and the content pane beside it; under 1024px one pane
    at a time with a back arrow, as the chat does. The frame is one
    shared Elm piece; a new section uses it rather than inventing a
    layout.
17. **Two top bars, no third** (the owner, on six sections not fitting
    the row at tablet widths: "can switch to dropdown as it would be on
    mobile"; the owner uses a desktop and a phone). The top bar with its
    row of sections is drawn from 1024px, where a section's rail and its
    content are side by side and all six sections always fit whatever
    the workspace and the reader are called. Under 1024px, at every
    width, it is the phone's slim bar and drawer. There is no "More"
    menu and no rule choosing which sections fit: a section that would
    not fit at 1024 is a reason to decide again, not to keep that code.
    Only the bar changes at 768 to 1023: the frame under it was already
    one pane at a time there.
18. **People have photos, small, as rounded squares** (the owner, on
    drawings of two sizes: "Small, as today"). In the chat a person's
    picture is 24px, beside their name; with no photo it is their
    initial on a colour of their own, fixed by their account. People are
    rounded squares and an agent is the round amber mark, everywhere.
    One photo for an account, the same in every workspace, seen only by
    the people of the workspaces its person is in; its bytes live in the
    bucket where an instance has one.
