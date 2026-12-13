defmodule Aveline.Files.Mover do
  @moduledoc """
  Moves the files that exist from one store to the other, for the
  operator (`Aveline.Release.move_files/1`; docs/deploy.md, "File
  storage"). Workspace by workspace, in batches of `batch` rows by id,
  one file at a time with a pause of `pause_ms` after each (the instance
  may be one shared CPU, serving people while this runs).

  Into the bucket, each file: read its bytes from the row, put them under
  a fresh key, read the object back and compare size and sha256
  (`Aveline.Files.Rules.same_copy?/2`), and only then switch the row to
  name the object and drop its bytes (and only if the row still holds
  them). Back into the database: read the object (capped at the row's
  size, and of that size), write the bytes into the row, read the row
  back and compare, then delete the object.

  The first failure stops the run (the bucket is down or wrong: going on
  would only fail again), deleting the object it had just put, and says
  why; every file moved before it stays moved. The state is the rows
  themselves (`files.store`), so a run that stopped, or was killed, is
  resumed by running it again: it starts from what is left.
  """

  require Logger

  alias Aveline.Files.{Bucket, Database, Rules, S3, Store}

  @type direction :: :s3 | :database

  @type stop :: %{workspace: String.t(), file_id: integer(), reason: term()}

  @type report :: %{moved: non_neg_integer(), stopped: stop() | nil}

  @doc "How many files each store holds, per workspace (the dry run): `[{slug, %{database: n, s3: n}}]`."
  @spec plan() :: [{String.t(), %{database: non_neg_integer(), s3: non_neg_integer()}}]
  def plan, do: for(scope <- Store.workspaces(), do: {scope.slug, Store.counts(scope)})

  @doc """
  Move every file not yet in `direction`'s store into it. Options:
  `batch` (rows read at once, default 20), `pause_ms` (after each file,
  default 250), `say` (a function given one line per workspace moved).
  """
  @spec run(Bucket.t(), direction(), keyword()) :: report()
  def run(%Bucket{} = bucket, direction, opts \\ []) when direction in [:s3, :database] do
    batch = Keyword.get(opts, :batch, 20)
    pause = Keyword.get(opts, :pause_ms, 250)
    say = Keyword.get(opts, :say, fn _ -> :ok end)
    from = if direction == :s3, do: :database, else: :s3

    Enum.reduce_while(Store.workspaces(), %{moved: 0, stopped: nil}, fn scope, report ->
      case workspace(bucket, scope, from, %{batch: batch, pause: pause}, 0, 0) do
        {:done, 0} ->
          {:cont, report}

        {:done, n} ->
          say.("#{scope.slug}: #{n} moved")
          {:cont, %{report | moved: report.moved + n}}

        {:stopped, n, stop} ->
          if n > 0, do: say.("#{scope.slug}: #{n} moved")
          {:halt, %{report | moved: report.moved + n, stopped: stop}}
      end
    end)
  end

  defp workspace(bucket, scope, from, opts, after_id, moved) do
    case Store.held_in(scope, from, after_id, opts.batch) do
      [] ->
        {:done, moved}

      rows ->
        rows
        |> Enum.reduce_while({:ok, moved, after_id}, fn row, {:ok, n, _} ->
          case move(bucket, scope, from, row) do
            :ok ->
              if opts.pause > 0, do: Process.sleep(opts.pause)
              {:cont, {:ok, n + 1, row.id}}

            # Moved by someone else since the batch was read: not ours to count.
            :changed ->
              {:cont, {:ok, n, row.id}}

            {:error, reason} ->
              {:halt, {:stopped, n, %{workspace: scope.slug, file_id: row.id, reason: reason}}}
          end
        end)
        |> case do
          {:ok, n, last} -> workspace(bucket, scope, from, opts, last, n)
          {:stopped, n, stop} -> {:stopped, n, stop}
        end
    end
  end

  # Into the bucket: put, read back and compare, then switch the row.
  defp move(bucket, scope, :database, row) do
    {:ok, key} = Rules.object_key(scope.workspace_id, Ecto.UUID.generate())

    with {:ok, bytes} <- Database.get({scope, row.id}, row.size),
         original = Rules.fingerprint(bytes),
         :ok <- S3.put({bucket, key}, bytes) do
      result =
        with {:ok, copy} <- S3.get({bucket, key}, row.size),
             true <- Rules.same_copy?(original, copy) || {:error, :copy_differs} do
          Store.point_to_bucket(scope, row.id, key, elem(original, 1))
        end

      # The object is kept only when the row now names it.
      if result != :ok, do: drop(bucket, key)
      result
    end
  end

  # Back into the database: read and check, write the row, read it back,
  # then delete the object.
  defp move(bucket, scope, :s3, %{object_key: key} = row) do
    with {:ok, bytes} <- S3.get({bucket, key}, row.size),
         {:ok, bytes} <- Rules.check_read(row.size, row.sha256, bytes),
         original = Rules.fingerprint(bytes),
         :ok <- Database.put({scope, row.id}, bytes),
         {:ok, copy} <- Database.get({scope, row.id}, row.size),
         true <- Rules.same_copy?(original, copy) || {:error, :copy_differs} do
      drop(bucket, key)
    end
  end

  defp drop(bucket, key) do
    case S3.delete({bucket, key}) do
      :ok -> :ok
      {:error, reason} -> Logger.warning("files: #{key} is an orphan (#{inspect(reason)}); the sweep lists it")
    end

    :ok
  end

  @doc """
  The bucket's objects under `w/` that no row names and that are more
  than an hour old (`Aveline.Files.Rules.orphan?/3`): left by a delete
  that failed, or by a workspace removed by hand. With `delete: true`,
  deleted. `{:ok, keys}` or `{:error, reason}` from the bucket.
  """
  @spec orphans(Bucket.t(), DateTime.t(), boolean()) :: {:ok, [String.t()]} | {:error, S3.reason()}
  def orphans(bucket, now, delete?) do
    named = Store.workspaces() |> Enum.flat_map(&Store.keys/1) |> MapSet.new()

    with {:ok, objects} <- list_all(bucket, nil, []) do
      found = for o <- objects, Rules.orphan?(o, named, now), do: o.key
      if delete?, do: Enum.each(found, &drop(bucket, &1))
      {:ok, found}
    end
  end

  defp list_all(bucket, token, acc) do
    case S3.list(bucket, "w/", token) do
      {:ok, page, nil} -> {:ok, acc ++ page}
      {:ok, page, next} -> list_all(bucket, next, acc ++ page)
      {:error, reason} -> {:error, reason}
    end
  end
end
