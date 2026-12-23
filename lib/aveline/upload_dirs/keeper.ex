defmodule Aveline.UploadDirs.Keeper do
  @moduledoc """
  Marks this boot's upload directory as a running Aveline's, keeps the
  mark fresh, and at start removes the directories earlier boots left
  (`Aveline.UploadDirs`, which decides; this module reads the disk and
  removes). Where plug keeps its directory is plug's own business
  (`:persistent_term.get(Plug.Upload)`): if it is not where 1.21 puts it,
  nothing is marked and nothing removed
  (test/aveline/upload_dirs_test.exs pins the shape).
  """

  use GenServer

  require Logger

  alias Aveline.UploadDirs

  @spec start_link(term()) :: GenServer.on_start()
  def start_link(_), do: GenServer.start_link(__MODULE__, :ok, name: __MODULE__)

  @doc "This boot's upload directory, if plug has one where it is expected."
  @spec own_root() :: String.t() | nil
  def own_root do
    case :persistent_term.get(Plug.Upload, nil) do
      [root | _] when is_binary(root) -> if UploadDirs.root_name?(Path.basename(root)), do: root
      _ -> nil
    end
  end

  @doc "Write, or touch, the mark in `root`."
  @spec mark(String.t()) :: :ok | {:error, term()}
  def mark(root) do
    path = Path.join(root, UploadDirs.marker())
    if File.regular?(path), do: File.touch(path), else: File.write(path, "", [:exclusive])
  end

  @doc """
  Remove the earlier boots' directories beside `root` whose servers are
  gone at `now` (epoch seconds). The paths removed.
  """
  @spec sweep(String.t(), integer()) :: [String.t()]
  def sweep(root, now) do
    temp = Path.dirname(root)
    own = Path.basename(root)

    with {:ok, %File.Stat{uid: uid}} <- File.lstat(root),
         {:ok, names} <- File.ls(temp) do
      for name <- names,
          UploadDirs.root_name?(name),
          path = Path.join(temp, name),
          UploadDirs.removable?(seen(path, name), own, uid, now),
          match?({:ok, _}, File.rm_rf(path)),
          do: path
    else
      _ -> []
    end
  end

  defp seen(path, name) do
    case File.lstat(path, time: :posix) do
      {:ok, %File.Stat{type: type, uid: uid}} ->
        marker =
          case File.lstat(Path.join(path, UploadDirs.marker()), time: :posix) do
            {:ok, %File.Stat{type: marker_type, mtime: mtime}} -> %{type: marker_type, mtime: mtime}
            _ -> nil
          end

        %{name: name, type: type, uid: uid, marker: marker}

      _ ->
        %{name: name, type: :gone, uid: -1, marker: nil}
    end
  end

  @impl true
  def init(:ok) do
    root = own_root()
    if root, do: mark(root)
    {:ok, root, {:continue, :sweep}}
  end

  @impl true
  def handle_continue(:sweep, nil), do: {:noreply, nil}

  def handle_continue(:sweep, root) do
    case sweep(root, System.os_time(:second)) do
      [] -> :ok
      removed -> Logger.info("upload directories of #{length(removed)} earlier boot(s) removed")
    end

    Process.send_after(self(), :beat, UploadDirs.beat_ms())
    {:noreply, root}
  end

  @impl true
  def handle_info(:beat, root) when is_binary(root) do
    mark(root)
    Process.send_after(self(), :beat, UploadDirs.beat_ms())
    {:noreply, root}
  end

  def handle_info(_other, root), do: {:noreply, root}
end
