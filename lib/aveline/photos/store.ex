defmodule Aveline.Photos.Store do
  @moduledoc """
  The store of people's photos (`user_photos`: one row an account at
  most, the same in every workspace they are in). Rows only (IO). An
  account's photo is read by its owner (`own/2`) or through a workspace
  the person is in now (`in_workspace/3`: scope first, the membership in
  the same statement as the photo); never by its version alone.

  A change is one transaction under the account's row, so two at once
  take turns and leave one photo. What a change replaced is handed back
  (its key in the bucket), for the door to delete the object
  (`Aveline.Files.forget/2`).
  """

  alias Aveline.Chat.Scope
  alias Aveline.Chat.Store, as: Chat
  alias Aveline.Repo

  @typedoc "A photo's version: its row's id, never used again."
  @type version :: pos_integer()

  @typedoc "A photo as `Aveline.Files.fetch/2` reads one."
  @type stored :: map()

  @columns "p.id, p.size, p.bytes, p.store, p.object_key, p.sha256"

  @doc "The account's photo's version, or nil for none."
  @spec version(Ecto.UUID.t()) :: version() | nil
  def version(user_id) do
    case Repo.query!("SELECT id FROM user_photos WHERE user_id = $1::text::uuid", [user_id]).rows do
      [[id]] -> id
      [] -> nil
    end
  end

  @doc "The account's own photo under the version it has now."
  @spec own(Ecto.UUID.t(), version()) :: stored() | nil
  def own(user_id, version) do
    Repo.query!("SELECT #{@columns} FROM user_photos p WHERE p.user_id = $1::text::uuid AND p.id = $2", [
      user_id,
      version
    ]).rows
    |> one()
  end

  @doc "The photo of someone who is in this workspace now, under the version it has now."
  @spec in_workspace(Scope.t(), Ecto.UUID.t(), version()) :: stored() | nil
  def in_workspace(%Scope{} = scope, user_id, version) do
    Chat.query!(
      scope,
      "SELECT #{@columns} FROM memberships ms JOIN user_photos p ON p.user_id = ms.user_id " <>
        "WHERE ms.workspace_id = $W AND ms.user_id = $1::text::uuid AND p.id = $2",
      [user_id, version]
    ).rows
    |> one()
  end

  defp one([[id, size, bytes, store, key, sha256]]),
    do: %{
      id: id,
      content_type: "image/jpeg",
      size: size,
      bytes: bytes,
      store: store,
      object_key: key,
      sha256: sha256
    }

  defp one([]), do: nil

  @doc """
  The account's photo is `upload` now: its version, and the bucket keys of
  the photo it replaced. `{:error, :not_found}` when the account is gone.
  """
  @spec set(Ecto.UUID.t(), map(), DateTime.t()) :: {:ok, {version(), [String.t()]}} | {:error, :not_found}
  def set(user_id, upload, now) do
    Repo.transaction(fn ->
      lock!(user_id)
      {_gone, keys} = delete(user_id)

      [[id]] =
        Repo.query!(
          "INSERT INTO user_photos (user_id, size, bytes, store, object_key, sha256, inserted_at) " <>
            "VALUES ($1::text::uuid, $2, $3, $4, $5, $6, $7) RETURNING id",
          [user_id, byte_size(upload.bytes)] ++ held(upload) ++ [:crypto.hash(:sha256, upload.bytes), now]
        ).rows

      {id, keys}
    end)
  end

  @doc "The account has no photo now: whether it had one, and that one's keys in the bucket."
  @spec remove(Ecto.UUID.t()) :: {:ok, {boolean(), [String.t()]}} | {:error, :not_found}
  def remove(user_id) do
    Repo.transaction(fn ->
      lock!(user_id)
      delete(user_id)
    end)
  end

  @doc """
  `tell` with the photo the account has now and the workspaces it is in
  now, holding the account's row: two changes at once tell in turns, and
  each tells what is there when its turn comes, so what is told last is
  what there is.
  """
  @spec telling(Ecto.UUID.t(), (version() | nil, [Scope.t()] -> term())) :: :ok
  def telling(user_id, tell) do
    {:ok, _} =
      Repo.transaction(fn ->
        Repo.query!("SELECT 1 FROM users WHERE id = $1::text::uuid FOR NO KEY UPDATE", [user_id])
        tell.(version(user_id), workspaces(user_id))
      end)

    :ok
  end

  defp workspaces(user_id) do
    Repo.query!(
      "SELECT w.id::text, w.slug FROM memberships ms JOIN workspaces w ON w.id = ms.workspace_id " <>
        "WHERE ms.user_id = $1::text::uuid AND w.deleted_at IS NULL ORDER BY w.id",
      [user_id]
    ).rows
    |> Enum.map(fn [id, slug] -> Scope.of(id, slug) end)
  end

  defp delete(user_id) do
    rows =
      Repo.query!("DELETE FROM user_photos WHERE user_id = $1::text::uuid RETURNING object_key", [user_id]).rows
      |> List.flatten()

    {rows != [], Enum.filter(rows, &is_binary/1)}
  end

  # The account's row for the transaction. NO KEY: an insert that
  # references the account (a message) does not wait for it.
  defp lock!(user_id) do
    case Repo.query!("SELECT 1 FROM users WHERE id = $1::text::uuid FOR NO KEY UPDATE", [user_id]).num_rows do
      1 -> :ok
      0 -> Repo.rollback(:not_found)
    end
  end

  # In the bucket when `Aveline.Files.keep/4` put the bytes there (the row
  # names the object), else in the row.
  defp held(%{object_key: key}) when is_binary(key), do: [nil, "s3", key]
  defp held(%{bytes: bytes}), do: [bytes, "database", nil]
end
