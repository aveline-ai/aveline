defmodule Aveline.Repo.Migrations.CreateAveline do
  @moduledoc """
  Aveline v2's one schema (the v2 brief, "Data model"). Until the owner
  ships v2 this file is edited in place by every v2 pull request, never
  followed by a second migration: a later PR adds its tables to `up/0` in
  the section that names it.

  Global tables (PR 1): users, login_tokens, code_strikes, sessions,
  workspaces, memberships; with the memberships (PR 7), the scoped
  invites and membership_events. Workspace-scoped (PR 2, the chat): agents,
  threads, messages, files, reads, aside_tags, reactions, pins, presence,
  releases, forms, grids; (PR 5, builders) agent_prefs, agent_requests,
  agent_events, agent_event_reads; (PR 4, docs): docs, doc_tags, doc_views,
  doc_mentions, doc_events; (PR 6) connections, queries. Every table a later PR adds inside a workspace carries
  `workspace_id NOT NULL` and `UNIQUE (workspace_id, id)`, and its
  children reference it by composite key.
  """
  use Ecto.Migration

  def up do
    execute("CREATE EXTENSION IF NOT EXISTS citext")

    # ---------- Accounts and signing in (docs/identity.md) ----------

    create table(:users, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :citext, null: false
      # Given at the first sign-in (Aveline.Accounts.UsernameRules), so null
      # only inside that sign-in's own transaction.
      add :username, :citext
      add :last_login_at, :utc_datetime_usec
      timestamps(updated_at: false)
    end

    create unique_index(:users, [:email])
    create unique_index(:users, [:username])

    # A sign-in in flight: a link's token and a six-digit code, both sha256,
    # tied to the browser that asked (browser_hash: the sha256 of the
    # random key that browser's session holds; null for the operator's
    # printed link, which has no code to type).
    create table(:login_tokens, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :email, :citext, null: false
      add :token_hash, :binary, null: false
      add :code_hash, :binary
      add :browser_hash, :binary
      add :next, :text
      # The operator's `--create`: this sign-in may make the account
      # whatever SIGNUP says.
      add :may_create, :boolean, null: false, default: false
      # The invite the asking browser held (SIGNUP=invite): a new account
      # may be made only while that invite is still valid at redemption.
      add :invite_id, :binary_id
      add :expires_at, :utc_datetime_usec, null: false
      add :consumed_at, :utc_datetime_usec
      add :attempts, :integer, null: false, default: 0
      timestamps(updated_at: false)
    end

    create unique_index(:login_tokens, [:token_hash])
    create index(:login_tokens, [:email, :browser_hash])

    # Wrong codes per address, in a fixed hour from the first (survives a
    # restart): the tenth kills every live code for that address
    # (`Aveline.SignIn.Rules.strike_verdict/1`); its mailed links still work.
    create table(:code_strikes, primary_key: false) do
      add :email, :citext, primary_key: true
      add :window_start, :utc_datetime_usec, null: false
      add :count, :integer, null: false
    end

    # A signed-in browser. The cookie holds a random token; this row is the
    # truth: sign-out revokes it, and a revoked or expired row is nobody.
    create table(:sessions, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :expires_at, :utc_datetime_usec, null: false
      add :revoked_at, :utc_datetime_usec
      # Moved forward at most once an hour; a session unused for 30 days is
      # nobody (`Aveline.Accounts.SessionRules`).
      add :last_seen_at, :utc_datetime_usec, null: false
      timestamps(updated_at: false)
    end

    create unique_index(:sessions, [:token_hash])
    create index(:sessions, [:user_id])

    # ---------- Workspaces (docs/api.md) ----------

    create table(:workspaces, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :slug, :citext, null: false
      add :name, :text, null: false
      add :created_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :deleted_at, :utc_datetime_usec
      timestamps()
    end

    create unique_index(:workspaces, [:slug])

    # A slug is an address: once given it never changes.
    execute("""
    CREATE FUNCTION workspaces_slug_immutable() RETURNS trigger AS $$
    BEGIN
      IF NEW.slug IS DISTINCT FROM OLD.slug THEN
        RAISE EXCEPTION 'a workspace slug never changes' USING ERRCODE = 'check_violation';
      END IF;
      RETURN NEW;
    END
    $$ LANGUAGE plpgsql
    """)

    execute("""
    CREATE TRIGGER workspaces_slug_immutable BEFORE UPDATE ON workspaces
    FOR EACH ROW EXECUTE FUNCTION workspaces_slug_immutable()
    """)

    create table(:memberships, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all),
        primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :role, :text, null: false
      # Who made the invite this person joined by (null for a workspace's
      # maker, or an invite's maker since gone). Joined: inserted_at.
      add :invited_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      timestamps()
    end

    create constraint(:memberships, :memberships_role, check: "role IN ('owner', 'member')")
    create index(:memberships, [:user_id])

    # An invite link (docs/identity.md, "Invites"): its token's sha256 only,
    # one active per workspace (making a new one revokes the old), 14 days,
    # usable by anyone holding it until then; joining makes a member.
    create table(:invites, primary_key: false) do
      add :id, :binary_id, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :token_hash, :binary, null: false
      add :created_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :expires_at, :utc_datetime_usec, null: false
      add :revoked_at, :utc_datetime_usec
      add :revoked_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      timestamps(updated_at: false)
    end

    create unique_index(:invites, [:token_hash])
    create unique_index(:invites, [:workspace_id, :id])
    create unique_index(:invites, [:workspace_id], where: "revoked_at IS NULL", name: :invites_one_active)

    # Every change of who holds a role here, and who made it
    # (traceability): joined, left, removed, promoted, demoted.
    create table(:membership_events) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :actor_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :kind, :text, null: false
      add :from_role, :text
      add :to_role, :text
      timestamps(updated_at: false)
    end

    create unique_index(:membership_events, [:workspace_id, :id])

    create constraint(:membership_events, :membership_events_kind,
             check: "kind IN ('joined', 'left', 'removed', 'promoted', 'demoted')"
           )

    # ---------- Workspace-scoped tables: PR 2 onward ----------
    #
    # Every one: `workspace_id NOT NULL` (the workspace goes, its rows go)
    # and a key that holds `workspace_id` (`UNIQUE (workspace_id, id)` for
    # a table with an id, the primary key for one without), and every
    # child names its parent by the composite key `(workspace_id,
    # parent_id)`, so a row that points into another workspace cannot
    # exist (test/aveline/schema_test.exs). Chat ids are bigserial: the
    # wire and the client's decoders read numbers.

    # ---------- The chat (docs/api.md; lifted from the Workshop at v17) ----------

    # An agent: one workspace's key holder (docs/agents.md). A deployer is
    # minted by an owner (or an operator: `minted_by` null); a builder
    # (PR 5) works for one person (`user_id`). The key is shown once and
    # kept only as its sha256; `suffix` is its last four characters, so a
    # page can say which key is live without holding it.
    create table(:agents, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :text, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :minted_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :token_hash, :binary, null: false
      add :suffix, :text, null: false
      add :inserted_at, :utc_datetime_usec, null: false
      add :revoked_at, :utc_datetime_usec
    end

    create unique_index(:agents, [:workspace_id, :id])
    create unique_index(:agents, [:token_hash])
    create constraint(:agents, :agents_kind, check: "kind IN ('deployer', 'builder')")
    create constraint(:agents, :agents_token_hash, check: "octet_length(token_hash) = 32")
    create constraint(:agents, :agents_suffix, check: "suffix ~ '^[A-Za-z0-9_-]{4}$'")
    create constraint(:agents, :agents_deployer_has_no_person, check: "kind = 'builder' OR user_id IS NULL")

    create unique_index(:agents, [:workspace_id],
             where: "kind = 'deployer' AND revoked_at IS NULL",
             name: :agents_one_live_deployer
           )

    create unique_index(:agents, [:workspace_id, :user_id],
             where: "kind = 'builder' AND revoked_at IS NULL AND user_id IS NOT NULL",
             name: :agents_one_live_builder_a_person
           )

    # ---------- My agent (PR 5): builders, people's requests, their events ----------

    # A person's choice for the threads they start: auto (their builder
    # while it is online), mine, main (the deployer).
    create table(:agent_prefs, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all),
        null: false,
        primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false, primary_key: true
      add :route, :text, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create constraint(:agent_prefs, :agent_prefs_route, check: "route IN ('auto', 'mine', 'main')")

    # A member's request for a builder: pending, approved (by an owner;
    # minted only when the member reveals it, within a day), declined,
    # revealed or void. One open (pending or approved) a person a workspace.
    create table(:agent_requests, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false
      add :state, :text, null: false
      add :decided_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :decided_at, :utc_datetime_usec
      add :agent_id, :bigint
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:agent_requests, [:workspace_id, :id])

    create unique_index(:agent_requests, [:workspace_id, :user_id],
             where: "state IN ('pending', 'approved')",
             name: :agent_requests_one_open
           )

    create constraint(:agent_requests, :agent_requests_state,
             check: "state IN ('pending', 'approved', 'declined', 'revealed', 'void')"
           )

    composite_fk(:agent_requests, :agent_id, :agents, "SET NULL (agent_id)")

    # Every add, request, answer and removal of a builder (the owners'
    # bells, and the history: who did it, about whom, which agent).
    create table(:agent_events, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :kind, :text, null: false
      add :actor_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :subject_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :agent_id, :bigint
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:agent_events, [:workspace_id, :id])

    create constraint(:agent_events, :agent_events_kind,
             check: "kind IN ('added', 'requested', 'approved', 'declined', 'removed')"
           )

    composite_fk(:agent_events, :agent_id, :agents, "SET NULL (agent_id)")

    # Each person's mark in the agent events their bell shows.
    create table(:agent_event_reads, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all),
        null: false,
        primary_key: true

      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), null: false, primary_key: true
      add :last_event_id, :bigint, null: false
    end

    create table(:threads, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :title, :text, null: false
      add :created_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      # A person typed its title (the agent never renames it then).
      add :named, :boolean, null: false, default: false
      # The builder that owns it (null: the deployer's); PR 5 mints builders.
      add :agent_id, :bigint
      add :status_agent_id, :bigint
      add :archived_at, :utc_datetime_usec
      add :last_message_at, :utc_datetime_usec, null: false
      add :status_state, :text
      add :status_text, :text
      add :status_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:threads, [:workspace_id, :id])
    create index(:threads, [:workspace_id, :last_message_at])
    create index(:threads, [:workspace_id, :agent_id])
    composite_fk(:threads, :agent_id, :agents, "SET NULL (agent_id)")
    composite_fk(:threads, :status_agent_id, :agents, "SET NULL (status_agent_id)")

    create constraint(:threads, :threads_status_state,
             check:
               "status_state IS NULL OR status_state IN ('thinking', 'building', 'gate', 'deploying', 'waiting', 'queued')"
           )

    create table(:messages, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :thread_id, :bigint, null: false
      add :author_kind, :text, null: false
      add :user_id, references(:users, type: :binary_id, on_delete: :nilify_all)
      # The writer's role in the workspace at the moment it wrote.
      add :author_role, :text
      add :kind, :text, null: false
      add :body, :text, null: false, default: ""
      add :replies, {:array, :text}, null: false, default: []
      add :approval_title, :text
      add :approval_ref, :text
      add :approval_state, :text
      add :answered_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :answered_at, :utc_datetime_usec
      # The answerer's role at the tap: an answer stands only on 'owner'.
      add :answered_role, :text
      add :answer_of, :bigint
      add :inserted_at, :utc_datetime_usec, null: false
      add :spent_at, :utc_datetime_usec
      add :withdrawn_at, :utc_datetime_usec
      add :aside, :boolean, null: false, default: false
      # The agent that wrote it: every agent's line names its agent (the
      # deployer's row too), for traceability.
      add :agent_id, :bigint
      add :handover_ref, :text
      add :routed, :boolean, null: false, default: false
      add :routed_agent_id, :bigint
      add :move_agent_id, :bigint
    end

    create unique_index(:messages, [:workspace_id, :id])
    create index(:messages, [:workspace_id, :thread_id, :id])

    create index(:messages, [:workspace_id, :thread_id],
             where: "approval_state = 'pending'",
             name: :messages_pending_cards
           )

    # A ref names one card in its workspace, for good: a second card with
    # the same ref (after an answer, a spend or a withdrawal) is refused.
    create unique_index(:messages, [:workspace_id, :approval_ref], name: :messages_one_card_a_ref)

    composite_fk(:messages, :thread_id, :threads, "CASCADE")
    composite_fk(:messages, :answer_of, :messages, "SET NULL (answer_of)")
    composite_fk(:messages, :agent_id, :agents, "NO ACTION")
    composite_fk(:messages, :routed_agent_id, :agents, "SET NULL (routed_agent_id)")
    composite_fk(:messages, :move_agent_id, :agents, "SET NULL (move_agent_id)")

    # Who may write what: a person writes texts, card answers and moves; an
    # agent (always named: `agent_id`) texts, status lines, cards and
    # handovers.
    create constraint(:messages, :messages_author,
             check:
               "(author_kind = 'user' AND agent_id IS NULL AND kind IN ('text', 'answer', 'move')) OR " <>
                 "(author_kind = 'agent' AND user_id IS NULL AND author_role IS NULL AND agent_id IS NOT NULL " <>
                 "AND kind IN ('text', 'status', 'approval', 'handover'))"
           )

    create constraint(:messages, :messages_author_role,
             check: "author_role IS NULL OR author_role IN ('owner', 'member')"
           )

    create constraint(:messages, :messages_aside, check: "NOT aside OR (author_kind = 'user' AND kind = 'text')")
    create constraint(:messages, :messages_handover, check: "(kind = 'handover') = (handover_ref IS NOT NULL)")
    create constraint(:messages, :messages_move, check: "move_agent_id IS NULL OR kind = 'move'")
    create constraint(:messages, :messages_answer, check: "answer_of IS NULL OR kind = 'answer'")

    # A card's states (Aveline.Cards.Rules): pending; then approved or
    # declined by an owner, the role at the tap recorded; or withdrawn by
    # the agent while pending. Only an approved card is spent.
    create constraint(:messages, :messages_card,
             check:
               "((kind = 'approval') = (approval_state IS NOT NULL)) AND " <>
                 "(kind <> 'approval' OR (approval_ref IS NOT NULL AND approval_title IS NOT NULL)) AND " <>
                 "(approval_state IS NULL OR approval_state IN ('pending', 'approved', 'declined', 'withdrawn')) AND " <>
                 "((approval_state IN ('approved', 'declined')) IS NOT TRUE OR " <>
                 "(answered_at IS NOT NULL AND answered_role = 'owner')) AND " <>
                 "((approval_state = 'withdrawn') IS NOT DISTINCT FROM (withdrawn_at IS NOT NULL) OR kind <> 'approval') AND " <>
                 "(spent_at IS NULL OR approval_state = 'approved')"
           )

    create table(:files, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :message_id, :bigint, null: false
      add :content_type, :text, null: false
      add :size, :integer, null: false
      add :width, :integer, null: false
      add :height, :integer, null: false
      add :bytes, :binary, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:files, [:workspace_id, :id])
    create index(:files, [:workspace_id, :message_id])
    composite_fk(:files, :message_id, :messages, "CASCADE")

    create constraint(:files, :files_type,
             check: "content_type IN ('image/png', 'image/jpeg', 'image/webp', 'image/gif')"
           )

    create table(:reads, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :thread_id, :bigint, primary_key: true
      add :last_read_message_id, :bigint, null: false
      add :reactions_seen_at, :naive_datetime_usec, null: false, default: fragment("(now() AT TIME ZONE 'UTC')")
    end

    composite_fk(:reads, :thread_id, :threads, "CASCADE")

    create table(:aside_tags, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :message_id, :bigint, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :written, :text, null: false
    end

    composite_fk(:aside_tags, :message_id, :messages, "CASCADE")
    create index(:aside_tags, [:workspace_id, :user_id, :message_id])

    create table(:reactions, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :message_id, :bigint, primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :reaction, :text, primary_key: true
      add :inserted_at, :utc_datetime_usec, null: false
    end

    composite_fk(:reactions, :message_id, :messages, "CASCADE")

    create constraint(:reactions, :reactions_kind,
             check: "reaction IN ('up', 'down', 'laugh', 'heart', 'fire', 'eyes', 'skull')"
           )

    create table(:pins, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :user_id, references(:users, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :thread_id, :bigint, primary_key: true
      add :pinned_at, :utc_datetime_usec, null: false
    end

    composite_fk(:pins, :thread_id, :threads, "CASCADE")

    # When an agent's loop last checked in (`deployer` or `builder:<id>`).
    create table(:presence, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :key, :text, primary_key: true
      add :seen_at, :utc_datetime_usec, null: false
    end

    create table(:releases, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :version, :text, null: false
      add :number, :bigint, null: false
      add :sha, :text, null: false
      add :body, :text, null: false
      add :thread_ids, {:array, :bigint}, null: false, default: []
      # The agent that wrote it (on a correction: rewrote it last).
      add :agent_id, :bigint, null: false
      add :shipped_at, :utc_datetime_usec, null: false
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:releases, [:workspace_id, :id])
    create unique_index(:releases, [:workspace_id, :version])
    create unique_index(:releases, [:workspace_id, :number])
    composite_fk(:releases, :agent_id, :agents, "NO ACTION")
    create constraint(:releases, :releases_sha, check: "sha ~ '^([0-9a-f]{40}|[0-9a-f]{64})$'")
    create constraint(:releases, :releases_version, check: "version ~ '^v[0-9]+$'")

    create table(:forms, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :thread_id, :bigint, null: false
      add :message_id, :bigint, null: false
      add :intro, :text
      add :questions, :jsonb, null: false
      add :state, :text, null: false, default: "open"
      add :answer_message_id, :bigint
      add :answers, :jsonb
      add :answered_at, :utc_datetime_usec
      add :withdrawn_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:forms, [:workspace_id, :id])
    create unique_index(:forms, [:workspace_id, :message_id])
    create index(:forms, [:workspace_id, :thread_id, :state])
    create index(:forms, [:workspace_id, :answer_message_id])
    composite_fk(:forms, :thread_id, :threads, "CASCADE")
    composite_fk(:forms, :message_id, :messages, "CASCADE")
    composite_fk(:forms, :answer_message_id, :messages, "SET NULL (answer_message_id)")

    plain = ~S"'[\x01-\x1f\x7f-\x9f\u2028\u2029\u200e\u200f\u202a-\u202e\u2066-\u2069]'"

    create constraint(:forms, :forms_shape,
             check:
               "state IN ('open', 'answered', 'withdrawn') AND jsonb_typeof(questions) = 'array' " <>
                 "AND jsonb_array_length(questions) BETWEEN 1 AND 10 " <>
                 "AND (intro IS NULL OR (char_length(intro) BETWEEN 1 AND 280 AND intro !~ #{plain})) " <>
                 "AND ((state = 'answered') = (answers IS NOT NULL AND answered_at IS NOT NULL)) " <>
                 "AND ((state = 'withdrawn') = (withdrawn_at IS NOT NULL))"
           )

    create table(:grids, primary_key: false) do
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), primary_key: true
      add :message_id, :bigint, primary_key: true
      add :variants, {:array, :text}, null: false
      add :pages, {:array, :text}, null: false
      add :cells, :jsonb, null: false
      add :inserted_at, :utc_datetime_usec, null: false
    end

    composite_fk(:grids, :message_id, :messages, "CASCADE")

    create constraint(:grids, :grids_shape,
             check:
               "cardinality(variants) BETWEEN 1 AND 6 AND cardinality(pages) BETWEEN 1 AND 12 " <>
                 "AND jsonb_typeof(cells) = 'array'"
           )

    # ---------- Docs (docs/api.md, "Docs"; lifted from the Workshop at v17) ----------

    # A doc is its versions: one row each, sharing `base_id` (the first
    # version's id); the current one is the row not superseded. Every
    # version says who wrote it (a person and their role then, or an agent
    # and the person behind it), when, and why.
    create table(:docs, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :base_id, :bigint, null: false
      add :version, :integer, null: false
      add :superseded, :boolean, null: false, default: false
      add :slug, :text, null: false
      add :title, :text, null: false
      add :summary, :text
      add :body, :text, null: false
      add :tags, {:array, :text}, null: false, default: fragment("'{}'::text[]")
      add :questions, {:array, :text}, null: false, default: fragment("'{}'::text[]")
      add :orientation, :boolean, null: false, default: false
      add :why, :text, null: false
      # user | deployer | builder | library (the starter orientation).
      add :actor_kind, :text, null: false
      add :actor_role, :text
      add :actor_user, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :actor_agent, :bigint
      # For an agent: the person behind it (a builder's person, or who
      # minted the deployer's key; null for an operator's key).
      add :actor_person, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :deleted_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false

      add :search, :tsvector,
        generated:
          "ALWAYS AS (setweight(to_tsvector('english'::regconfig, title), 'A') || " <>
            "setweight(to_tsvector('english'::regconfig, coalesce(summary, '')), 'B') || " <>
            "setweight(to_tsvector('english'::regconfig, body), 'C')) STORED"
    end

    create unique_index(:docs, [:workspace_id, :id])
    create unique_index(:docs, [:workspace_id, :base_id, :version], name: :docs_base_version)
    create unique_index(:docs, [:workspace_id, :base_id], where: "NOT superseded", name: :docs_one_current)
    create unique_index(:docs, [:workspace_id, :slug], where: "NOT superseded", name: :docs_current_slug)

    create unique_index(:docs, [:workspace_id],
             where: "orientation AND NOT superseded",
             name: :docs_one_orientation
           )

    create index(:docs, [:tags], using: "GIN", where: "NOT superseded", name: :docs_tags_index)
    create index(:docs, [:search], using: "GIN", where: "NOT superseded", name: :docs_search_index)

    create index(:docs, [:workspace_id, :inserted_at, :id],
             where: "NOT superseded",
             name: :docs_current_recent
           )

    composite_fk(:docs, :base_id, :docs, "NO ACTION")
    composite_fk(:docs, :actor_agent, :agents, "NO ACTION")

    create constraint(:docs, :docs_version, check: "version >= 1")
    create constraint(:docs, :docs_slug, check: "slug ~ '^[a-z0-9][a-z0-9-]{0,59}$'")
    create constraint(:docs, :docs_title, check: "char_length(title) BETWEEN 1 AND 200 AND title !~ #{plain}")

    create constraint(:docs, :docs_summary,
             check: "summary IS NULL OR (char_length(summary) BETWEEN 1 AND 255 AND summary !~ #{plain})"
           )

    create constraint(:docs, :docs_body, check: "char_length(body) <= 100000 AND octet_length(body) <= 400000")
    create constraint(:docs, :docs_tags, check: "cardinality(tags) <= 16")

    create constraint(:docs, :docs_questions,
             check: "cardinality(questions) <= 20 AND array_to_string(questions, '') !~ #{plain}"
           )

    create constraint(:docs, :docs_why, check: "char_length(why) BETWEEN 1 AND 500 AND why !~ #{plain}")

    # Who wrote a version, by kind: a person (their role then), an agent
    # (named), or the library's starter text (nobody).
    create constraint(:docs, :docs_actor,
             check:
               "(actor_kind = 'user' AND actor_role IN ('owner', 'member') AND actor_agent IS NULL) OR " <>
                 "(actor_kind IN ('deployer', 'builder') AND actor_agent IS NOT NULL AND actor_user IS NULL " <>
                 "AND actor_role IS NULL) OR " <>
                 "(actor_kind = 'library' AND actor_user IS NULL AND actor_agent IS NULL AND actor_role IS NULL)"
           )

    create constraint(:docs, :docs_orientation_kept, check: "NOT (orientation AND deleted_at IS NOT NULL)")

    create table(:doc_tags, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :slug, :text, null: false
      add :description, :text, null: false
      add :color, :text, null: false
      add :position, :integer
      add :created_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      # Who changed it last (a tag is not versioned: it keeps its last writer).
      add :updated_kind, :text, null: false
      add :updated_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :updated_agent, :bigint
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:doc_tags, [:workspace_id, :id])
    create unique_index(:doc_tags, [:workspace_id, :slug])
    composite_fk(:doc_tags, :updated_agent, :agents, "NO ACTION")

    create constraint(:doc_tags, :doc_tags_slug,
             check: "slug ~ '^[a-z0-9][a-z0-9-]{0,31}(:[a-z0-9][a-z0-9-]{0,31})?$'"
           )

    create constraint(:doc_tags, :doc_tags_description,
             check: "char_length(description) BETWEEN 1 AND 280 AND description !~ #{plain}"
           )

    create constraint(:doc_tags, :doc_tags_color,
             check: "color IN ('grey', 'blue', 'green', 'amber', 'red', 'pink', 'violet', 'ink')"
           )

    create constraint(:doc_tags, :doc_tags_position, check: "position IS NULL OR position BETWEEN 0 AND 999")

    create constraint(:doc_tags, :doc_tags_updated,
             check: "updated_kind IN ('user', 'deployer', 'builder') AND (updated_kind = 'user') = (updated_agent IS NULL)"
           )

    create table(:doc_views, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :slug, :text, null: false
      add :name, :text, null: false
      add :tags, {:array, :text}, null: false, default: fragment("'{}'::text[]")
      add :edited_days, :integer
      add :group_by, :text
      add :sort, :text, null: false, default: "recent"
      add :layout, :text, null: false, default: "list"
      add :updated_kind, :text, null: false
      add :updated_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :updated_agent, :bigint
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:doc_views, [:workspace_id, :id])
    create unique_index(:doc_views, [:workspace_id, :slug])
    composite_fk(:doc_views, :updated_agent, :agents, "NO ACTION")
    create constraint(:doc_views, :doc_views_slug, check: "slug ~ '^[a-z0-9][a-z0-9-]{0,39}$'")

    create constraint(:doc_views, :doc_views_name,
             check: "char_length(name) BETWEEN 1 AND 60 AND name !~ #{plain}"
           )

    create constraint(:doc_views, :doc_views_shape,
             check:
               "cardinality(tags) <= 16 AND (edited_days IS NULL OR edited_days BETWEEN 1 AND 365) " <>
                 "AND (group_by IS NULL OR group_by ~ '^[a-z0-9][a-z0-9-]{0,31}$') " <>
                 "AND sort IN ('recent', 'title') AND layout IN ('list', 'board') " <>
                 "AND updated_kind IN ('user', 'deployer', 'builder') " <>
                 "AND (updated_kind = 'user') = (updated_agent IS NULL)"
           )

    # Where a doc is mentioned: a message (and its thread) or a release.
    create table(:doc_mentions, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :doc_slug, :text, null: false
      add :message_id, :bigint
      add :thread_id, :bigint
      add :release_id, :bigint
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:doc_mentions, [:workspace_id, :id])
    create index(:doc_mentions, [:workspace_id, :doc_slug, :inserted_at], name: :doc_mentions_by_doc)
    create index(:doc_mentions, [:workspace_id, :release_id], name: :doc_mentions_by_release)
    composite_fk(:doc_mentions, :message_id, :messages, "CASCADE")
    composite_fk(:doc_mentions, :thread_id, :threads, "CASCADE")
    composite_fk(:doc_mentions, :release_id, :releases, "CASCADE")

    create constraint(:doc_mentions, :doc_mentions_source,
             check:
               "(message_id IS NOT NULL AND thread_id IS NOT NULL AND release_id IS NULL) OR " <>
                 "(release_id IS NOT NULL AND message_id IS NULL AND thread_id IS NULL)"
           )

    # A doc's change recorded against a thread by an agent: a quiet line in
    # its flow, after message `after_message` (0: before the first).
    create table(:doc_events, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :thread_id, :bigint, null: false
      add :doc_slug, :text, null: false
      add :change, :text, null: false
      add :why, :text, null: false
      add :actor_kind, :text, null: false
      add :actor_agent, :bigint, null: false
      add :changes, :integer, null: false, default: 1
      add :after_message, :bigint, null: false, default: 0
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:doc_events, [:workspace_id, :id])
    create index(:doc_events, [:workspace_id, :thread_id, :after_message], name: :doc_events_by_thread)
    composite_fk(:doc_events, :thread_id, :threads, "CASCADE")
    composite_fk(:doc_events, :actor_agent, :agents, "NO ACTION")

    create constraint(:doc_events, :doc_events_shape,
             check:
               "change IN ('created', 'updated', 'retagged', 'deleted') AND changes >= 1 " <>
                 "AND char_length(why) BETWEEN 1 AND 500 AND actor_kind IN ('deployer', 'builder')"
           )

    # ---------- Connections and saved queries (docs/queries.md; lifted from the Workshop at v17) ----------

    # A database a workspace's owners connect, read through a read-only
    # login: a URL template with a literal `<password>`, the password
    # encrypted (Aveline.Vault, AES-GCM; never returned by any door). The
    # host, port and database are parsed out of the template for the
    # address rule and for people to see; `version` moves on every edit
    # and rotation (the guard's and the runs' caches are keyed by it).
    create table(:connections, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :name, :text, null: false
      add :description, :text, null: false
      add :url_template, :text, null: false
      add :host, :text, null: false
      add :port, :integer, null: false
      add :database, :text, null: false
      add :password_enc, :binary
      add :version, :integer, null: false, default: 1
      add :created_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :updated_by, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :updated_role, :text
      add :why, :text, null: false
      add :deleted_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
      add :updated_at, :utc_datetime_usec, null: false
    end

    create unique_index(:connections, [:workspace_id, :id])

    create unique_index(:connections, [:workspace_id, :name],
             where: "deleted_at IS NULL",
             name: :connections_live_name
           )

    create constraint(:connections, :connections_name, check: "name ~ '^[a-z][a-z0-9-]{0,39}$'")

    create constraint(:connections, :connections_description,
             check: "char_length(description) BETWEEN 1 AND 280 AND description !~ #{plain}"
           )

    create constraint(:connections, :connections_template,
             check: "char_length(url_template) BETWEEN 1 AND 2000 AND position('<password>' in url_template) > 0"
           )

    create constraint(:connections, :connections_port, check: "port BETWEEN 1 AND 65535")
    create constraint(:connections, :connections_why, check: "char_length(why) BETWEEN 1 AND 500 AND why !~ #{plain}")
    # Only an owner changes a connection; a deleted one keeps no password.
    create constraint(:connections, :connections_owner, check: "updated_role IS NULL OR updated_role = 'owner'")
    create constraint(:connections, :connections_deleted, check: "deleted_at IS NULL OR password_enc IS NULL")

    # A saved query is its versions, as a doc is (base id, version,
    # superseded), and names the connection it reads.
    create table(:queries, primary_key: false) do
      add :id, :bigserial, primary_key: true
      add :workspace_id, references(:workspaces, type: :binary_id, on_delete: :delete_all), null: false
      add :base_id, :bigint, null: false
      add :version, :integer, null: false
      add :superseded, :boolean, null: false, default: false
      add :name, :text, null: false
      add :description, :text, null: false
      add :sql, :text, null: false
      add :connection_id, :bigint, null: false
      add :why, :text, null: false
      add :actor_kind, :text, null: false
      add :actor_role, :text
      add :actor_user, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :actor_agent, :bigint
      add :actor_person, references(:users, type: :binary_id, on_delete: :nilify_all)
      add :deleted_at, :utc_datetime_usec
      add :inserted_at, :utc_datetime_usec, null: false
    end

    create unique_index(:queries, [:workspace_id, :id])
    create unique_index(:queries, [:workspace_id, :base_id, :version], name: :queries_base_version)
    create unique_index(:queries, [:workspace_id, :base_id], where: "NOT superseded", name: :queries_one_current)
    create unique_index(:queries, [:workspace_id, :name], where: "NOT superseded", name: :queries_current_name)
    composite_fk(:queries, :base_id, :queries, "NO ACTION")
    composite_fk(:queries, :connection_id, :connections, "NO ACTION")
    composite_fk(:queries, :actor_agent, :agents, "NO ACTION")
    create constraint(:queries, :queries_version, check: "version >= 1")
    create constraint(:queries, :queries_name, check: "name ~ '^[a-z][a-z0-9-]{0,39}$'")

    create constraint(:queries, :queries_description,
             check: "char_length(description) BETWEEN 1 AND 280 AND description !~ #{plain}"
           )

    create constraint(:queries, :queries_sql, check: "char_length(sql) BETWEEN 1 AND 10000")
    create constraint(:queries, :queries_why, check: "char_length(why) BETWEEN 1 AND 500 AND why !~ #{plain}")

    create constraint(:queries, :queries_actor,
             check:
               "(actor_kind = 'user' AND actor_role IN ('owner', 'member') AND actor_agent IS NULL) OR " <>
                 "(actor_kind IN ('deployer', 'builder') AND actor_agent IS NOT NULL AND actor_user IS NULL " <>
                 "AND actor_role IS NULL)"
           )
  end

  # A child names its parent by `(workspace_id, column)`, so it can only
  # point at a row of its own workspace. `on_delete` is the referential
  # action as SQL: `SET NULL (column)` nulls only that column, never the
  # child's workspace_id.
  defp composite_fk(table, column, parent, on_delete) do
    execute("""
    ALTER TABLE #{table} ADD CONSTRAINT #{table}_#{column}_fkey
      FOREIGN KEY (workspace_id, #{column}) REFERENCES #{parent} (workspace_id, id)
      ON DELETE #{on_delete}
    """)
  end

  def down do
    for table <- ~w(agent_event_reads agent_events agent_requests agent_prefs queries connections doc_events doc_mentions doc_views doc_tags docs grids forms releases presence pins reactions aside_tags reads files messages threads agents),
        do: execute("DROP TABLE IF EXISTS #{table} CASCADE")

    drop table(:membership_events)
    drop table(:invites)
    drop table(:memberships)
    execute("DROP TRIGGER workspaces_slug_immutable ON workspaces")
    execute("DROP FUNCTION workspaces_slug_immutable()")
    drop table(:workspaces)
    drop table(:sessions)
    drop table(:code_strikes)
    drop table(:login_tokens)
    drop table(:users)
  end
end
