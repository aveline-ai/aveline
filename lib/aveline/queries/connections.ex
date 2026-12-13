defmodule Aveline.Queries.Connections do
  @moduledoc """
  A workspace's connections' rows (`connections`; docs/queries.md): a
  name, a description, the URL template (with `<password>`), the host,
  port and database parsed from it, the password encrypted with
  `Aveline.Vault` (AES-GCM; decrypted only to dial, never returned by any
  door, never logged), a version that moves on every edit and rotation,
  and who changed it last (an owner) and why. A deleted connection keeps
  its row (the query versions that named it still do) and loses its
  password. Every statement is scoped to the workspace.
  """

  alias Aveline.Chat.{Scope, Store}

  @now "(now() AT TIME ZONE 'UTC')"

  @cols "c.id, c.name, c.description, c.url_template, c.host, c.port, c.database, c.version, " <>
          "c.password_enc IS NOT NULL, c.deleted_at IS NOT NULL, c.why, c.updated_by::text, " <>
          "(SELECT u.username FROM users u WHERE u.id = c.updated_by), c.updated_role, " <>
          "(extract(epoch from c.updated_at) * 1000)::bigint, " <>
          "(SELECT count(*) FROM queries q WHERE q.workspace_id = c.workspace_id AND q.connection_id = c.id " <>
          "AND NOT q.superseded AND q.deleted_at IS NULL)"

  defp row([
         id,
         name,
         description,
         url,
         host,
         port,
         database,
         version,
         has_pw,
         deleted,
         why,
         by,
         by_name,
         role,
         at,
         used
       ]),
       do: %{
         id: id,
         name: name,
         description: description,
         url: url,
         host: host,
         port: port,
         database: database,
         version: version,
         has_password: has_pw,
         deleted: deleted,
         why: why,
         by: %{kind: "user", id: by, name: by_name || "Someone", role: role},
         at_ms: at,
         queries: used
       }

  @doc "The workspace's live connections, by name."
  @spec list(Scope.t()) :: [map()]
  def list(scope) do
    Store.run!(
      scope,
      "SELECT #{@cols} FROM connections c WHERE c.workspace_id = $W AND c.deleted_at IS NULL ORDER BY c.name",
      []
    ).rows
    |> Enum.map(&row/1)
  end

  @doc "A live connection by name, or nil."
  @spec get(Scope.t(), String.t()) :: map() | nil
  def get(scope, name) do
    Store.run!(
      scope,
      "SELECT #{@cols} FROM connections c WHERE c.workspace_id = $W AND c.name = $1 AND c.deleted_at IS NULL",
      [name]
    ).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc "A connection by id (deleted ones too), or nil."
  @spec by_id(Scope.t(), integer()) :: map() | nil
  def by_id(scope, id) do
    Store.run!(scope, "SELECT #{@cols} FROM connections c WHERE c.workspace_id = $W AND c.id = $1", [id]).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc """
  The password, decrypted, for a dial alone: `{:ok, password}`;
  `{:error, :no_key}` when the instance has no usable CLOAK_KEY;
  `{:error, :unreadable}` when this key cannot read it (the key changed);
  `{:error, :gone}` for a deleted connection.
  """
  @spec password(Scope.t(), integer()) :: {:ok, String.t()} | {:error, :no_key | :unreadable | :gone}
  def password(scope, id) do
    if Aveline.Vault.usable?() do
      case Store.run!(scope, "SELECT password_enc FROM connections WHERE workspace_id = $W AND id = $1", [id]).rows do
        [[enc]] when is_binary(enc) -> decrypt(enc)
        _ -> {:error, :gone}
      end
    else
      {:error, :no_key}
    end
  end

  defp decrypt(enc) do
    case Aveline.Vault.decrypt(enc) do
      {:ok, password} when is_binary(password) -> {:ok, password}
      _ -> {:error, :unreadable}
    end
  rescue
    _ -> {:error, :unreadable}
  end

  @doc "A new connection: `{:ok, connection}` or `{:error, :taken}`."
  @spec create(Scope.t(), map(), String.t()) :: {:ok, map()} | {:error, :taken | :no_key}
  def create(scope, f, user_id) do
    if Aveline.Vault.usable?(), do: insert(scope, f, user_id), else: {:error, :no_key}
  end

  defp insert(scope, f, user_id) do
    case Store.run(
           scope,
           "INSERT INTO connections (workspace_id, name, description, url_template, host, port, database, password_enc, " <>
             "created_by, updated_by, updated_role, why, inserted_at, updated_at) VALUES " <>
             "($W, $1, $2, $3, $4, $5, $6, $7, $8::text::uuid, $8::text::uuid, 'owner', $9, #{@now}, #{@now}) RETURNING id",
           [
             f.name,
             f.description,
             f.url,
             f.host,
             f.port,
             f.database,
             Aveline.Vault.encrypt!(f.password),
             user_id,
             f.why
           ]
         ) do
      {:ok, %{rows: [[id]]}} -> {:ok, by_id(scope, id)}
      {:error, %Postgrex.Error{postgres: %{constraint: "connections_live_name"}}} -> {:error, :taken}
    end
  end

  @doc """
  A connection's description or URL changed, and its password when the
  edit gives one (`Aveline.Queries.Commands.ConnectionEdit`; the version
  moves). `{:ok, c}`, `{:error, :not_found}`, or `{:error, :no_key}` for
  a new password without a usable CLOAK_KEY.
  """
  @spec update(Scope.t(), String.t(), Aveline.Queries.Commands.ConnectionEdit.t(), String.t()) ::
          {:ok, map()} | {:error, :not_found | :no_key}
  def update(scope, name, f, user_id) do
    case encrypted(f.password) do
      {:ok, enc} -> edit(scope, name, f, enc, user_id)
      {:error, :no_key} -> {:error, :no_key}
    end
  end

  defp encrypted(nil), do: {:ok, nil}

  defp encrypted(password) do
    if Aveline.Vault.usable?(), do: {:ok, Aveline.Vault.encrypt!(password)}, else: {:error, :no_key}
  end

  defp edit(scope, name, f, enc, user_id) do
    case Store.run!(
           scope,
           "UPDATE connections SET description = $2, url_template = $3, host = $4, port = $5, database = $6, " <>
             "password_enc = COALESCE($9::bytea, password_enc), " <>
             "version = version + 1, updated_by = $7::text::uuid, updated_role = 'owner', why = $8, updated_at = #{@now} " <>
             "WHERE workspace_id = $W AND name = $1 AND deleted_at IS NULL RETURNING id",
           [name, f.description, f.url, f.host, f.port, f.database, user_id, f.why, enc]
         ).rows do
      [[id]] -> {:ok, by_id(scope, id)}
      [] -> {:error, :not_found}
    end
  end

  @doc "A new password (the version moves). `{:ok, c}` or `{:error, :not_found}`."
  @spec rotate(Scope.t(), String.t(), String.t(), String.t(), String.t()) ::
          {:ok, map()} | {:error, :not_found | :no_key}
  def rotate(scope, name, password, user_id, why) do
    if Aveline.Vault.usable?(), do: set_password(scope, name, password, user_id, why), else: {:error, :no_key}
  end

  defp set_password(scope, name, password, user_id, why) do
    case Store.run!(
           scope,
           "UPDATE connections SET password_enc = $2, version = version + 1, updated_by = $3::text::uuid, " <>
             "updated_role = 'owner', why = $4, updated_at = #{@now} WHERE workspace_id = $W AND name = $1 AND deleted_at IS NULL RETURNING id",
           [name, Aveline.Vault.encrypt!(password), user_id, why]
         ).rows do
      [[id]] -> {:ok, by_id(scope, id)}
      [] -> {:error, :not_found}
    end
  end

  @doc """
  A connection deleted: its password gone, its name free again. Refused
  while a current query names it (`{:error, {:in_use, n}}`).
  """
  @spec delete(Scope.t(), String.t(), String.t(), String.t()) :: :ok | {:error, :not_found | {:in_use, pos_integer()}}
  def delete(scope, name, user_id, why) do
    case get(scope, name) do
      nil ->
        {:error, :not_found}

      %{queries: n} when n > 0 ->
        {:error, {:in_use, n}}

      %{id: id} ->
        Store.run!(
          scope,
          "UPDATE connections SET deleted_at = #{@now}, password_enc = NULL, version = version + 1, " <>
            "updated_by = $2::text::uuid, updated_role = 'owner', why = $3, updated_at = #{@now} " <>
            "WHERE workspace_id = $W AND id = $1",
          [id, user_id, why]
        )

        :ok
    end
  end
end
