defmodule AvelineWeb.Workshop.ChannelTest do
  @moduledoc """
  The Workshop's channel: a role-holder joins the lobby and a thread and
  hears its messages; a guest, an account with no role, a view and a
  thread that is not there are answered what a topic with no channel is
  answered; a revoked or signed-out account's open channel leaves.

  Ported from the Workshop's `Workshop.ChannelTest` onto
  `AvelineWeb.WorkspaceChannel`. Dropped: the operator role tasks
  (`Workshop.Release.grant/revoke`, `Workshop.Roles.tell_role_changed`:
  v2's roles are memberships, managed in PR 7) and the read-only "view"
  session (v2 has none). A revoked member's channel leaves at its next
  push or minute's check (the Workshop's role-changed broadcast arrives
  with PR 7's membership doors).
  """
  use AvelineWeb.WorkshopCase, async: false

  import Phoenix.ChannelTest

  alias Aveline.Chat.{Member, People}

  defp join_as(nil, topic),
    do: AvelineWeb.UserSocket |> socket(nil, %{}) |> subscribe_and_join(AvelineWeb.WorkspaceChannel, topic)

  defp join_as(user_id, topic), do: user_id |> user_socket() |> subscribe_and_join(AvelineWeb.WorkspaceChannel, topic)

  defp member_of(user_id), do: %Member{user_id: user_id, role: String.to_existing_atom(member_role(user_id))}

  test "a role-holder joins and hears a thread's new messages, and the lobby's lines" do
    member = account("member")
    thread = WStore.create_thread("Live", member.id)
    assert {:ok, _, _} = join_as(member.id, lobby_topic())
    assert {:ok, _, _} = join_as(member.id, thread_topic(thread.id))

    m = text(thread.id, nil, "Built.")
    People.announce_message(scope(), thread, m, nil)
    assert_push "message", %{"id" => id, "body" => "Built.", "author" => %{"kind" => "agent"}}
    assert id == m.id

    assert_push "activity", %{
      "thread_id" => tid,
      "kind" => "text",
      "preview" => %{"agent" => true}
    }

    assert tid == thread.id
  end

  test "a reader's own lobby hears their marks move (read), and nobody else's does" do
    member = account("member")
    other = account("member")
    thread = WStore.create_thread("Marks", member.id)
    m = text(thread.id, nil, "Built.")
    assert {:ok, _, _} = join_as(member.id, lobby_topic())
    assert {:ok, _, _} = join_as(member.id, thread_topic(thread.id))

    {:ok, _} =
      People.read_json(scope(), member_of(member.id), "#{thread.id}", %{"message_id" => m.id})

    assert_push "read", %{"thread_ids" => [tid]}
    assert tid == thread.id
    # Only once: the thread's own channel does not carry it.
    refute_push "read", _

    {:ok, _} =
      People.read_json(scope(), member_of(other.id), "#{thread.id}", %{"message_id" => m.id})

    refute_push "read", _
  end

  test "a guest, an account with no role, a view and a thread that is not there are unmatched" do
    plain = account(nil)
    member = account("member")
    thread = WStore.create_thread("Hidden", member.id)
    unmatched = {:error, %{reason: "unmatched topic"}}
    assert join_as(nil, lobby_topic()) == unmatched
    assert join_as(plain.id, lobby_topic()) == unmatched
    assert join_as(plain.id, thread_topic(thread.id)) == unmatched
    assert join_as(member.id, thread_topic(999_999)) == unmatched
  end

  test "a revoked member's open channel leaves at its next push" do
    member = account("member")
    assert {:ok, _, socket} = join_as(member.id, lobby_topic())
    Process.unlink(socket.channel_pid)
    ref = Process.monitor(socket.channel_pid)
    {:ok, _} = revoke(member.name)
    WStore.announce({:lobby, Aveline.Chat.Json.object([{"kind", "status"}])})
    assert_receive {:DOWN, ^ref, :process, _, _}, 2000
  end

  test "a signed-out browser's channel leaves at its next push" do
    member = account("member")
    thread = WStore.create_thread("Out", member.id)
    assert {:ok, _, socket} = join_as(member.id, thread_topic(thread.id))
    Process.unlink(socket.channel_pid)
    ref = Process.monitor(socket.channel_pid)
    Aveline.Repo.query!("UPDATE sessions SET revoked_at = now() WHERE user_id = $1::text::uuid", [member.id])

    WStore.announce({:thread, thread.id, "status", Aveline.Chat.Json.object([{"kind", "status"}])})

    assert_receive {:DOWN, ^ref, :process, _, _}, 2000
    refute_received %Phoenix.Socket.Message{event: "status"}
  end
end
