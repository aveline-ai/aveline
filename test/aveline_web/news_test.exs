defmodule AvelineWeb.NewsTest do
  @moduledoc """
  What a person has to read in each of their workspaces (docs/api.md,
  "News in your workspaces"): `GET /papi/me/news`, the numbers their bells
  say, for the workspaces they are in now and nobody else's.
  """
  use AvelineWeb.ChatCase, async: false

  alias Aveline.Chat.Bell.Rules
  alias Aveline.Chat.News

  setup do
    Aveline.Limiter.reset()
    owner = account("own")
    member = account("mem")
    loud = workspace(owner, "loud")
    quiet = workspace(owner, "quiet")
    member!(loud, member, "member")
    theirs = workspace(account("oth"), "theirs")
    key = deployer(loud)
    for title <- ~w(One Two Three), do: thread(loud, key, title)
    thread(theirs, deployer(theirs), "Elsewhere")
    %{owner: owner, member: member, loud: loud, quiet: quiet, theirs: theirs, key: key}
  end

  defp ask(conn), do: Phoenix.ConnTest.dispatch(conn, @endpoint, :get, "/papi/me/news", nil)
  defp news(user), do: (signed_in(user) |> ask() |> ok!())["workspaces"] |> Map.new(&{&1["slug"], &1["unread"]})
  defp bell(ws, user), do: (person_get(ws, user, "/bell") |> ok!())["unread"]

  test "each workspace's number is its bell's, the agents' part included; each person has their own", ctx do
    assert news(ctx.owner) == %{ctx.loud.slug => 3, ctx.quiet.slug => 0}
    assert news(ctx.member) == %{ctx.loud.slug => 3}

    # The member asks for an agent of their own: the owner's bell rings.
    person_post(ctx.loud, ctx.member, "/agents/requests") |> ok!()
    assert news(ctx.owner)[ctx.loud.slug] == 4
    assert news(ctx.owner)[ctx.loud.slug] == bell(ctx.loud, ctx.owner)
    assert news(ctx.member)[ctx.loud.slug] == bell(ctx.loud, ctx.member)

    # Read by the one, it is still the other's.
    %{"items" => items} = person_get(ctx.loud, ctx.member, "/bell") |> ok!()
    read = for i <- items, do: %{"subject" => i["subject"], "at_ms" => i["latest_ms"]}
    person_post(ctx.loud, ctx.member, "/bell/read", %{"items" => read}) |> ok!()
    assert news(ctx.member) == %{ctx.loud.slug => 0}
    assert news(ctx.owner)[ctx.loud.slug] == 4
  end

  test "a removed member and a deleted workspace: gone from the answer", ctx do
    unmember!(ctx.loud, ctx.member)
    assert news(ctx.member) == %{}

    Repo.query!("UPDATE workspaces SET deleted_at = now() WHERE id = $1::text::uuid", [ctx.quiet.id])
    assert news(ctx.owner) == %{ctx.loud.slug => 3}
  end

  test "signed out, and an agent's key: log in first; under /api there is no such door", ctx do
    assert guest() |> ask() |> refused() == {401, "signed_out"}
    assert ctx.key |> as_agent() |> ask() |> refused() == {401, "signed_out"}

    for path <- ["/api/me/news", api(ctx.loud) <> "/news"] do
      conn = Phoenix.ConnTest.dispatch(as_agent(ctx.key), @endpoint, :get, path, nil)
      assert conn.status == 404, path
    end
  end

  test "only the workspaces named, of those the person is in", ctx do
    only = fn user, query ->
      signed_in(user)
      |> Phoenix.ConnTest.dispatch(@endpoint, :get, "/papi/me/news?" <> query, nil)
      |> ok!()
      |> Map.fetch!("workspaces")
      |> Enum.map(& &1["slug"])
      |> Enum.sort()
    end

    both = Enum.sort([ctx.loud.slug, ctx.quiet.slug])
    assert only.(ctx.owner, "workspace=#{ctx.loud.slug}") == [ctx.loud.slug]
    assert only.(ctx.owner, "workspace=#{ctx.quiet.slug},#{ctx.loud.slug},#{ctx.theirs.slug},nope") == both
    assert only.(ctx.member, "workspace=#{ctx.theirs.slug}") == []
    assert only.(ctx.member, "workspace=") == []
    assert only.(ctx.member, "workspace[]=#{ctx.loud.slug}") == []
    assert only.(ctx.owner, "") == both
  end

  test "never stored; the slug and the number, and nothing else", ctx do
    conn = ctx.member |> signed_in() |> ask()
    assert get_resp_header(conn, "cache-control") == ["no-store"]
    assert ok!(conn) == %{"ok" => true, "workspaces" => [%{"slug" => ctx.loud.slug, "unread" => 3}]}
  end

  test "twenty a minute an account", ctx do
    answers = for _ <- 1..21, do: ctx.member |> signed_in() |> ask()
    assert answers |> Enum.take(20) |> Enum.all?(&(&1.status == 200))
    assert answers |> List.last() |> refused() == {429, "rate_limited"}
    assert (ctx.owner |> signed_in() |> ask()).status == 200
  end

  test "who is counted first takes turns" do
    assert for(turn <- 0..3, do: Rules.take_turns(~w(a b c), turn)) == [~w(a b c), ~w(b c a), ~w(c a b), ~w(a b c)]
    assert Rules.take_turns([], 5) == []
  end

  describe "gather/3" do
    test "a workspace that cannot be counted is there with no number, the others stand", ctx do
      places = Aveline.Workspaces.places_of(ctx.owner.id)

      count = fn place ->
        if place.slug == ctx.loud.slug,
          do: Repo.query!("SELECT 1 / 0", []),
          else: length(Repo.query!("SELECT 1", []).rows)
      end

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert News.gather(places, count, fn -> 1_000 end) |> Enum.sort_by(& &1.unread) ==
                   [%{slug: ctx.quiet.slug, unread: 1}, %{slug: ctx.loud.slug, unread: nil}]
        end)

      assert log =~ "not counted"
    end

    test "one that runs past its time is stopped, with no number", ctx do
      places = Aveline.Workspaces.places_of(ctx.owner.id)
      count = fn place -> if place.slug == ctx.loud.slug, do: Repo.query!("SELECT pg_sleep(20)", []), else: 2 end

      ExUnit.CaptureLog.capture_log(fn ->
        assert News.gather(places, count, fn -> 40 end) |> Enum.sort_by(& &1.unread) ==
                 [%{slug: ctx.quiet.slug, unread: 2}, %{slug: ctx.loud.slug, unread: nil}]
      end)
    end

    test "no time left: what was counted stands, and no more is begun", ctx do
      places = Aveline.Workspaces.places_of(ctx.owner.id)
      {:ok, left} = Agent.start_link(fn -> [10, 0] end)
      time = fn -> Agent.get_and_update(left, fn [now | rest] -> {now, rest} end) end
      assert [%{unread: 7}, %{unread: nil}] = News.gather(places, fn _ -> 7 end, time)
    end
  end

  describe "two asks at once" do
    # An ask that has its place and does not go on until it is told to.
    defp counting(places) do
      test = self()

      pid =
        spawn(fn ->
          News.gather(places, fn _ -> 0 end, fn ->
            send(test, {:counting, self()})

            receive do
              :go -> 0
              :crash -> raise "a crash"
            end
          end)
        end)

      assert_receive {:counting, ^pid}
      pid
    end

    defp gone(pid, how) do
      ref = Process.monitor(pid)
      how.(pid)
      assert_receive {:DOWN, ^ref, :process, ^pid, _}
    end

    setup ctx do
      on_exit(fn -> assert News.counting() == 0 end)
      %{one_place: Enum.take(Aveline.Workspaces.places_of(ctx.owner.id), 1)}
    end

    test "a third is answered at once, every workspace named and none counted", ctx do
      held = for _ <- 1..2, do: counting(ctx.one_place)

      log =
        ExUnit.CaptureLog.capture_log(fn ->
          assert news(ctx.owner) == %{ctx.loud.slug => nil, ctx.quiet.slug => nil}
        end)

      assert log =~ "2 at once already"
      assert bell(ctx.loud, ctx.owner) == 3
      for pid <- held, do: gone(pid, &send(&1, :go))
      assert news(ctx.owner) == %{ctx.loud.slug => 3, ctx.quiet.slug => 0}
    end

    test "a place is given back by an ask that ends, crashes or is killed", ctx do
      ExUnit.CaptureLog.capture_log(fn ->
        for how <- [&send(&1, :go), &send(&1, :crash), &Process.exit(&1, :kill)] do
          held = for _ <- 1..2, do: counting(ctx.one_place)
          assert News.counting() == 2
          for pid <- held, do: gone(pid, how)
          assert News.counting() == 0
        end
      end)
    end
  end
end
