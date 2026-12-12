defmodule AvelineWeb.Chat.RoleLiveTest do
  @moduledoc """
  A role change reaches the person's open channels at once (the
  Workshop's `tell_role_changed`, its channel tests ported to one
  workspace of many): a removed member's channels leave, a member who
  leaves loses theirs, a promoted or demoted person's page hears `role`
  (so card buttons appear and go live), nobody else's channels hear it,
  and telling without a PubSub answers false and raises nothing.
  """
  use AvelineWeb.ChatCase, async: false

  import Phoenix.ChannelTest, except: [connect: 2, connect: 3]

  alias Aveline.Workspaces.Live

  defp socket_of(user) do
    token = Aveline.SignIn.Secrets.token()
    :ok = Aveline.Accounts.Sessions.create(user.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())

    {:ok, socket} =
      Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{"token" => token}})

    socket
  end

  setup do
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "live")
    member!(ws, member, "member")
    %{owner: owner, member: member, ws: ws}
  end

  defp lobby(ctx, user) do
    {:ok, _, channel} = subscribe_and_join(socket_of(user), "w:#{ctx.ws.id}:lobby", %{})
    Process.unlink(channel.channel_pid)
    ref = Process.monitor(channel.channel_pid)
    {channel, ref}
  end

  test "a removed member's open channel leaves at once", ctx do
    {_channel, ref} = lobby(ctx, ctx.member)

    Phoenix.ConnTest.dispatch(
      signed_in(ctx.owner),
      AvelineWeb.Endpoint,
      :delete,
      papi(ctx.ws) <> "/members/#{ctx.member.id}",
      nil
    )

    assert_receive {:DOWN, ^ref, :process, _, _}
  end

  test "a member who leaves loses their open channels at once", ctx do
    thread = person_thread(ctx.ws, ctx.owner)
    {:ok, _, channel} = subscribe_and_join(socket_of(ctx.member), "w:#{ctx.ws.id}:t:#{thread}", %{})
    Process.unlink(channel.channel_pid)
    ref = Process.monitor(channel.channel_pid)
    person_post(ctx.ws, ctx.member, "/leave") |> ok!()
    assert_receive {:DOWN, ^ref, :process, _, _}
  end

  test "a promoted member's page hears its new role at once", ctx do
    {_channel, _ref} = lobby(ctx, ctx.member)
    person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "owner"}) |> ok!()
    assert_push "role", %{"role" => "owner"}
  end

  test "a demoted owner's page hears it too, and stays in as a member", ctx do
    member!(ctx.ws, ctx.member, "owner")
    {channel, ref} = lobby(ctx, ctx.member)
    person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "member"}) |> ok!()
    assert_push "role", %{"role" => "member"}
    refute_receive {:DOWN, ^ref, :process, _, _}, 100
    assert Process.alive?(channel.channel_pid)
  end

  test "nobody else's channel hears another's role change", ctx do
    {_channel, _ref} = lobby(ctx, ctx.owner)
    person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "owner"}) |> ok!()
    refute_push "role", _
  end

  test "telling open channels without a PubSub answers false and raises nothing" do
    id = "00000000-0000-0000-0000-000000000000"
    refute Live.tell_role_changed(id, id, Aveline.NoSuchPubSub)
    assert Live.tell_role_changed(id, id)
  end
end
