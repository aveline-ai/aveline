defmodule AvelineWeb.Chat.SocketTest do
  @moduledoc """
  The tenancy proof's socket and wake-up isolation (the v2 brief,
  "Tenancy and its proof"): a workspace's topics are its members' alone
  (at join, and again before every push), what happens in one workspace
  is never pushed to another's page, and one workspace's messages never
  wake another's agent. A sign-out and a role taken end the channel.
  """
  use AvelineWeb.ChatCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3]

  alias Aveline.Chat.Store

  defp socket_of(user) do
    token = Aveline.SignIn.Secrets.token()
    :ok = Aveline.Accounts.Sessions.create(user.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())

    {:ok, socket} =
      Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{"token" => token}})

    {socket, token}
  end

  setup do
    a_owner = account("aown")
    b_owner = account("bown")
    a = workspace(a_owner, "a")
    b = workspace(b_owner, "b")
    %{a: a, b: b, a_owner: a_owner, b_owner: b_owner, a_key: deployer(a), b_key: deployer(b)}
  end

  test "a socket needs a live session" do
    assert Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{}}) == :error

    assert Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{"token" => "nope"}}) ==
             :error
  end

  test "only a member joins a workspace's lobby and threads", ctx do
    thread = person_thread(ctx.a, ctx.a_owner)
    {mine, _} = socket_of(ctx.a_owner)
    {theirs, _} = socket_of(ctx.b_owner)

    assert {:ok, _, _} = subscribe_and_join(mine, "w:#{ctx.a.id}:lobby", %{})
    assert {:ok, _, _} = subscribe_and_join(mine, "w:#{ctx.a.id}:t:#{thread}", %{})

    for topic <- ["w:#{ctx.a.id}:lobby", "w:#{ctx.a.id}:t:#{thread}", "w:#{ctx.b.id}:t:#{thread}", "w:nonsense:lobby"] do
      assert {:error, %{reason: "unmatched topic"}} = subscribe_and_join(theirs, topic, %{}), topic
    end

    # A's thread id under B's workspace is no thread of B's.
    {b_socket, _} = socket_of(ctx.b_owner)
    assert {:error, _} = subscribe_and_join(b_socket, "w:#{ctx.b.id}:t:#{thread}", %{})
  end

  test "what happens in one workspace is never pushed to another's page", ctx do
    {a_socket, _} = socket_of(ctx.a_owner)
    {:ok, _, _} = subscribe_and_join(a_socket, "w:#{ctx.a.id}:lobby", %{})

    person_thread(ctx.b, ctx.b_owner, "in B")
    thread(ctx.b, ctx.b_key)
    refute_push "activity", _

    person_thread(ctx.a, ctx.a_owner, "in A")
    assert_push "activity", %{"title" => "in A"}
  end

  test "a doc or a tag written in one workspace is said to its own members' pages alone", ctx do
    {a_socket, _} = socket_of(ctx.a_owner)
    {:ok, _, _} = subscribe_and_join(a_socket, "w:#{ctx.a.id}:lobby", %{})
    who = fn user -> {:person, user.id, :owner} end
    doc = %{"title" => "Note", "body" => "b", "why" => "w"}
    tag = %{"slug" => "ops", "description" => "Ops"}

    {:ok, _} = Aveline.Docs.create_json(ctx.b.scope, who.(ctx.b_owner), doc)
    {:ok, _} = Aveline.Docs.create_tag_json(ctx.b.scope, who.(ctx.b_owner), tag)
    refute_push "activity", _

    {:ok, _} = Aveline.Docs.create_json(ctx.a.scope, who.(ctx.a_owner), doc)
    assert_push "activity", %{"kind" => "doc", "slug" => "note", "version" => 1}
    {:ok, _} = Aveline.Docs.create_tag_json(ctx.a.scope, who.(ctx.a_owner), tag)
    assert_push "activity", %{"kind" => "docs"} = said
    assert said == %{"kind" => "docs"}
  end

  test "one workspace's messages never wake another's agent", ctx do
    :ok = Store.Broadcasts.subscribe_inbox(ctx.a.scope)
    person_thread(ctx.b, ctx.b_owner, "for B's agent")
    refute_received :aveline_inbox

    person_thread(ctx.a, ctx.a_owner, "for A's agent")
    assert_received :aveline_inbox
    Store.Broadcasts.unsubscribe_inbox(ctx.a.scope)
  end

  test "an agent's waiting inbox wakes for its own workspace only", ctx do
    waiting = Task.async(fn -> agent_get(ctx.a, ctx.a_key, "/inbox?after=0&wait=2") |> ok!() end)
    # B's message comes and goes; A's wakes the wait.
    person_thread(ctx.b, ctx.b_owner, "for B")
    person_thread(ctx.a, ctx.a_owner, "for A")
    %{"messages" => messages} = Task.await(waiting, 5_000)
    assert Enum.map(messages, & &1["text"]) == ["for A"]
  end

  test "a sign-out ends the channel at its next push", ctx do
    {socket, token} = socket_of(ctx.a_owner)
    {:ok, _, joined} = subscribe_and_join(socket, "w:#{ctx.a.id}:lobby", %{})
    Process.unlink(joined.channel_pid)
    ref = Process.monitor(joined.channel_pid)

    :ok = Aveline.Accounts.Sessions.revoke(Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())
    person_thread(ctx.a, ctx.a_owner, "after")
    assert_receive {:DOWN, ^ref, :process, _, _}, 1_000
  end

  test "a role taken ends the channel at its next push", ctx do
    member = member!(ctx.a, account("m"), "member")
    {socket, _} = socket_of(member)
    {:ok, _, joined} = subscribe_and_join(socket, "w:#{ctx.a.id}:lobby", %{})
    Process.unlink(joined.channel_pid)
    ref = Process.monitor(joined.channel_pid)

    unmember!(ctx.a, member)
    person_thread(ctx.a, ctx.a_owner, "after")
    assert_receive {:DOWN, ^ref, :process, _, _}, 1_000
  end
end
