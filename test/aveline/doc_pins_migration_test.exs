defmodule Aveline.DocPinsMigrationTest do
  @moduledoc """
  The doc and view pins' migration, read from its source (a deadlock with a
  live request cannot be staged in a test's one transaction): it only adds
  tables, takes the locks its foreign keys need in one fixed order
  (`workspaces`, `users`, `docs`, `doc_views`), and gives up on a lock it
  cannot take soon.
  """
  use Aveline.DataCase, async: true

  @path "priv/repo/migrations/20261221000000_doc_and_view_pins.exs"

  defp up do
    [_, up] = @path |> File.read!() |> String.split("def up do", parts: 2)
    up |> String.split("def down do", parts: 2) |> hd()
  end

  test "it gives up on a lock it cannot take soon" do
    assert File.read!(@path) =~ "SET LOCAL lock_timeout TO '5s'"
  end

  test "expand-only: it adds two tables and alters no other" do
    up = up()
    refute up =~ ~r/\balter table\(|\bdrop\b|\bremove\b/
    assert ~r/create table\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ~w(doc_pins view_pins)
    assert ~r/ALTER TABLE (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ~w(doc_pins view_pins)
    assert ~r/create index\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ~w(doc_pins view_pins)
  end

  test "the tables it names, in the order it locks them" do
    named =
      ~r/references\(:(\w+)|REFERENCES (\w+)/
      |> Regex.scan(up())
      |> Enum.map(&List.last/1)
      |> Enum.uniq()

    assert named == ~w(workspaces users docs doc_views)
  end

  test "whatever a pin names, gone, takes it along" do
    for table <- ~w(doc_pins view_pins) do
      keys =
        Repo.query!(
          "SELECT pg_get_constraintdef(k.oid) FROM pg_constraint k JOIN pg_class c ON c.oid = k.conrelid " <>
            "WHERE c.relname = $1 AND k.contype = 'f'",
          [table]
        ).rows
        |> List.flatten()

      assert length(keys) == 3
      assert Enum.all?(keys, &(&1 =~ "ON DELETE CASCADE")), table
    end
  end
end
