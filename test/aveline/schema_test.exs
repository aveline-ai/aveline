defmodule Aveline.SchemaTest do
  @moduledoc """
  The tenancy proof's schema test (the v2 brief, "Tenancy and its proof"):
  every table but the global ones has a non-null `workspace_id`, a key
  that holds it, and every foreign key from one workspace table to
  another names `workspace_id` too, so a row pointing into another
  workspace cannot exist.
  """
  use Aveline.DataCase, async: true

  @global ~w(schema_migrations users login_tokens code_strikes sessions workspaces memberships user_photos)

  defp tables do
    Repo.query!("SELECT tablename FROM pg_tables WHERE schemaname = 'public' ORDER BY tablename", []).rows
    |> List.flatten()
  end

  test "every table but the global ones has a non-null workspace_id" do
    scoped = tables() -- @global
    assert "messages" in scoped and "agents" in scoped

    for table <- scoped do
      assert Repo.query!(
               "SELECT is_nullable FROM information_schema.columns " <>
                 "WHERE table_schema = 'public' AND table_name = $1 AND column_name = 'workspace_id'",
               [table]
             ).rows == [["NO"]],
             "#{table} has no non-null workspace_id"
    end
  end

  test "every workspace table has a unique key that holds workspace_id" do
    for table <- tables() -- @global do
      keys =
        Repo.query!(
          "SELECT pg_get_indexdef(i.indexrelid) FROM pg_index i JOIN pg_class c ON c.oid = i.indrelid " <>
            "WHERE c.relname = $1 AND i.indisunique AND pg_get_indexdef(i.indexrelid) LIKE '%(workspace_id%'",
          [table]
        ).rows

      assert keys != [], "#{table} has no unique key starting with workspace_id"
    end
  end

  test "every foreign key between workspace tables names workspace_id" do
    scoped = tables() -- @global

    fks =
      Repo.query!(
        "SELECT c.relname, p.relname, pg_get_constraintdef(k.oid) FROM pg_constraint k " <>
          "JOIN pg_class c ON c.oid = k.conrelid JOIN pg_class p ON p.oid = k.confrelid WHERE k.contype = 'f'",
        []
      ).rows

    between = for [child, parent, def] <- fks, child in scoped and parent in scoped, do: {child, parent, def}
    assert length(between) >= 15

    for {child, parent, def} <- between do
      assert def =~ ~r/^FOREIGN KEY \(workspace_id, \w+\) REFERENCES #{parent}\(workspace_id, id\)/,
             "#{child} -> #{parent}: #{def}"
    end
  end
end
