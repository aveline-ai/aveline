defmodule Aveline.Agents do
  @moduledoc """
  A workspace's agents (docs/agents.md): who an agent key is, and minting
  or rotating the workspace's deployer key.

  An agent is a row bound to ONE workspace (`agents`), with its own key:
  `wsa_` and 32 random bytes, shown once, kept only as its sha256 (looked
  up by that hash within the workspace the address names, and compared
  again in constant time). A revoked key, a key of another workspace and
  no key at all are the same to the agent door: the unknown answer.

  The deployer: one live key a workspace, minted or rotated by an owner in
  the page (`POST /papi/workspaces/<slug>/agents/deployer`) or by an
  operator (`Aveline.Release.mint_deployer/1`); a rotation revokes the old
  key in the same transaction. Builders (one a person a workspace) arrive
  in PR 5.
  """

  import Ecto.Query, only: [from: 2]

  alias Aveline.Agents.{Agent, Rules}
  alias Aveline.Chat.Scope
  alias Aveline.Repo

  @typedoc "A key, shown once: never stored, never logged."
  @type key :: String.t()

  @doc "What is stored of a key: its sha256."
  @spec hash(String.t()) :: binary()
  def hash(key) when is_binary(key), do: :crypto.hash(:sha256, key)

  @doc "A fresh key."
  @spec new_key() :: key()
  def new_key, do: Rules.key_from_bytes(:crypto.strong_rand_bytes(Rules.key_bytes()))

  @doc """
  The agent door's one read: the workspace the slug names and its live
  agent the presented key names, as `{scope, agent}`, or nil (no such
  workspace, a deleted one, no such key, another workspace's, a revoked
  key, a builder whose person left). One indexed read (`token_hash` is
  unique) whatever is wrong, so neither the answer nor its cost says
  whether the slug exists; a key of another shape is never looked up
  (`Rules.bearer/1`).
  """
  @spec by_slug_and_key(String.t(), key()) :: {Scope.t(), Agent.t()} | nil
  def by_slug_and_key(slug, key) when is_binary(slug) and is_binary(key) do
    hashed = hash(key)

    %{rows: rows} =
      Repo.query!(
        "SELECT w.id::text, w.slug, a.id, a.kind, a.user_id::text, a.minted_by::text, a.token_hash, " <>
          "(SELECT u.username FROM users u WHERE u.id = a.user_id) " <>
          "FROM agents a JOIN workspaces w ON w.id = a.workspace_id " <>
          "WHERE a.token_hash = $1 AND w.slug = $2 AND w.deleted_at IS NULL AND a.revoked_at IS NULL " <>
          "AND (a.kind = 'deployer' OR EXISTS (SELECT 1 FROM memberships ms " <>
          "WHERE ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id))",
        [hashed, slug]
      )

    case rows do
      [[workspace_id, slug, id, kind, user_id, minted_by, stored, username]] ->
        if Plug.Crypto.secure_compare(stored, hashed) do
          {Scope.of(workspace_id, slug),
           %Agent{
             id: id,
             workspace_id: workspace_id,
             kind: kind,
             user_id: user_id,
             minted_by: minted_by,
             name: Rules.name(kind, username)
           }}
        end

      [] ->
        nil
    end
  end

  @doc """
  The live agent a presented key names in this workspace, or nil: never a
  revoked one, never one of another workspace, never a builder whose
  person no longer holds a role here. The stored hash is compared again in
  constant time.
  """
  @spec by_key(Scope.t(), key() | nil) :: Agent.t() | nil
  def by_key(_scope, nil), do: nil

  def by_key(%Scope{} = scope, key) when is_binary(key) do
    hashed = hash(key)

    case Aveline.Chat.Store.run!(
           scope,
           "SELECT a.id, a.kind, a.user_id::text, a.minted_by::text, a.token_hash, " <>
             "(SELECT u.username FROM users u WHERE u.id = a.user_id) FROM agents a " <>
             "WHERE a.workspace_id = $W AND a.token_hash = $1 AND a.revoked_at IS NULL " <>
             "AND (a.kind = 'deployer' OR EXISTS (SELECT 1 FROM memberships ms " <>
             "WHERE ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id))",
           [hashed]
         ).rows do
      [[id, kind, user_id, minted_by, stored, username]] ->
        if Plug.Crypto.secure_compare(stored, hashed) do
          %Agent{
            id: id,
            workspace_id: scope.workspace_id,
            kind: kind,
            user_id: user_id,
            minted_by: minted_by,
            name: Rules.name(kind, username)
          }
        end

      [] ->
        nil
    end
  end

  @doc """
  Mint the workspace's deployer key, revoking the live one (a rotation) in
  the same transaction. `minted_by` is the owner who asked (nil: an
  operator). `{:ok, %{agent, key, revoked}}`: `key` shown this once;
  `revoked` the id of the key it replaced, or nil.
  """
  @spec mint_deployer(Scope.t(), Ecto.UUID.t() | nil, DateTime.t()) ::
          {:ok, %{agent: Agent.t(), key: key(), revoked: pos_integer() | nil}}
  def mint_deployer(%Scope{} = scope, minted_by, now) do
    key = new_key()

    Repo.transaction(fn ->
      # One mint at a time a workspace: the second waits, then replaces.
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_deployer, scope.workspace_id})])

      revoked =
        case Aveline.Chat.Store.run!(
               scope,
               "UPDATE agents SET revoked_at = $1 WHERE workspace_id = $W AND kind = 'deployer' " <>
                 "AND revoked_at IS NULL RETURNING id",
               [now]
             ).rows do
          [[id]] -> id
          [] -> nil
        end

      [[id]] =
        Aveline.Chat.Store.run!(
          scope,
          "INSERT INTO agents (workspace_id, kind, user_id, minted_by, token_hash, suffix, inserted_at) " <>
            "VALUES ($W, 'deployer', NULL, $1::text::uuid, $2, $3, $4) RETURNING id",
          [minted_by, hash(key), Rules.suffix(key), now]
        ).rows

      agent = %Agent{
        id: id,
        workspace_id: scope.workspace_id,
        kind: "deployer",
        user_id: nil,
        minted_by: minted_by,
        name: Rules.name("deployer", nil)
      }

      %{agent: agent, key: key, revoked: revoked}
    end)
  end

  @doc """
  The workspace's live deployer as a page may show it: `%{id, suffix,
  minted_by, minted_at}` (never the key), or nil.
  """
  @spec deployer(Scope.t()) :: map() | nil
  def deployer(%Scope{} = scope) do
    case Aveline.Chat.Store.run!(
           scope,
           "SELECT a.id, a.suffix, (SELECT u.username FROM users u WHERE u.id = a.minted_by), a.inserted_at " <>
             "FROM agents a WHERE a.workspace_id = $W AND a.kind = 'deployer' AND a.revoked_at IS NULL",
           []
         ).rows do
      [[id, suffix, by, at]] -> %{id: id, suffix: suffix, minted_by: by, minted_at: at}
      [] -> nil
    end
  end

  @doc "The workspace a slug names (any role-holder's or none), as a scope, or nil: for the agent door and operators."
  @spec scope_of(String.t()) :: Scope.t() | nil
  def scope_of(slug) when is_binary(slug) do
    if Aveline.Workspaces.Rules.valid_slug?(slug) do
      from(w in Aveline.Workspaces.Workspace, where: w.slug == ^slug and is_nil(w.deleted_at), select: {w.id, w.slug})
      |> Repo.one()
      |> case do
        {id, slug} -> Scope.of(id, slug)
        nil -> nil
      end
    end
  end
end
