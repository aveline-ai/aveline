defmodule Aveline.Files.Database do
  @moduledoc """
  File bytes in their own row (`files.bytes`, `store = 'database'`): the
  default, Postgres alone. Rows only (IO); scope first, every statement
  carries `workspace_id`. The same four functions as `Aveline.Files.S3`,
  on a place `{scope, file id}`; `put` and `get` (what the mover uses) on
  `{:photos, id}` too, a person's photo (`user_photos`):

      put(place, bytes)    the row holds `bytes` and says so (`store`
                           'database', no `object_key`): the mover's way back
      get(place, cap)      the row's bytes, refused past `cap`
      delete(place)        the row goes (its message keeps its words)
      exists?(place)       whether the row holds its bytes

  A new file's row and bytes are written with its message, in the
  message's transaction (`Aveline.Chat.Store.Messages.post/2`), not here.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope
  alias Aveline.Repo

  @type place :: {Scope.t(), integer()}
  @type photo :: {:photos, integer()}

  @spec put(place() | photo(), binary()) :: :ok | {:error, :not_found}
  def put({:photos, id}, bytes) when is_binary(bytes) do
    Repo.query!(
      "UPDATE user_photos SET bytes = $2, store = 'database', object_key = NULL WHERE id = $1 AND size = $3",
      [id, bytes, byte_size(bytes)]
    )
    |> written()
  end

  def put({scope, id}, bytes) when is_binary(bytes) do
    query!(
      scope,
      "UPDATE files SET bytes = $2, store = 'database', object_key = NULL " <>
        "WHERE workspace_id = $W AND id = $1 AND size = $3",
      [id, bytes, byte_size(bytes)]
    )
    |> written()
  end

  defp written(%{num_rows: 1}), do: :ok
  defp written(%{num_rows: 0}), do: {:error, :not_found}

  @spec get(place() | photo(), non_neg_integer()) :: {:ok, binary()} | {:error, :not_found | :too_big}
  def get({:photos, id}, cap),
    do: Repo.query!("SELECT size, bytes FROM user_photos WHERE id = $1 AND store = 'database'", [id]) |> held(cap)

  def get({scope, id}, cap) do
    query!(
      scope,
      "SELECT size, bytes FROM files WHERE workspace_id = $W AND id = $1 AND store = 'database'",
      [id]
    )
    |> held(cap)
  end

  defp held(%{rows: rows}, cap) do
    case rows do
      [[size, _]] when size > cap -> {:error, :too_big}
      [[_, bytes]] when is_binary(bytes) -> {:ok, bytes}
      _ -> {:error, :not_found}
    end
  end

  @spec delete(place()) :: :ok
  def delete({scope, id}) do
    query!(scope, "DELETE FROM files WHERE workspace_id = $W AND id = $1", [id])
    :ok
  end

  @spec exists?(place()) :: {:ok, boolean()}
  def exists?({scope, id}) do
    {:ok,
     query!(
       scope,
       "SELECT 1 FROM files WHERE workspace_id = $W AND id = $1 AND store = 'database' AND bytes IS NOT NULL",
       [id]
     ).num_rows == 1}
  end
end
