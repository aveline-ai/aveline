defmodule Aveline.LogoMigrationsTest do
  @moduledoc """
  The order the logo's and the default workspace's migrations take their
  locks in (read from their source: a deadlock with a live request cannot
  be staged in a test's one transaction). A message with an image locks
  its author's row in `users` and then writes `files`; a migration that
  held `files` and then waited for `users` could wait on that post while
  the post waited on it. So: `users` is altered in a migration of its
  own that runs first, and the logo's migration touches `files` last.
  """
  use ExUnit.Case, async: true

  @dir "priv/repo/migrations"

  defp up(path) do
    [_, up] = path |> File.read!() |> String.split("def up do", parts: 2)
    up |> String.split("def down do", parts: 2) |> hd()
  end

  defp at(source, text) do
    case :binary.match(source, text) do
      {at, _} -> at
      :nomatch -> flunk("#{inspect(text)} is not in the migration")
    end
  end

  test "the account's column is a migration of its own, run before the logo's, and neither holds both tables" do
    assert [default, logos] = @dir |> File.ls!() |> Enum.filter(&String.starts_with?(&1, "20261217")) |> Enum.sort()
    assert default =~ "default_workspace"
    assert logos =~ "workspace_logos"

    default = up(Path.join(@dir, default))
    logos = up(Path.join(@dir, logos))

    assert default =~ "alter table(:users)"
    refute default =~ "files"
    refute logos =~ "alter table(:users)"
    refute logos =~ "ALTER TABLE users"
  end

  test "the logo's migration locks the tables it references first and `files` last" do
    logos = up(Path.join(@dir, "20261217000001_workspace_logos.exs"))
    files = at(logos, "ALTER TABLE files")

    for earlier <- ["create table(:workspace_logos", "references(:users", "references(:workspaces"] do
      assert at(logos, earlier) < files, earlier
    end

    assert at(logos, "REFERENCES files") > files
  end

  test "both give up on a lock they cannot take soon" do
    for file <- ["20261217000000_default_workspace.exs", "20261217000001_workspace_logos.exs"] do
      assert File.read!(Path.join(@dir, file)) =~ "SET LOCAL lock_timeout TO '5s'"
    end
  end
end
