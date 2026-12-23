defmodule Aveline.UploadDirsTest do
  @moduledoc """
  The upload directories earlier boots left: which may be removed
  (`Aveline.UploadDirs`, pure), and that only those are
  (`Aveline.UploadDirs.Keeper`), on a temp root of the test's own.
  """
  use ExUnit.Case, async: true

  alias Aveline.UploadDirs
  alias Aveline.UploadDirs.Keeper

  @now 2_000_000_000
  @own "plug-AAAAAAAA"
  @stale @now - UploadDirs.stale_s() - 1

  defp seen(fields),
    do:
      Map.merge(%{name: "plug-BBBBBBBB", type: :directory, uid: 501, marker: %{type: :regular, mtime: @stale}}, fields)

  test "a name is plug's when it is plug- and eight of its characters" do
    for name <- ["plug-AAAAAAAA", "plug-a_b-C1d2"], do: assert(UploadDirs.root_name?(name), name)

    for name <- [
          "plug-1699",
          "plug-AAAAAAA",
          "plug-AAAAAAAAA",
          "plug-AAAA/AAA",
          "xplug-AAAAAAAA",
          "plug-AAAAAAAA\n",
          "PLUG-AAAAAAAA",
          ""
        ],
        do: refute(UploadDirs.root_name?(name), inspect(name))
  end

  test "removable: ours, marked, and its mark not touched for longer than a running server leaves it" do
    assert UploadDirs.removable?(seen(%{}), @own, 501, @now)

    for {why, fields} <- [
          {"this boot's own", %{name: @own}},
          {"not named as plug names them", %{name: "plug-1699"}},
          {"a link", %{type: :symlink}},
          {"a file", %{type: :regular}},
          {"another user's", %{uid: 502}},
          {"no mark: another program's, or an older Aveline's", %{marker: nil}},
          {"a mark that is a link", %{marker: %{type: :symlink, mtime: @stale}}},
          {"a mark that is a directory", %{marker: %{type: :directory, mtime: @stale}}},
          {"a mark at the edge: a server that may still run",
           %{marker: %{type: :regular, mtime: @now - UploadDirs.stale_s()}}},
          {"a mark just touched", %{marker: %{type: :regular, mtime: @now}}},
          {"a mark from a clock ahead", %{marker: %{type: :regular, mtime: @now + 60}}}
        ] do
      refute UploadDirs.removable?(seen(fields), @own, 501, @now), why
    end
  end

  test "a running server touches its mark many times before it would be stale" do
    assert UploadDirs.stale_s() * 1000 >= 10 * UploadDirs.beat_ms()
  end

  describe "on disk" do
    setup do
      temp = Path.join(System.tmp_dir!(), "avl-upload-dirs-#{System.unique_integer([:positive])}")
      File.mkdir_p!(temp)
      on_exit(fn -> File.rm_rf!(temp) end)
      %{temp: temp, own: Path.join(temp, @own)}
    end

    defp dir(temp, name, marked_at) do
      path = Path.join(temp, name)
      File.mkdir_p!(Path.join(path, "plug-1234"))
      File.write!(Path.join([path, "plug-1234", "multipart-1"]), "an upload")

      if marked_at do
        marker = Path.join(path, UploadDirs.marker())
        File.write!(marker, "")
        File.touch!(marker, marked_at)
      end

      path
    end

    test "only the stale marked ones beside this boot's go, with what is in them", %{temp: temp, own: own} do
      dir(temp, @own, @stale)
      dead = dir(temp, "plug-DEADDEAD", @stale)
      dead_too = dir(temp, "plug-DEAD_-01", @now - 86_400)
      alive = dir(temp, "plug-ALIVE001", @now - 30)
      unmarked = dir(temp, "plug-UNMARKED", nil)
      old_layout = dir(temp, "plug-1699", @stale)
      other = dir(temp, "other-AAAAAAAA", @stale)

      # A link named as one of plug's, to a directory elsewhere that is marked and stale.
      elsewhere = dir(temp, "elsewhere", @stale)
      link = Path.join(temp, "plug-LINKLINK")
      File.ln_s!(elsewhere, link)

      # A file named as one.
      File.write!(Path.join(temp, "plug-FILEFILE"), "x")

      assert Enum.sort(Keeper.sweep(own, @now)) == Enum.sort([dead, dead_too])
      refute File.exists?(dead)
      refute File.exists?(dead_too)

      for kept <- [own, alive, unmarked, old_layout, other, elsewhere, link, Path.join(temp, "plug-FILEFILE")],
          do: assert(File.exists?(kept), kept)

      assert File.read!(Path.join([elsewhere, "plug-1234", "multipart-1"])) == "an upload"
      assert File.read!(Path.join([own, "plug-1234", "multipart-1"])) == "an upload"
      assert Keeper.sweep(own, @now) == []
    end

    test "a mark is written once and touched after; a directory that is gone marks nothing", %{temp: temp, own: own} do
      File.mkdir_p!(own)
      marker = Path.join(own, UploadDirs.marker())
      assert Keeper.mark(own) == :ok
      File.touch!(marker, 1_000)
      assert Keeper.mark(own) == :ok
      assert File.stat!(marker, time: :posix).mtime > 1_000
      assert {:error, _} = Keeper.mark(Path.join(temp, "plug-GONEGONE"))
      refute File.exists?(Path.join(temp, "plug-GONEGONE"))
      assert Keeper.sweep(Path.join(temp, "plug-GONEGONE"), @now) == []
    end
  end

  test "this server's own directory is where plug 1.21 puts it, private, and marked fresh" do
    root = Keeper.own_root()

    assert is_binary(root),
           "plug keeps its upload directory elsewhere now: read Aveline.UploadDirs.Keeper.own_root/0 again"

    assert [^root | _] = :persistent_term.get(Plug.Upload)
    assert UploadDirs.root_name?(Path.basename(root))
    assert Bitwise.band(File.stat!(root).mode, 0o777) == 0o700

    {:ok, upload} = Plug.Upload.random_file("avl")
    assert String.starts_with?(upload, root <> "/")

    marker = File.lstat!(Path.join(root, UploadDirs.marker()), time: :posix)
    assert marker.type == :regular
    assert System.os_time(:second) - marker.mtime <= UploadDirs.stale_s()

    refute UploadDirs.removable?(
             %{name: Path.basename(root), type: :directory, uid: 0, marker: marker},
             "plug-OTHEROTH",
             0,
             System.os_time(:second)
           )
  end
end
