defmodule Aveline.Files.Store do
  @moduledoc """
  The files' rows as the mover and the sweep read and switch them (IO,
  rows only), shelf by shelf (`shelves/0`): each workspace's files
  (`files`: scope first, every statement carries `workspace_id`), one
  workspace at a time, and then people's photos (`:photos`:
  `user_photos`, which are of no workspace; a row holds its bytes by the
  same rule).
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope
  alias Aveline.Repo

  @typedoc "Where rows are kept: a workspace's files, or every person's photo."
  @type shelf :: Scope.t() | :photos

  @typedoc "A file's row as the mover sees it (a photo's with whose it is)."
  @type row :: %{
          required(:id) => integer(),
          required(:size) => non_neg_integer(),
          required(:object_key) => String.t() | nil,
          required(:sha256) => binary() | nil,
          optional(:account) => Ecto.UUID.t()
        }

  @doc "Every shelf there is."
  @spec shelves() :: [shelf()]
  def shelves, do: workspaces() ++ [:photos]

  @doc "What the operator is told a shelf is called (a workspace's slug holds no space)."
  @spec name(shelf()) :: String.t()
  def name(%Scope{slug: slug}), do: slug
  def name(:photos), do: "people's photos"

  @doc "Every workspace, soft-deleted ones too (their files are still rows), oldest first."
  @spec workspaces() :: [Scope.t()]
  def workspaces do
    Repo.query!("SELECT id::text, slug FROM workspaces ORDER BY inserted_at, id", []).rows
    |> Enum.map(fn [id, slug] -> Scope.of(id, slug) end)
  end

  @doc "Up to `limit` of the shelf's files held in `store`, after the id `after_id`, by id."
  @spec held_in(shelf(), :database | :s3, integer(), pos_integer()) :: [row()]
  def held_in(:photos, store, after_id, limit) do
    Repo.query!(
      "SELECT id, size, object_key, sha256, user_id::text FROM user_photos WHERE store = $1 AND id > $2 " <>
        "ORDER BY id LIMIT $3",
      [Atom.to_string(store), after_id, limit]
    ).rows
    |> Enum.map(fn [id, size, key, sha256, account] ->
      %{id: id, size: size, object_key: key, sha256: sha256, account: account}
    end)
  end

  def held_in(scope, store, after_id, limit) do
    query!(
      scope,
      "SELECT id, size, object_key, sha256 FROM files WHERE workspace_id = $W AND store = $1 AND id > $2 " <>
        "ORDER BY id LIMIT $3",
      [Atom.to_string(store), after_id, limit]
    ).rows
    |> Enum.map(fn [id, size, key, sha256] -> %{id: id, size: size, object_key: key, sha256: sha256} end)
  end

  @doc "How many of the shelf's files each store holds: `%{database: n, s3: n}`."
  @spec counts(shelf()) :: %{database: non_neg_integer(), s3: non_neg_integer()}
  def counts(:photos), do: counted(Repo.query!("SELECT store, count(*) FROM user_photos GROUP BY store", []))

  def counts(scope),
    do: counted(query!(scope, "SELECT store, count(*) FROM files WHERE workspace_id = $W GROUP BY store", []))

  defp counted(%{rows: rows}) do
    found = Map.new(rows, fn [store, n] -> {store, n} end)
    %{database: Map.get(found, "database", 0), s3: Map.get(found, "s3", 0)}
  end

  @doc """
  The row now names the object `key` and holds no bytes (and keeps the
  bytes' `sha256`): only while it still holds its own bytes (`:ok`;
  `:changed` when something else moved it first).
  """
  @spec point_to_bucket(shelf(), integer(), String.t(), binary()) :: :ok | :changed
  def point_to_bucket(:photos, id, key, sha256) do
    Repo.query!(
      "UPDATE user_photos SET store = 's3', object_key = $2, sha256 = $3, bytes = NULL " <>
        "WHERE id = $1 AND store = 'database'",
      [id, key, sha256]
    )
    |> pointed()
  end

  def point_to_bucket(scope, id, key, sha256) do
    query!(
      scope,
      "UPDATE files SET store = 's3', object_key = $2, sha256 = $3, bytes = NULL " <>
        "WHERE workspace_id = $W AND id = $1 AND store = 'database'",
      [id, key, sha256]
    )
    |> pointed()
  end

  defp pointed(%{num_rows: 1}), do: :ok
  defp pointed(%{num_rows: 0}), do: :changed

  @doc "Every object key the shelf's rows name (the sweep's list of what is not an orphan)."
  @spec keys(shelf()) :: [String.t()]
  def keys(:photos),
    do: Repo.query!("SELECT object_key FROM user_photos WHERE object_key IS NOT NULL", []).rows |> List.flatten()

  def keys(scope) do
    query!(scope, "SELECT object_key FROM files WHERE workspace_id = $W AND object_key IS NOT NULL", []).rows
    |> List.flatten()
  end

  @doc "Whether the shelf still has the row `id` (a photo is replaced, a logo's file deleted, while a mover reads it)."
  @spec there?(shelf(), integer()) :: boolean()
  def there?(:photos, id), do: Repo.query!("SELECT 1 FROM user_photos WHERE id = $1", [id]).num_rows == 1

  def there?(scope, id),
    do: query!(scope, "SELECT 1 FROM files WHERE workspace_id = $W AND id = $1", [id]).num_rows == 1

  @doc "How many files are held in the bucket across the instance (the doctor's check)."
  @spec in_bucket_count() :: non_neg_integer()
  def in_bucket_count do
    shelves() |> Enum.map(&counts(&1).s3) |> Enum.sum()
  end
end
