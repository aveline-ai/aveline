defmodule AvelineWeb.Chat.MeChannelTest do
  @moduledoc """
  An account's own channel (docs/api.md, "Live"): told where its bell may
  have changed, for everything the bell counts and in both directions, by
  name of the workspace and nothing more; nobody else's, none of a
  workspace the person is not in, none once signed out.
  """
  use AvelineWeb.ChatCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3]

  setup do
    Aveline.Limiter.reset()
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "live")
    member!(ws, member, "member")
    theirs = workspace(account("oth"), "theirs")
    key = deployer(ws)
    %{owner: owner, member: member, ws: ws, theirs: theirs, key: key, thread: thread(ws, key)}
  end

  defp socket_of(user) do
    token = Aveline.SignIn.Secrets.token()
    :ok = Aveline.Accounts.Sessions.create(user.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())

    {:ok, socket} =
      Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{"token" => token}})

    socket
  end

  # The channel of `user`, told what it heard as soon as it is asked.
  defp me(user) do
    {:ok, _, channel} = subscribe_and_join(socket_of(user), "me", %{})
    Process.unlink(channel.channel_pid)
    channel
  end

  # What the channel says for `act`: the slugs named, or none. Its own timer
  # may come first, so every hint of the act's is taken. Only its own: every
  # channel of a test pushes to the test, and another's timer (400 ms at
  # most after it heard) would else be taken for this one's.
  defp looks(channel, act) do
    act.()

    for _ <- 1..2 do
      send(channel.channel_pid, :gathered)
      :sys.get_state(channel.channel_pid)
    end

    said(channel.join_ref, []) |> Enum.uniq()
  end

  defp said(ref, slugs) do
    receive do
      %Phoenix.Socket.Message{event: "look", join_ref: ^ref, payload: payload} ->
        assert Map.keys(payload) == ["workspaces"]
        said(ref, slugs ++ payload["workspaces"])
    after
      0 -> slugs
    end
  end

  test "each thing the bell counts, as it comes and as it goes", ctx do
    %{ws: ws, owner: owner, member: member, key: key, thread: thread} = ctx
    channel = me(member)
    here = [ws.slug]

    assert looks(channel, fn ->
             agent_post(ws, key, "/messages", %{"thread_id" => thread, "text" => "News"}) |> ok!()
           end) ==
             here

    last = (person_get(ws, member, "/threads/#{thread}") |> ok!())["messages"] |> List.last()

    assert looks(channel, fn ->
             person_post(ws, member, "/threads/#{thread}/read", %{"message_id" => last["id"]}) |> ok!()
           end) == here

    assert looks(channel, fn ->
             person_post(ws, owner, "/threads/#{thread}/messages", %{"text" => "@#{member.name} look"}) |> ok!()
           end) == here

    assert looks(channel, fn -> person_post(ws, member, "/threads/#{thread}/messages", %{"text" => "Done"}) |> ok!() end) ==
             here

    mine = (person_get(ws, member, "/threads/#{thread}") |> ok!())["messages"] |> List.last()

    assert looks(channel, fn ->
             person_post(ws, owner, "/messages/#{mine["id"]}/react", %{"reaction" => "up"}) |> ok!()
           end) ==
             here

    assert looks(channel, fn -> person_post(ws, owner, "/threads/#{thread}/archive") |> ok!() end) == here
  end

  test "an owner's: a card, its answer on another device, and agents' entries, read alone too", ctx do
    %{ws: ws, owner: owner, member: member, key: key, thread: thread} = ctx
    channel = me(owner)
    card_id = fn -> card(ws, key, thread, "deploy-1") end
    here = [ws.slug]
    assert looks(channel, fn -> send(self(), {:card, card_id.()}) end) == here
    assert_received {:card, id}

    assert looks(channel, fn -> person_post(ws, owner, "/messages/#{id}/answer", %{"answer" => "approve"}) |> ok!() end) ==
             here

    assert looks(channel, fn -> person_post(ws, member, "/agents/requests") |> ok!() end) == here

    %{"items" => items} = person_get(ws, owner, "/bell") |> ok!()
    entry = Enum.find(items, &(&1["kind"] != "workshop"))
    read = %{"items" => [%{"subject" => entry["subject"], "at_ms" => entry["latest_ms"]}]}
    assert looks(channel, fn -> person_post(ws, owner, "/bell/read", read) |> ok!() end) == here
  end

  test "a rename is told to the pages there, and asks no bell", ctx do
    channel = me(ctx.owner)
    theirs = me(ctx.member)
    {:ok, _, _lobby} = subscribe_and_join(socket_of(ctx.owner), "w:#{ctx.ws.id}:lobby", %{})

    assert looks(channel, fn ->
             :ok = Aveline.Workspaces.Live.tell_renamed(ctx.member.id, Aveline.Workspaces.places_of(ctx.member.id))
             assert_push "activity", %{"kind" => "members"}
           end) == []

    assert looks(theirs, fn -> :ok end) == []
  end

  test "a person removed with their agent's key: the owners' bells are asked, elsewhere and in the workspace itself",
       ctx do
    person_post(ctx.ws, ctx.member, "/agents/requests") |> ok!()
    %{"requests" => [%{"id" => id}]} = person_get(ctx.ws, ctx.owner, "/agents") |> ok!()
    person_post(ctx.ws, ctx.owner, "/agents/requests/#{id}/approve") |> ok!()
    person_post(ctx.ws, ctx.member, "/agents/reveal") |> ok!()
    unread = fn -> (person_get(ctx.ws, ctx.owner, "/bell") |> ok!())["unread"] end
    before = unread.()
    channel = me(ctx.owner)
    {:ok, _, _lobby} = subscribe_and_join(socket_of(ctx.owner), "w:#{ctx.ws.id}:lobby", %{})

    assert looks(channel, fn ->
             person_post(ctx.ws, ctx.member, "/leave") |> ok!()
             # What the bell of a page in the workspace asks for (BellTest).
             assert_push "activity", %{"kind" => "agents"}
           end) == [ctx.ws.slug]

    assert unread.() == before + 1
  end

  describe "a role changed" do
    # An agent's entry waits for the owners: the member's own count follows their role.
    setup ctx do
      other = account("ask")
      member!(ctx.ws, other, "member")
      person_post(ctx.ws, other, "/agents/requests") |> ok!()
      %{other: other}
    end

    defp role(ctx, role),
      do: person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => role}) |> ok!()

    defp operator(act),
      do: assert(ExUnit.CaptureIO.capture_io(fn -> assert act.() == :ok end) =~ "Done")

    test "is told to that person alone, made an owner or no longer one, by an owner or the operator", ctx do
      mine = me(ctx.member)
      unread = fn -> (person_get(ctx.ws, ctx.member, "/bell") |> ok!())["unread"] end
      before = unread.()

      for {act, count} <- [
            {fn -> role(ctx, "owner") end, before + 1},
            {fn -> role(ctx, "member") end, before},
            {fn -> operator(fn -> Aveline.Release.grant(ctx.ws.slug, ctx.member.name, "owner", write: true) end) end,
             before + 1},
            {fn -> operator(fn -> Aveline.Release.grant(ctx.ws.slug, ctx.member.name, "member", write: true) end) end,
             before}
          ] do
        assert looks(mine, act) == [ctx.ws.slug]
        assert unread.() == count
      end

      others = me(ctx.other)
      assert looks(others, fn -> role(ctx, "owner") end) == []
    end

    test "the operator's revoke: the owners' bells are asked, and the one put out is told once, for their badge", ctx do
      owner = me(ctx.owner)
      revoke = fn -> operator(fn -> Aveline.Release.revoke(ctx.ws.slug, ctx.member.name, write: true) end) end
      assert looks(owner, revoke) == [ctx.ws.slug]

      put_out = me(ctx.other)

      assert looks(put_out, fn ->
               operator(fn -> Aveline.Release.revoke(ctx.ws.slug, ctx.other.name, write: true) end)
             end) == [ctx.ws.slug]

      assert looks(put_out, fn -> thread(ctx.ws, ctx.key, "After") end) == []
    end
  end

  test "what no bell of theirs counts says nothing: another's talk, a tag of somebody else, a pin, a rename", ctx do
    %{ws: ws, owner: owner, member: member, key: key, thread: thread} = ctx
    third = account("thi")
    member!(ws, third, "member")
    channel = me(member)

    assert looks(channel, fn -> person_post(ws, owner, "/threads/#{thread}/messages", %{"text" => "Hi"}) |> ok!() end) ==
             []

    assert looks(channel, fn ->
             person_post(ws, owner, "/threads/#{thread}/messages", %{"text" => "@#{third.name} look"}) |> ok!()
           end) == []

    assert looks(channel, fn -> person_post(ws, member, "/threads/#{thread}/pin") |> ok!() end) == []
    assert looks(channel, fn -> agent_post(ws, key, "/threads/#{thread}/title", %{"title" => "New"}) |> ok!() end) == []
  end

  test "a photo changed, or somebody joining, says nothing", ctx do
    channel = me(ctx.member)
    photo = {:lobby, %{"kind" => "photo", "user_id" => ctx.owner.id, "photo" => 7}}
    assert looks(channel, fn -> Aveline.Chat.Store.Broadcasts.announce(ctx.ws.scope, photo) end) == []

    %{"token" => token} = person_post(ctx.ws, ctx.owner, "/invites") |> ok!()
    joiner = signed_in(account("joi"))

    assert looks(channel, fn ->
             Phoenix.ConnTest.dispatch(joiner, @endpoint, :post, "/papi/invites/#{token}/accept", nil) |> ok!()
           end) == []
  end

  test "nothing of a workspace they are not in, and of one they were removed from nothing more", ctx do
    channel = me(ctx.member)
    assert looks(channel, fn -> thread(ctx.theirs, deployer(ctx.theirs)) end) == []

    say = fn -> agent_post(ctx.ws, ctx.key, "/messages", %{"thread_id" => ctx.thread, "text" => "x"}) |> ok!() end
    assert looks(channel, say) == [ctx.ws.slug]

    # Put out: named this once, for the badge to go, and nothing after.
    assert looks(channel, fn ->
             say.()
             unmember!(ctx.ws, ctx.member)
           end) == [ctx.ws.slug]

    assert looks(channel, say) == []
    assert Process.alive?(channel.channel_pid)
  end

  test "put out with nothing said: named at once by the door, else within the minute; once", ctx do
    channel = me(ctx.member)

    remove = fn ->
      Phoenix.ConnTest.dispatch(
        signed_in(ctx.owner),
        @endpoint,
        :delete,
        papi(ctx.ws) <> "/members/#{ctx.member.id}",
        nil
      )
    end

    assert looks(channel, fn -> remove.() |> ok!() end) == [ctx.ws.slug]

    member!(ctx.ws, ctx.member, "member")
    send(channel.channel_pid, :recheck)
    :sys.get_state(channel.channel_pid)
    assert looks(channel, fn -> unmember!(ctx.ws, ctx.member) end) == []
    assert looks(channel, fn -> send(channel.channel_pid, :recheck) end) == [ctx.ws.slug]
    assert looks(channel, fn -> send(channel.channel_pid, :recheck) end) == []
  end

  test "a workspace joined since is heard from the next minute's check on", ctx do
    channel = me(ctx.member)
    member!(ctx.theirs, ctx.member, "member")
    send(channel.channel_pid, :recheck)
    assert looks(channel, fn -> thread(ctx.theirs, deployer(ctx.theirs)) end) == [ctx.theirs.slug]
  end

  test "signed out: no socket, and an open channel ends with its session, saying nothing", ctx do
    assert Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{}}) == :error

    assert Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{"token" => ctx.key}}) ==
             :error

    channel = me(ctx.member)
    ref = Process.monitor(channel.channel_pid)
    Aveline.Repo.query!("DELETE FROM sessions WHERE user_id = $1::text::uuid", [ctx.member.id])
    agent_post(ctx.ws, ctx.key, "/messages", %{"thread_id" => ctx.thread, "text" => "x"}) |> ok!()
    assert_receive {:DOWN, ^ref, :process, _, _}, 2_000
    refute_received %Phoenix.Socket.Message{event: "look"}
  end

  test "whose it is is never the page's to say: no topic names an account", ctx do
    for topic <- [
          "me:" <> ctx.owner.id,
          "u:" <> ctx.owner.id,
          "user_socket:" <> ctx.owner.id,
          "reader:#{ctx.ws.id}:#{ctx.owner.id}"
        ] do
      assert_raise RuntimeError, ~r/no channel found/, fn -> subscribe_and_join(socket_of(ctx.member), topic, %{}) end
    end

    {:ok, _, channel} =
      subscribe_and_join(socket_of(ctx.member), "me", %{"user_id" => ctx.owner.id, "workspaces" => [ctx.theirs.slug]})

    assert channel.assigns.reader == ctx.member.id
    assert Map.keys(channel.assigns.scopes) == [ctx.ws.id]
  end

  test "a burst of a hundred lines is a hint at once and one after", ctx do
    channel = me(ctx.member)
    for n <- 1..100, do: agent_line(ctx.ws, n)
    assert_push "look", %{"workspaces" => _}, 1_000
    for n <- 1..100, do: agent_line(ctx.ws, n)
    send(channel.channel_pid, :gathered)
    :sys.get_state(channel.channel_pid)
    assert_received %Phoenix.Socket.Message{event: "look"}
    send(channel.channel_pid, :gathered)
    :sys.get_state(channel.channel_pid)
    refute_received %Phoenix.Socket.Message{event: "look"}
  end

  defp agent_line(ws, n) do
    line = %{"thread_id" => 1, "message_id" => n, "kind" => "text", "author_id" => nil, "tagged" => []}
    Aveline.Chat.Store.Broadcasts.announce(ws.scope, {:lobby, line})
  end
end
