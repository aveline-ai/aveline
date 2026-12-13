defmodule Aveline.Files.Store do
  @moduledoc """
  The files' rows as the mover and the sweep read and switch them (IO,
  rows only). Scope first, every statement on `files` carries
  `workspace_id`; the mover walks the workspaces one by one
  (`workspaces/0`) rather than reading every workspace's files at once.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope
  alias Aveline.Repo

  @typedoc "A file row as the mover sees it."
  @type row :: %{id: integer(), size: non_neg_integer(), object_key: String.t() | nil, sha256: binary() | nil}

  @doc "Every workspace, soft-deleted ones too (their files are still rows), oldest first."
  @spec workspaces() :: [Scope.t()]
  def workspaces do
    Repo.query!("SELECT id::text, slug FROM workspaces ORDER BY inserted_at, id", []).rows
    |> Enum.map(fn [id, slug] -> Scope.of(id, slug) end)
  end

  @doc "Up to `limit` of the workspace's files held in `store`, after the id `after_id`, by id."
  @spec held_in(Scope.t(), :database | :s3, integer(), pos_integer()) :: [row()]
  def held_in(scope, store, after_id, limit) do
    query!(
      scope,
      "SELECT id, size, object_key, sha256 FROM files WHERE workspace_id = $W AND store = $1 AND id > $2 " <>
        "ORDER BY id LIMIT $3",
      [Atom.to_string(store), after_id, limit]
    ).rows
    |> Enum.map(fn [id, size, key, sha256] -> %{id: id, size: size, object_key: key, sha256: sha256} end)
  end

  @doc "How many of the workspace's files each store holds: `%{database: n, s3: n}`."
  @spec counts(Scope.t()) :: %{database: non_neg_integer(), s3: non_neg_integer()}
  def counts(scope) do
    found =
      query!(scope, "SELECT store, count(*) FROM files WHERE workspace_id = $W GROUP BY store", []).rows
      |> Map.new(fn [store, n] -> {store, n} end)

    %{database: Map.get(found, "database", 0), s3: Map.get(found, "s3", 0)}
  end

  @doc """
  The row now names the object `key` and holds no bytes (and keeps the
  bytes' `sha256`): only while it still holds its own bytes (`:ok`;
  `:changed` when something else moved it first).
  """
  @spec point_to_bucket(Scope.t(), integer(), String.t(), binary()) :: :ok | :changed
  def point_to_bucket(scope, id, key, sha256) do
    case query!(
           scope,
           "UPDATE files SET store = 's3', object_key = $2, sha256 = $3, bytes = NULL " <>
             "WHERE workspace_id = $W AND id = $1 AND store = 'database'",
           [id, key, sha256]
         ).num_rows do
      1 -> :ok
      0 -> :changed
    end
  end

  @doc "Every object key the workspace's rows name (the sweep's list of what is not an orphan)."
  @spec keys(Scope.t()) :: [String.t()]
  def keys(scope) do
    query!(scope, "SELECT object_key FROM files WHERE workspace_id = $W AND object_key IS NOT NULL", []).rows
    |> List.flatten()
  end

  @doc "How many files are held in the bucket across the instance (the doctor's check)."
  @spec in_bucket_count() :: non_neg_integer()
  def in_bucket_count do
    workspaces() |> Enum.map(&counts(&1).s3) |> Enum.sum()
  end
end
