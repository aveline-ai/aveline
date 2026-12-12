defmodule AvelineWeb.Chat.ConnectionTestSlotsTest do
  @moduledoc """
  A connection's test takes the same slots as a run (`Aveline.Queries.Runs`:
  two a node, one a workspace): tests pointed at a hostile server cannot
  pile up memory, and a test past the slots is a plain 429 `queries_busy`.
  Against `Aveline.FakePg` (no SQL needed).
  """
  use AvelineWeb.ChatCase, async: false

  @moduletag :pg_query_role

  setup do
    Aveline.Queries.Runs.clear()
    previous = Application.get_env(:aveline, :query_connection_ports)

    on_exit(fn ->
      Application.put_env(:aveline, :query_connection_ports, previous || Aveline.Queries.AddressRules.default_ports())
    end)

    :ok
  end

  defp hostile_connection(mode) do
    owner = account("ann")
    ws = workspace(owner)
    {port, server} = Aveline.FakePg.start(mode)
    ports = Application.get_env(:aveline, :query_connection_ports) || []
    Application.put_env(:aveline, :query_connection_ports, [port | List.wrap(ports)])

    person_post(ws, owner, "/connections", %{
      "name" => "hostile",
      "description" => "x",
      "url" => "postgres://u:<password>@127.0.0.1:#{port}/x?sslmode=disable",
      "password" => "p"
    })
    |> ok!()

    %{ws: ws, owner: owner, server: server}
  end

  defp test_door(%{ws: ws, owner: owner}), do: person_post(ws, owner, "/connections/hostile/test")

  defp wait_until(fun, tries \\ 500) do
    cond do
      fun.() -> :ok
      tries == 0 -> flunk("never came true")
      true -> Process.sleep(10) && wait_until(fun, tries - 1)
    end
  end

  test "a second test of a workspace while its first runs: 429 queries_busy, at once" do
    one = hostile_connection(:silent)
    first = Task.async(fn -> test_door(one) end)
    wait_until(fn -> Aveline.Queries.Runs.running() == 1 end)

    busy = test_door(one)
    assert {429, "queries_busy"} = refused(busy)

    Aveline.FakePg.stop(one.server)
    assert %{"test" => %{"reachable" => false}} = first |> Task.await(20_000) |> ok!()
    assert Aveline.Queries.Runs.running() == 0
  end

  test "floods against two workspaces' tests at once: the node holds two, the third is busy, memory stays bounded" do
    a = hostile_connection(:flood_rows)
    b = hostile_connection(:flood_rows)
    c = hostile_connection(:silent)
    limit_mb = Aveline.Queries.Rules.run_heap_bytes() / 1_048_576

    :erlang.garbage_collect()
    base = :erlang.memory(:total)
    me = self()

    sampler =
      spawn(fn ->
        loop = fn loop, top ->
          receive do
            :stop -> send(me, {:peak, top})
          after
            2 -> loop.(loop, max(top, :erlang.memory(:total)))
          end
        end

        loop.(loop, base)
      end)

    held = Task.async(fn -> test_door(c) end)
    wait_until(fn -> Aveline.Queries.Runs.running() == 1 end)
    floods = Aveline.Concurrently.run([fn -> test_door(a) end, fn -> test_door(b) end], 30_000)

    # One of the floods found both slots taken (the silent test holds one).
    statuses = Enum.map(floods, &{&1.status, &1.resp_body}) |> Enum.sort()
    assert [{200, _}, {429, _}] = statuses

    Aveline.FakePg.stop(c.server)
    Task.await(held, 20_000)
    send(sampler, :stop)
    assert_receive {:peak, top}, 5_000
    peak = (top - base) / 1_048_576
    assert peak < 3 * limit_mb, "peak #{peak} MB"

    for x <- [a, b], do: Aveline.FakePg.stop(x.server)
  end
end
