defmodule Aveline.FrozenMigrationTest do
  @moduledoc """
  The first production deploy freezes the one migration (docs/deploy.md,
  "Upgrades"; AGENTS.md): from then on every schema change is a new
  migration, never an edit of a migration a real database has run. The
  freeze is a marker, `priv/repo/FROZEN`, holding the sha256 (hex) of
  `20261215000000_create_aveline.exs` as it shipped; while the marker
  exists, this test fails on any edit of that file. Until the first
  deploy there is no marker, and the file is edited in place.
  """
  use ExUnit.Case, async: true

  @first "priv/repo/migrations/20261215000000_create_aveline.exs"
  @marker "priv/repo/FROZEN"

  @doc false
  def check(marker_path, migration_path) do
    case File.read(marker_path) do
      {:error, :enoent} ->
        :not_frozen

      {:ok, recorded} ->
        now = :crypto.hash(:sha256, File.read!(migration_path)) |> Base.encode16(case: :lower)
        if String.trim(recorded) == now, do: :frozen_and_unchanged, else: {:edited_after_freeze, now}
    end
  end

  test "a frozen first migration is never edited" do
    case check(@marker, @first) do
      :not_frozen ->
        :ok

      :frozen_and_unchanged ->
        :ok

      {:edited_after_freeze, _} ->
        flunk("#{@first} changed after it was frozen (#{@marker}): add a new migration instead")
    end
  end

  @tag :tmp_dir
  test "the check sees what it guards", %{tmp_dir: dir} do
    migration = Path.join(dir, "m.exs")
    marker = Path.join(dir, "FROZEN")
    File.write!(migration, "the schema")
    assert check(marker, migration) == :not_frozen

    File.write!(marker, (:crypto.hash(:sha256, "the schema") |> Base.encode16(case: :lower)) <> "\n")
    assert check(marker, migration) == :frozen_and_unchanged

    File.write!(migration, "the schema, edited")
    assert {:edited_after_freeze, _} = check(marker, migration)
  end
end
