defmodule AvelineWeb.Chat.OnlineTest do
  @moduledoc """
  Who is online, through the channels (docs/api.md, "Who is online"): a
  page says it is looked at up its own channel, and the pages of the
  workspaces its reader is in are told, gathered; who hears it and who does
  not (another workspace, someone put out, someone signed out, an agent);
  nothing of it at a door or in the log.

  The process is the app's own; its timers are pressed here.
  """
  use AvelineWeb.ChatCase, async: false

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog
  import Phoenix.ChannelTest, except: [connect: 2, connect: 3, push: 2, push: 3]

  alias Aveline.Online
  alias Aveline.Online.Rules

  setup do
    Aveline.Limiter.reset()
    Aveline.Chat.Limiter.reset()
    fresh(true)
    on_exit(fn -> fresh(true) end)
    ann = account("ann")
    bo = account("bo")
    eve = account("eve")
    ws = workspace(ann, "lantern")
    member!(ws, bo, "member")
    %{ann: ann, bo: bo, eve: eve, ws: ws, theirs: workspace(eve, "theirs")}
  end

  # As a server that has just begun, or one that has settled; nobody there.
  defp fresh(settled?) do
    :sys.replace_state(Online, fn state ->
      rules = Rules.start(Online.now())
      rules = if settled?, do: %{rules | settled?: true, settled_at: Online.now()}, else: rules
      :ets.insert(Online, {:told, rules.told, rules.settled?})
      %{state | rules: rules}
    end)
  end

  # What is gathered is told now, not in two seconds.
  defp tell do
    send(Online, :tell)
    :sys.get_state(Online)
    :ok
  end

  defp socket_of(user) do
    token = Aveline.SignIn.Secrets.token()
    :ok = Aveline.Accounts.Sessions.create(user.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())

    {:ok, socket} =
      Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: %{"token" => token}})

    socket
  end

  # A page of `user`'s, saying `said` of itself.
  defp page(user, said \\ %{"looking" => true}) do
    {:ok, _, me} = subscribe_and_join(socket_of(user), "me", %{})
    Process.unlink(me.channel_pid)
    Phoenix.ChannelTest.push(me, "here", said)
    :sys.get_state(me.channel_pid)
    :sys.get_state(Online)
    me
  end

  defp shut(page) do
    ref = Process.monitor(page.channel_pid)
    Process.exit(page.channel_pid, :kill)
    assert_receive {:DOWN, ^ref, _, _, _}
    :sys.get_state(Online)
  end

  # `user`'s page of the workspace, and what it is told as it comes.
  defp lobby(user, ws) do
    {:ok, _, lobby} = subscribe_and_join(socket_of(user), "w:#{ws.id}:lobby", %{})
    Process.unlink(lobby.channel_pid)
    topic = lobby.topic
    assert_receive %Phoenix.Socket.Message{event: "online", topic: ^topic, payload: line}
    {lobby, line}
  end

  # The next line of that lobby, or nil.
  defp heard(lobby) do
    :sys.get_state(lobby.channel_pid)
    topic = lobby.topic

    receive do
      %Phoenix.Socket.Message{event: "online", topic: ^topic, payload: line} -> line
    after
      0 -> nil
    end
  end

  defp line(on, off \\ [], whole \\ false), do: %{"on" => Enum.sort(on), "off" => off, "whole" => whole}

  test "one who comes and goes is told to those who share a workspace, and to no one else", ctx do
    {bos, first} = lobby(ctx.bo, ctx.ws)
    {eves, _} = lobby(ctx.eve, ctx.theirs)
    assert first == line([], [], true)

    anns = page(ctx.ann)
    assert heard(bos) == nil
    tell()
    assert heard(bos) == line([ctx.ann.id])
    assert heard(eves) == nil

    # Told once, however often she says it.
    Phoenix.ChannelTest.push(anns, "here", %{"looking" => true})
    Phoenix.ChannelTest.push(anns, "here", %{"looking" => false, "ago" => 0})
    :sys.get_state(anns.channel_pid)
    tell()
    assert heard(bos) == nil

    # Gone: thirty seconds' grace, then told. (And so is the half minute
    # whoever was told to be there stays.)
    shut(anns)
    tell()
    assert heard(bos) == nil
    past = %{ctx.ann.id => Online.now() - 1}
    :sys.replace_state(Online, &%{&1 | rules: %{&1.rules | left: past, held: past}})
    tell()
    assert heard(bos) == line([], [ctx.ann.id])
  end

  test "it is by account: she is online in every workspace she is in, wherever she is", ctx do
    member!(ctx.theirs, ctx.ann, "member")
    page(ctx.ann)
    tell()
    assert {_, line} = lobby(ctx.eve, ctx.theirs)
    assert line == line([ctx.ann.id], [], true)
    assert {_, ^line} = lobby(ctx.bo, ctx.ws)
  end

  test "a tab never looked at, and nonsense, are nobody's", ctx do
    {bos, _} = lobby(ctx.bo, ctx.ws)
    page(ctx.ann, %{"looking" => false, "ago" => nil})
    page(ctx.ann, %{"looking" => "yes"})
    page(ctx.ann, %{"looking" => false, "ago" => 600_001})
    tell()
    assert heard(bos) == nil
  end

  test "the first line of a page has no stranger in it", ctx do
    for who <- [ctx.ann, ctx.eve], do: page(who)
    tell()
    assert {_, line} = lobby(ctx.bo, ctx.ws)
    assert line == line([ctx.ann.id], [], true)
  end

  test "someone who leaves is gone from it, and hears no more of it", ctx do
    page(ctx.bo)
    tell()
    {anns, line} = lobby(ctx.ann, ctx.ws)
    assert line == line([ctx.bo.id], [], true)
    {bos, _} = lobby(ctx.bo, ctx.ws)
    ref = Process.monitor(bos.channel_pid)

    person_post(ctx.ws, ctx.bo, "/leave")
    |> ok!()

    assert_receive {:DOWN, ^ref, _, _, _}
    page(ctx.ann)
    tell()
    assert heard(anns) == line([ctx.ann.id])
    assert {_, again} = lobby(ctx.ann, ctx.ws)
    assert again == line([ctx.ann.id], [], true)
  end

  test "someone who joins is shown to those there, though they were online before", ctx do
    page(ctx.eve)
    tell()
    {anns, _} = lobby(ctx.ann, ctx.ws)
    %{"token" => token} = person_post(ctx.ws, ctx.ann, "/invites") |> ok!()
    signed_in(ctx.eve) |> post("/papi/invites/#{token}/accept", %{}) |> ok!()
    tell()
    assert heard(anns) == line([ctx.eve.id], [], true)
  end

  test "one given a role from the server's shell is shown too; one whose role only changed changes nothing", ctx do
    page(ctx.eve)
    tell()
    {anns, _} = lobby(ctx.ann, ctx.ws)
    grant = &capture_io(fn -> Aveline.Release.grant(ctx.ws.slug, ctx.eve.name, &1, write: true) end)

    grant.("member")
    tell()
    assert heard(anns) == line([ctx.eve.id], [], true)
    grant.("owner")
    tell()
    assert heard(anns) == nil
  end

  test "a server that has just begun says of nobody that they are away, then the whole", ctx do
    fresh(false)
    {bos, first} = lobby(ctx.bo, ctx.ws)
    assert first == line([])
    page(ctx.ann)
    tell()
    assert heard(bos) == line([ctx.ann.id])
    :sys.replace_state(Online, &put_in(&1.rules.settled_at, Online.now()))
    tell()
    assert heard(bos) == line([ctx.ann.id], [], true)
  end

  test "a page says it again each minute, so the process may fall", ctx do
    me = page(ctx.ann)
    fresh(true)
    send(me.channel_pid, :recheck)
    :sys.get_state(me.channel_pid)
    tell()
    assert {_, line} = lobby(ctx.bo, ctx.ws)
    assert line == line([ctx.ann.id], [], true)
  end

  test "no bell is asked for it", ctx do
    bos = page(ctx.bo)
    page(ctx.ann)
    tell()

    for _ <- 1..2 do
      send(bos.channel_pid, :gathered)
      :sys.get_state(bos.channel_pid)
    end

    refute_received %Phoenix.Socket.Message{event: "look"}
  end

  test "an agent reads nothing of it, no door says it, and the log does not", ctx do
    key = deployer(ctx.ws)
    paths = ["/threads", "/inbox", "/members"]
    person_thread(ctx.ws, ctx.ann, "hello")
    before = for path <- paths, do: agent_get(ctx.ws, key, path).resp_body
    people = person_get(ctx.ws, ctx.bo, "/members").resp_body

    log =
      capture_log(fn ->
        anns = page(ctx.ann)
        tell()
        shut(anns)
      end)

    assert before == for(path <- paths, do: agent_get(ctx.ws, key, path).resp_body)
    assert people == person_get(ctx.ws, ctx.bo, "/members").resp_body
    refute log =~ ctx.ann.id

    # Its key is no session: there is no socket for it.
    assert Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{"token" => key}, connect_info: %{session: %{}}) ==
             :error
  end
end
