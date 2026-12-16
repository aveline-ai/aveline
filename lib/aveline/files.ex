defmodule Aveline.Files do
  @moduledoc """
  Where a file's bytes are written and read from: the one place the
  chat's and the photos' doors go through (docs/deploy.md, "File storage"), handed the
  instance's setting as data (`Aveline.Settings.files/0`, read by the
  door). `Aveline.Files.Rules` decides; `Aveline.Files.Database` and
  `Aveline.Files.S3` are the two stores.

  **Writing** (`keep/4`): the images have passed every check
  (`Aveline.Chat.Uploads`) before this is called. With the bucket, each
  image is put first, under a fresh key (`Rules.object_key/2`); a put
  that fails refuses the post (`:images_unavailable`, a sentence the
  person reads), deletes what was put, and writes no row. Then the post
  runs with each image carrying its key; when the post is refused (its
  budget, a lost thread) or raises, the objects it carried are deleted.
  A delete that fails leaves an orphan no row names: logged, private,
  and listed and deleted by the sweep (`Aveline.Release.sweep_files/1`).
  So a row never names an object that was not written.

  **Reading** (`load/2`): a row says where its bytes are; the bucket's
  copy is read whole, capped at the row's size, and must be that size
  and (rows written since the digest is kept) that sha256.
  A file the bucket cannot give back is an error the operator sees (a
  500 and a log line), never a different file.
  """

  require Logger

  alias Aveline.Chat.Scope
  alias Aveline.Files.{Rules, S3, Setting}

  @typedoc "An image as the chat writes it; `object_key` set when its bytes went to the bucket."
  @type upload :: %{
          required(:content_type) => String.t(),
          required(:width) => pos_integer(),
          required(:height) => pos_integer(),
          required(:bytes) => binary(),
          optional(:object_key) => String.t()
        }

  @doc """
  Put `uploads`' bytes where `setting` says, as `owner`'s (a workspace,
  or an account: a person's photo), then run `post` with them
  (each carrying its `object_key` when in the bucket). `post`'s answer,
  or `{:error, :images_unavailable}` when the bucket did not take them.
  """
  @spec keep(Setting.t(), Scope.t() | {:account, Ecto.UUID.t()}, [upload()], ([upload()] -> result)) ::
          result | {:error, :images_unavailable}
        when result: term()
  def keep(setting, %Scope{workspace_id: id}, uploads, post), do: keep_as(setting, {:workspace, id}, uploads, post)
  def keep(setting, {:account, _id} = owner, uploads, post), do: keep_as(setting, owner, uploads, post)

  defp keep_as(_setting, _owner, [], post), do: post.([])

  defp keep_as(setting, owner, uploads, post) do
    case Rules.placement(setting) do
      :database -> post.(uploads)
      {:s3, bucket} -> keep_in_bucket(bucket, owner, uploads, post)
    end
  end

  defp keep_in_bucket(bucket, owner, uploads, post) do
    case put_all(bucket, owner, uploads, []) do
      {:ok, placed} ->
        try do
          case post.(placed) do
            {:error, _} = refused ->
              discard(bucket, placed)
              refused

            answer ->
              answer
          end
        rescue
          e ->
            discard(bucket, placed)
            reraise e, __STACKTRACE__
        end

      {:error, put} ->
        discard(bucket, put)
        {:error, :images_unavailable}
    end
  end

  defp put_all(_bucket, _owner, [], done), do: {:ok, Enum.reverse(done)}

  defp put_all(bucket, owner, [upload | rest], done) do
    {:ok, key} = Rules.object_key(owner, Ecto.UUID.generate())

    case S3.put({bucket, key}, upload.bytes) do
      :ok ->
        put_all(bucket, owner, rest, [Map.put(upload, :object_key, key) | done])

      {:error, reason} ->
        Logger.warning("files: a put to the bucket failed (#{inspect(reason)}); the post is refused")
        {:error, done}
    end
  end

  defp discard(bucket, placed) do
    for %{object_key: key} <- placed do
      case S3.delete({bucket, key}) do
        :ok -> :ok
        {:error, reason} -> Logger.warning("files: #{key} is an orphan (#{inspect(reason)}); the sweep lists it")
      end
    end

    :ok
  end

  @doc """
  Objects whose rows are gone (a logo or a photo replaced or removed):
  deleted from the bucket. One that cannot be deleted is an orphan no row
  names: logged, and the sweep's to list.
  """
  @spec forget(Setting.t(), [String.t()]) :: :ok
  def forget(_setting, []), do: :ok

  def forget(%Setting{bucket: nil}, keys) do
    Logger.warning("files: #{length(keys)} object(s) left in a bucket that is not configured")
    :ok
  end

  def forget(%Setting{bucket: bucket}, keys), do: discard(bucket, Enum.map(keys, &%{object_key: &1}))

  @doc """
  A stored file (`Aveline.Chat.Store.Files.image/3`) with its bytes, read
  from wherever its row says. Raises when the bucket cannot give them
  back as the row records them.
  """
  @spec load(Setting.t(), map()) :: map()
  def load(setting, %{id: id} = stored) do
    case fetch(setting, stored) do
      {:ok, loaded} ->
        loaded

      {:error, :no_bucket} ->
        raise("file #{id} is in the bucket, and no bucket is configured (docs/deploy.md, \"File storage\")")

      {:error, reason} ->
        raise "file #{id} could not be read from the bucket: #{inspect(reason)}"
    end
  end

  @doc """
  `load/2` with the reason as data, for a caller whose file may rightly
  be gone from the bucket (a workspace's logo, replaced while it was
  being read): `{:error, :not_found}` when the bucket has no such object.
  """
  @spec fetch(Setting.t(), map()) :: {:ok, map()} | {:error, :no_bucket | term()}
  def fetch(_setting, %{store: "database", bytes: bytes} = stored) when is_binary(bytes), do: {:ok, stored}
  def fetch(%Setting{bucket: nil}, %{store: "s3"}), do: {:error, :no_bucket}

  def fetch(%Setting{bucket: bucket}, %{store: "s3", size: size, object_key: key} = stored) do
    with {:ok, bytes} <- S3.get({bucket, key}, size),
         {:ok, bytes} <- Rules.check_read(size, stored.sha256, bytes) do
      {:ok, %{stored | bytes: bytes}}
    end
  end
end
