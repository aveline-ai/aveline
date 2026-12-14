defmodule Aveline.SkillsMigrationTest do
  @moduledoc """
  The skills' migration, read from its source (a deadlock with a live
  request cannot be staged in a test's one transaction): it only adds
  tables (expand-only: the release still serving never reads them), it
  alters no table a request writes, it takes the locks its foreign keys
  need in one fixed order (`workspaces`, `users`, `agents`, then its own
  tables), and it gives up on a lock it cannot take soon.
  """
  use Aveline.DataCase, async: true

  @path "priv/repo/migrations/20261218000000_skills.exs"

  defp source, do: File.read!(@path)

  defp up do
    [_, up] = String.split(source(), "def up do", parts: 2)
    up |> String.split("def down do", parts: 2) |> hd()
  end

  defp at(source, text) do
    case :binary.match(source, text) do
      {at, _} -> at
      :nomatch -> flunk("#{inspect(text)} is not in the migration")
    end
  end

  test "it gives up on a lock it cannot take soon" do
    assert source() =~ "SET LOCAL lock_timeout TO '5s'"
  end

  test "expand-only: it adds tables and alters none that a request writes" do
    up = up()
    refute up =~ "alter table("
    refute up =~ ~r/\bdrop\b/i
    refute up =~ "remove "

    altered = ~r/ALTER TABLE (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) |> Enum.uniq()
    assert altered == ["skill_syncs", "skills"]

    assert ~r/create table\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) ==
             ~w(skill_syncs skills skill_sync_requests)
  end

  test "the locks its foreign keys take are in one order: workspaces, users, agents, then its own tables" do
    up = up()

    [syncs, skills, requests] =
      for table <- ~w(skill_syncs skills skill_sync_requests), do: at(up, "create table(:#{table},")

    # Within the first table (the only one that names all three): workspaces, users, agents.
    first = binary_part(up, syncs, skills - syncs)
    assert at(first, "references(:workspaces") < at(first, "references(:users")
    assert at(first, "references(:users") < at(first, "REFERENCES agents")

    # No later table names `agents`, and each names `workspaces` before `users`.
    rest = binary_part(up, skills, byte_size(up) - skills)
    refute rest =~ "agents"
    last = binary_part(up, requests, byte_size(up) - requests)
    assert at(last, "references(:workspaces") < at(last, "references(:users")

    # Its own tables are referenced only after they exist.
    assert at(up, "REFERENCES skill_syncs") > skills
  end

  test "the tables are there, each scoped, and the request's id is drawn from the messages' sequence" do
    for table <- ~w(skill_syncs skills skill_sync_requests) do
      assert Repo.query!(
               "SELECT is_nullable FROM information_schema.columns WHERE table_name = $1 AND column_name = 'workspace_id'",
               [table]
             ).rows == [["NO"]]
    end

    assert [[default]] =
             Repo.query!(
               "SELECT column_default FROM information_schema.columns " <>
                 "WHERE table_name = 'skill_sync_requests' AND column_name = 'id'",
               []
             ).rows

    assert default =~ "nextval('messages_id_seq'"
  end
end
