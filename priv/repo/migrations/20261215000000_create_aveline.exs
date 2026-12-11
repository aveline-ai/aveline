defmodule Aveline.Repo.Migrations.CreateAveline do
  @moduledoc """
  Aveline v2's one schema (the v2 brief, "Data model"). Until the owner
  ships v2 this file is edited in place by every v2 pull request, never
  followed by a second migration: a later PR adds its tables to `up/0` in
  the section that names it.

  Global tables (PR 1): users, login_tokens, code_strikes, sessions,
  workspaces, memberships. Workspace-scoped (PR 2, the chat): agents,
  threads, messages, files, reads, aside_tags, reactions, pins, presence,
  releases, forms, grids. Every table a later PR adds inside a workspace carries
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
      timestamps()
    end

    create constraint(:memberships, :memberships_role, check: "role IN ('owner', 'member')")
    create index(:memberships, [:user_id])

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
    for table <- ~w(grids forms releases presence pins reactions aside_tags reads files messages threads agents),
        do: execute("DROP TABLE IF EXISTS #{table} CASCADE")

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
