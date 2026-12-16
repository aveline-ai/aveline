defmodule Aveline.Files.Rules do
  @moduledoc """
  Pure: data in, data out. Where a file's bytes go and whether what came
  back is the file (docs/deploy.md, "File storage"):

    * `placement/1`: from the instance's setting, the database or the bucket;
    * `object_key/2`: a file's name in the bucket, scoped by whose it is
      and unguessable (a random UUID the caller draws), never the name
      the file was uploaded with: `w/<workspace uuid>/<uuid>`, and a
      person's photo, which is of no workspace, `u/<account uuid>/<uuid>`;
    * `check_read/3`: bytes read back are the file only at the size and
      the sha256 its row records (a row from before the digest was kept:
      the size alone);
    * `same_copy?/2`: a copy is the file when its size and sha256 match
      (the mover's read-back check);
    * `orphan?/3`: an object in the bucket that no row names, old enough
      that no upload in flight can be about to name it (the sweep).
  """

  alias Aveline.Files.{Bucket, Setting}

  @typedoc "Whose a file is: a workspace's, or an account's own."
  @type owner :: {:workspace, Ecto.UUID.t()} | {:account, Ecto.UUID.t()}

  @typedoc "A file's size and sha256: what a copy must match."
  @type fingerprint :: {non_neg_integer(), binary()}

  @typedoc "Why bytes read back are not the file."
  @type read_refusal :: {:wrong_size, expected :: non_neg_integer(), got :: non_neg_integer()} | :wrong_digest

  @doc "Where a new file's bytes go."
  @spec placement(Setting.t()) :: :database | {:s3, Bucket.t()}
  def placement(%Setting{store: :database}), do: :database
  def placement(%Setting{store: :s3, bucket: %Bucket{} = bucket}), do: {:s3, bucket}

  @doc """
  A file's key in the bucket: its owner's id, then `token` (a random
  UUID drawn at the edge). Both must be UUIDs: nothing a person typed
  ever reaches a key.
  """
  @spec object_key(owner(), Ecto.UUID.t()) :: {:ok, String.t()} | :error
  def object_key({kind, id}, token) when kind in [:workspace, :account] do
    if uuid?(id) and uuid?(token), do: {:ok, prefix(kind) <> "#{id}/#{token}"}, else: :error
  end

  @doc "Every prefix this app writes under: what the sweep lists."
  @spec prefixes() :: [String.t()]
  def prefixes, do: [prefix(:workspace), prefix(:account)]

  defp prefix(:workspace), do: "w/"
  defp prefix(:account), do: "u/"

  @doc "The key prefix of one workspace's files."
  @spec workspace_prefix(Ecto.UUID.t()) :: String.t()
  def workspace_prefix(workspace_id), do: "w/#{workspace_id}/"

  @doc "Whether `key` is a key this app writes (`object_key/2`'s shape)."
  @spec our_key?(String.t()) :: boolean()
  def our_key?(key) do
    case String.split(key, "/") do
      [kind, id, token] when kind in ["w", "u"] -> uuid?(id) and uuid?(token)
      _ -> false
    end
  end

  @doc "Bytes read back for a row of `size` bytes with digest `sha256` (nil: not kept): the file, or why not."
  @spec check_read(non_neg_integer(), binary() | nil, binary()) :: {:ok, binary()} | {:error, read_refusal()}
  def check_read(size, _sha256, bytes) when byte_size(bytes) != size,
    do: {:error, {:wrong_size, size, byte_size(bytes)}}

  def check_read(_size, nil, bytes), do: {:ok, bytes}

  def check_read(_size, sha256, bytes) do
    if :crypto.hash(:sha256, bytes) == sha256, do: {:ok, bytes}, else: {:error, :wrong_digest}
  end

  @doc "A file's fingerprint: its size and sha256."
  @spec fingerprint(binary()) :: fingerprint()
  def fingerprint(bytes), do: {byte_size(bytes), :crypto.hash(:sha256, bytes)}

  @doc "Whether `copy` is the file `original` fingerprints."
  @spec same_copy?(fingerprint(), binary()) :: boolean()
  def same_copy?(original, copy), do: fingerprint(copy) == original

  @doc """
  Whether an object in the bucket is an orphan: one of ours, named by no
  row, and last written more than an hour before `now` (an upload puts
  its objects before its row is written: a younger one may be in flight).
  """
  @spec orphan?(%{key: String.t(), last_modified: DateTime.t()}, MapSet.t(String.t()), DateTime.t()) :: boolean()
  def orphan?(%{key: key, last_modified: modified}, named, now) do
    our_key?(key) and not MapSet.member?(named, key) and DateTime.diff(now, modified, :second) > 3600
  end

  defp uuid?(value) when is_binary(value), do: match?({:ok, _}, Ecto.UUID.cast(value)) and byte_size(value) == 36
  defp uuid?(_), do: false
end
