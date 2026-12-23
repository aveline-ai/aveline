defmodule Aveline.Chat.Store do
  @moduledoc """
  The chat's rows (lifted from the Workshop's `Workshop.Store`; docs/api.md):
  threads, messages, images, read marks, pins, reactions, aside tags, the
  agent's status line, presence, releases, the budgets' usage and the
  broadcasts. IO only: who may see what, what a message may hold and what
  goes on the wire are `Aveline.Chat.Rules`, `Aveline.Cards.Rules`,
  `Aveline.Chat.Wire` and the doors'.

  **Tenancy.** Every function takes the workspace (`Aveline.Chat.Scope`)
  first, and every statement on a scoped table carries `workspace_id`:
  `query!/3` binds the scope's id as the statement's last parameter and
  writes it wherever the SQL says `$W`. A child row names its parent by
  the composite key `(workspace_id, id)` (the migration), so a statement
  that forgot its scope still could not join across workspaces.

  Roles are read from `memberships` (the role in this workspace), names
  from `users.username`. Every read is SQL with `::text` on the uuids, so
  ids leave as strings. Message bodies are never logged.
  """

  alias Aveline.Chat.Scope
  alias Aveline.Repo

  @type scope :: Scope.t()

  # The scope's id is the statement's last parameter, written where the
  # SQL says `$W`.
  @doc false
  @spec query!(scope(), String.t(), list()) :: Postgrex.Result.t()
  def query!(%Scope{workspace_id: workspace_id}, sql, params) do
    n = length(params) + 1
    Repo.query!(String.replace(sql, "$W", "$#{n}::text::uuid"), params ++ [workspace_id])
  end

  @doc false
  @spec query(scope(), String.t(), list()) :: {:ok, Postgrex.Result.t()} | {:error, term()}
  def query(%Scope{workspace_id: workspace_id}, sql, params) do
    n = length(params) + 1
    Repo.query(String.replace(sql, "$W", "$#{n}::text::uuid"), params ++ [workspace_id])
  end

  # Whether agent `a` is active: not revoked, and (a builder) the person
  # it works for holds a role in its workspace now. A fragment of SQL the
  # split stores share.
  @active_agent_sql "a.revoked_at IS NULL AND (a.kind = 'deployer' OR EXISTS " <>
                      "(SELECT 1 FROM memberships ms WHERE ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id))"

  @doc false
  @spec active_agent_sql() :: String.t()
  def active_agent_sql, do: @active_agent_sql

  # What builder `a` is called: "<its person's username now>'s agent".
  @agent_name_sql "(coalesce((SELECT u.username FROM users u WHERE u.id = a.user_id), 'Someone') || '''s agent')"

  @doc false
  @spec agent_name_sql() :: String.t()
  def agent_name_sql, do: @agent_name_sql

  # ---------- Names and roles (`users`, `memberships`) ----------

  @doc "Every person holding a role in the workspace, `[{id, username}]` (whom a message may tag)."
  @spec role_holders(scope()) :: [{String.t(), String.t()}]
  def role_holders(scope) do
    query!(
      scope,
      "SELECT u.id::text, u.username FROM memberships ms JOIN users u ON u.id = ms.user_id " <>
        "WHERE ms.workspace_id = $W ORDER BY lower(u.username)",
      []
    ).rows
    |> Enum.map(fn [id, name] -> {id, name} end)
  end

  @doc """
  Someone by that username (any case) who wrote a message in the
  workspace, whether or not they still hold a role in it: `{id,
  username}`, or nil. A search of a person's messages finds a removed
  member's by it.
  """
  @spec once_wrote(scope(), String.t()) :: {String.t(), String.t()} | nil
  def once_wrote(scope, username) when is_binary(username) do
    case query!(
           scope,
           "SELECT u.id::text, u.username FROM users u WHERE lower(u.username) = lower($1) AND EXISTS (" <>
             "SELECT 1 FROM messages m WHERE m.workspace_id = $W AND m.user_id = u.id) LIMIT 1",
           [username]
         ).rows do
      [[id, name]] -> {id, name}
      [] -> nil
    end
  end

  @doc "The account's role in the workspace now (\"owner\", \"member\"), or nil."
  @spec role(scope(), String.t()) :: String.t() | nil
  def role(scope, user_id) when is_binary(user_id) do
    case Ecto.UUID.cast(user_id) do
      {:ok, uuid} ->
        case query!(
               scope,
               "SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $1::text::uuid",
               [uuid]
             ).rows do
          [[role]] -> role
          _ -> nil
        end

      :error ->
        nil
    end
  end

  @doc "An account's username (a global row: `users` is not a workspace's), or nil."
  @spec name(String.t() | nil) :: String.t() | nil
  def name(user_id) when is_binary(user_id) do
    case Ecto.UUID.cast(user_id) do
      {:ok, uuid} -> Map.get(names([uuid]), uuid)
      :error -> nil
    end
  end

  def name(_), do: nil

  def names([]), do: %{}

  @doc false
  @spec names([String.t()]) :: %{String.t() => String.t()}
  def names(ids) do
    Repo.query!("SELECT id::text, username FROM users WHERE id = ANY($1::text[]::uuid[])", [Enum.uniq(ids)]).rows
    |> Map.new(fn [id, name] -> {id, name} end)
  end

  # ---------- Forms and grids (their own modules use these) ----------

  @doc false
  @spec run!(scope(), String.t(), list()) :: Postgrex.Result.t()
  def run!(scope, sql, params), do: query!(scope, sql, params)

  @doc false
  @spec run(scope(), String.t(), list()) :: {:ok, Postgrex.Result.t()} | {:error, term()}
  def run(scope, sql, params), do: query(scope, sql, params)
end
