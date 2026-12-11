defmodule Aveline.Repo.Migrations.CreateAveline do
  @moduledoc """
  Aveline v2's one schema (the v2 brief, "Data model"). Until the owner
  ships v2 this file is edited in place by every v2 pull request, never
  followed by a second migration: a later PR adds its tables to `up/0` in
  the section that names it.

  Global tables (PR 1): users, login_tokens, code_strikes, sessions,
  workspaces, memberships. Every table a later PR adds inside a workspace carries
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
  end

  def down do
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
