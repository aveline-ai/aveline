defmodule Aveline.ThreadArchiveMigrationTest do
  @moduledoc """
  The archive card's and the thread record's migration, read from its
  source (a deadlock with a live request cannot be staged in a test's one
  transaction): it only adds tables (expand-only: the release still
  serving never reads them), it alters no table a request writes, its
  foreign keys name the tables they lock in one order (`workspaces`,
  `users`, `agents`, `threads`, `messages`), and it gives up on a lock it
  cannot take soon. Then the tables as built: scoped, their references
  composite, one live card a thread, what each delete does, and that
  nothing of them is an approval's.
  """
  use Aveline.DataCase, async: true

  @path "priv/repo/migrations/20261225000000_thread_archive.exs"

  defp source, do: File.read!(@path)

  defp up do
    [_, up] = String.split(source(), "def up do", parts: 2)
    up |> String.split("def down do", parts: 2) |> hd()
  end

  test "it gives up on a lock it cannot take soon" do
    assert source() =~ "SET LOCAL lock_timeout TO '5s'"
  end

  test "expand-only: it adds two tables and alters none that a request writes" do
    up = up()
    refute up =~ "alter table("
    refute up =~ ~r/\bdrop\b/i
    refute up =~ "remove "

    altered = ~r/ALTER TABLE (\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) |> Enum.uniq()
    assert altered == ["archive_cards", "thread_records"]
    assert ~r/create table\(:(\w+)/ |> Regex.scan(up) |> Enum.map(&List.last/1) == ~w(archive_cards thread_records)
  end

  test "the locks its foreign keys take are in one order: agents, threads, then messages" do
    named = ~r/REFERENCES (\w+)/ |> Regex.scan(up()) |> Enum.map(&List.last/1)
    assert named == ~w(agents threads messages messages messages agents threads)
  end

  test "the tables are there, each scoped, every reference composite, and what a delete does" do
    for table <- ~w(archive_cards thread_records) do
      assert Repo.query!(
               "SELECT is_nullable FROM information_schema.columns WHERE table_name = $1 AND column_name = 'workspace_id'",
               [table]
             ).rows == [["NO"]]
    end

    keys =
      Repo.query!(
        "SELECT conname, pg_get_constraintdef(oid) FROM pg_constraint " <>
          "WHERE contype = 'f' AND conrelid IN ('archive_cards'::regclass, 'thread_records'::regclass) ORDER BY conname",
        []
      ).rows
      |> Map.new(fn [name, definition] -> {name, definition} end)

    assert keys["archive_cards_thread_id_fkey"] ==
             "FOREIGN KEY (workspace_id, thread_id) REFERENCES threads(workspace_id, id) ON DELETE CASCADE"

    assert keys["archive_cards_message_id_fkey"] ==
             "FOREIGN KEY (workspace_id, message_id) REFERENCES messages(workspace_id, id) ON DELETE CASCADE"

    assert keys["archive_cards_request_message_id_fkey"] ==
             "FOREIGN KEY (workspace_id, request_message_id) REFERENCES messages(workspace_id, id) ON DELETE SET NULL (request_message_id)"

    assert keys["archive_cards_answer_message_id_fkey"] ==
             "FOREIGN KEY (workspace_id, answer_message_id) REFERENCES messages(workspace_id, id) ON DELETE SET NULL (answer_message_id)"

    assert keys["archive_cards_filled_agent_id_fkey"] ==
             "FOREIGN KEY (workspace_id, filled_agent_id) REFERENCES agents(workspace_id, id) ON DELETE SET NULL (filled_agent_id)"

    assert keys["thread_records_thread_id_fkey"] ==
             "FOREIGN KEY (workspace_id, thread_id) REFERENCES threads(workspace_id, id) ON DELETE CASCADE"

    assert keys["thread_records_written_agent_fkey"] ==
             "FOREIGN KEY (workspace_id, written_agent) REFERENCES agents(workspace_id, id) ON DELETE SET NULL (written_agent)"

    for key <- ~w(archive_cards_workspace_id_fkey thread_records_workspace_id_fkey) do
      assert keys[key] =~ "REFERENCES workspaces(id) ON DELETE CASCADE"
    end

    for key <-
          ~w(archive_cards_asked_by_fkey archive_cards_answered_by_fkey thread_records_written_user_fkey thread_records_archived_by_fkey) do
      assert keys[key] =~ "REFERENCES users(id) ON DELETE SET NULL"
    end

    assert map_size(keys) == 13
  end

  test "one live card a thread: the unique index the doors stand on" do
    assert [[definition]] =
             Repo.query!("SELECT indexdef FROM pg_indexes WHERE indexname = 'archive_cards_one_live'", []).rows

    assert definition =~ "UNIQUE INDEX"
    assert definition =~ "(workspace_id, thread_id)"
    assert definition =~ "'checking'"
    assert definition =~ "'ready'"
    assert definition =~ "'not_ready'"
    refute definition =~ "'archived'"
  end

  test "every new column may be null but the keys, the state and the times of making: nothing to backfill" do
    required =
      Repo.query!(
        "SELECT table_name || '.' || column_name FROM information_schema.columns " <>
          "WHERE table_name IN ('archive_cards', 'thread_records') AND is_nullable = 'NO' ORDER BY 1",
        []
      ).rows
      |> List.flatten()

    assert required ==
             ~w(archive_cards.id archive_cards.inserted_at archive_cards.message_id archive_cards.state
                archive_cards.thread_id archive_cards.workspace_id thread_records.questions thread_records.thread_id
                thread_records.updated_at thread_records.workspace_id)
  end

  test "a card's states are its own, and no column of either table is an approval's" do
    [[check]] =
      Repo.query!("SELECT pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'archive_cards_state'", []).rows

    for state <- ~w(checking ready not_ready archived kept cancelled withdrawn), do: assert(check =~ "'#{state}'")
    for word <- ~w(approved declined pending spent), do: refute(check =~ word)

    columns =
      Repo.query!(
        "SELECT column_name FROM information_schema.columns WHERE table_name IN ('archive_cards', 'thread_records')",
        []
      ).rows
      |> List.flatten()

    refute Enum.any?(columns, &(&1 =~ "approv" or &1 =~ "ref" or &1 =~ "spent"))
  end

  test "no check counts characters: the rules count what a person counts, the database only bytes, and loosely" do
    refute up() =~ "char_length"
    # Above anything the rules accept: 600 characters are at most 2,400 bytes;
    # eight questions (or five open things) of 160 are at most 5,200.
    assert Aveline.Chat.Archive.Rules.max_summary() * 4 <= 4000
    assert Aveline.Chat.Archive.Rules.max_questions() * (Aveline.Chat.Archive.Rules.max_question() * 4 + 4) <= 16_000
    assert Aveline.Chat.Archive.Rules.max_open() * (Aveline.Chat.Archive.Rules.max_open_item() * 4 + 4) <= 16_000
  end
end
