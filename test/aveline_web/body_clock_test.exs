defmodule AvelineWeb.BodyClockTest do
  use ExUnit.Case, async: false

  alias AvelineWeb.{BodyClock, BodyLimits}

  # A server's adapter with these bytes left to give: it gives what is
  # asked for (`:more` while bytes are left past that), tells the test how
  # it was asked, and `wait` (ms) passes for each asking.
  defmodule Bytes do
    def read_req_body({test, bytes, wait}, opts) do
      send(test, {:asked, Keyword.take(opts, [:length, :read_length, :read_timeout])})
      Process.sleep(wait)
      length = Keyword.fetch!(opts, :length)

      case bytes do
        <<data::binary-size(^length), rest::binary>> when rest != "" -> {:more, data, {test, rest, wait}}
        all -> {:ok, all, {test, "", wait}}
      end
    end

    def get_http_protocol(_), do: :"HTTP/1.1"
  end

  defp conn(bytes, wait \\ 0, headers \\ []),
    do: %{Plug.Test.conn(:post, "/") | adapter: {Bytes, {self(), bytes, wait}}, req_headers: headers}

  defp asked do
    receive do
      {:asked, opts} -> [opts | asked()]
    after
      0 -> []
    end
  end

  defp far, do: BodyClock.now() + 60_000

  test "a read through the clock gives what the server would, asked for a piece at a time" do
    body = String.duplicate("abcdefghij", 10)

    # Shorter than the length: the whole of it.
    assert {:ok, ^body, clocked} =
             conn(body) |> BodyClock.start(far()) |> Plug.Conn.read_body(length: 1_000, read_length: 30)

    assert [30, 30, 30, 30] == Enum.map(asked(), & &1[:length])
    assert %Plug.Conn{adapter: {Bytes, {_, "", 0}}} = BodyClock.stop(clocked)

    # Exactly the length: the whole of it, and not "more".
    assert {:ok, ^body, _} = conn(body) |> BodyClock.start(far()) |> Plug.Conn.read_body(length: 100, read_length: 30)
    assert [30, 30, 30, 10] == Enum.map(asked(), & &1[:length])

    # Longer than the length: the length of it, and more to come.
    assert {:more, got, clocked} =
             conn(body) |> BodyClock.start(far()) |> Plug.Conn.read_body(length: 70, read_length: 30)

    assert got == binary_part(body, 0, 70)
    assert [30, 30, 10] == Enum.map(asked(), & &1[:length])
    assert {:ok, rest, _} = Plug.Conn.read_body(clocked, length: 70, read_length: 30)
    assert got <> rest == body
  end

  test "no piece is given longer than is left, and none is asked for when the time is gone" do
    until = BodyClock.now() + 300
    assert {:ok, "abc", _} = conn("abc") |> BodyClock.start(until) |> Plug.Conn.read_body(read_timeout: 15_000)
    assert [[length: _, read_length: _, read_timeout: ms]] = asked()
    assert ms in 1..300

    assert_raise BodyClock.TooSlow, fn ->
      conn("abc") |> BodyClock.start(BodyClock.now() - 1) |> Plug.Conn.read_body([])
    end

    assert asked() == []
    assert Plug.Exception.status(%BodyClock.TooSlow{}) == 408
  end

  test "a body that keeps every piece alive is cut between two of them" do
    # 40 ms a piece, 100 ms in all: the third or fourth piece is never asked for.
    clocked = conn(String.duplicate("a", 1_000), 40) |> BodyClock.start(BodyClock.now() + 100)
    assert_raise BodyClock.TooSlow, fn -> Plug.Conn.read_body(clocked, length: 1_000, read_length: 100) end
    assert length(asked()) in 2..3
  end

  test "the time a body gets: a minute, and its declared length at the floor" do
    # No declared length: the door's most at the floor, as one that said the most.
    assert BodyLimits.clock_ms(nil, 1_500_000, 2_000) == 810_000
    assert BodyLimits.clock_ms(nil, 64_000, 2_000) == 92_000
    assert BodyLimits.clock_ms(0, 1_500_000, 2_000) == 60_000
    # The longest doc, at 2 KB a second: 13.5 minutes; from 3 KB a second it is 500 s, within it.
    assert BodyLimits.clock_ms(1_500_000, 1_500_000, BodyLimits.json_floor()) == 810_000
    # A message's most at 8 KB a second: 55 minutes.
    assert BodyLimits.clock_ms(26_000_000, 26_000_000, BodyLimits.upload_floor()) == 3_310_000
    # The reviewer's picture: 657 KB at 6 KB a second needs 110 s, and gets 142.
    assert BodyLimits.clock_ms(657_000, 26_000_000, BodyLimits.upload_floor()) == 142_125
    # A length past what the door reads buys no more time than the most.
    assert BodyLimits.clock_ms(10_000_000_000, 64_000, 2_000) == 92_000

    declared = fn headers -> conn("", 0, headers) |> BodyClock.whole_ms(64_000, 2_000) end
    assert declared.([{"content-length", "10000"}]) == 65_000
    assert declared.([{"transfer-encoding", "chunked"}]) == 92_000
    assert declared.([{"content-length", "junk"}]) == 92_000
  end

  test "an answer is never sent with the clock on" do
    assert_raise ArgumentError, fn -> conn("abc") |> BodyClock.start(far()) |> Plug.Conn.send_resp(200, "") end
    assert %Plug.Conn{status: 200} = conn("abc") |> BodyClock.start(far()) |> BodyClock.stop() |> Map.put(:status, 200)
  end

  # An adapter whose read never comes back, as a body in chunks of a byte does not.
  defmodule Never do
    def read_req_body(_state, _opts), do: Process.sleep(:infinity)
  end

  test "a read that never comes back is ended from outside, and what its process held goes with it" do
    Process.flag(:trap_exit, true)
    test = self()

    request =
      spawn_link(fn ->
        {:ok, _slot} = Aveline.Chat.UploadSlots.acquire("clock-test:" <> inspect(test))
        send(test, :reading)
        never = %{Plug.Test.conn(:post, "/") | adapter: {Never, nil}}
        # (The grace before a kill is 15 s; 200 ms here.)
        BodyClock.run(never, BodyClock.now() + 100, fn conn -> conn |> Plug.Conn.read_body() |> elem(2) end, 200)
      end)

    assert_receive :reading
    assert {_, %{} = held} = Aveline.Chat.UploadSlots.held()
    assert held["clock-test:" <> inspect(test)] == 1

    # No socket of the server's to shut here: the process is ended, after
    # the clock and the grace the clock's own answer is given.
    refute_receive {:EXIT, ^request, _}, 250
    assert_receive {:EXIT, ^request, :killed}, 600
    assert BodyClock.far_grace_ms() == 15_000
    {_, held} = Aveline.Chat.UploadSlots.held()
    refute Map.has_key?(held, "clock-test:" <> inspect(test))
  end

  test "a read that is done in time is left alone, and so is its process" do
    test = self()

    {reader, ref} =
      spawn_monitor(fn ->
        read = fn conn -> conn |> Plug.Conn.read_body() |> elem(2) end
        send(test, {:read, BodyClock.run(conn("abc"), BodyClock.now() + 50, read, 200)})
        Process.sleep(:infinity)
      end)

    assert_receive {:read, %Plug.Conn{}}
    # Nothing ends it when the clock and its grace have passed.
    refute_receive {:DOWN, ^ref, _, _, _}, 50 + 200 + 100
    Process.exit(reader, :kill)
  end

  # A connection shaped as the server's own (HTTP/1 on a plain socket), on a real socket of the test's.
  defp on_a_socket do
    {:ok, listener} = :gen_tcp.listen(0, [:binary, active: false, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listener)
    {:ok, client} = :gen_tcp.connect({127, 0, 0, 1}, port, [:binary, active: false])
    {:ok, server} = :gen_tcp.accept(listener)
    adapter = {Bandit.Adapter, %{transport: %Bandit.HTTP1.Socket{socket: %{socket: server}}}}
    {%{Plug.Test.conn(:post, "/") | adapter: adapter}, server, client}
  end

  test "a read that comes back after the watch has cut the connection: its answer says close" do
    {conn, server, client} = on_a_socket()
    # Back 100 ms after the cut, with all it wanted.
    slow = fn conn -> Process.sleep(50 + BodyClock.grace_ms() + 100) && conn end
    read = BodyClock.run(conn, BodyClock.now() + 50, slow)
    assert Plug.Conn.get_resp_header(read, "connection") == ["close"]

    # The reading side is shut (and the socket goes with its next read): the writing side was not.
    assert :gen_tcp.send(server, "still here") == :ok
    assert :gen_tcp.recv(client, 0, 1_000) == {:ok, "still here"}
    assert :gen_tcp.recv(server, 0, 1_000) == {:error, :closed}
  end

  test "a read that comes back before the cut: nothing is said, and the watch never cuts" do
    {conn, server, client} = on_a_socket()
    # Past the clock, within the grace.
    slow = fn conn -> Process.sleep(100) && conn end
    read = BodyClock.run(conn, BodyClock.now() + 50, slow)
    assert Plug.Conn.get_resp_header(read, "connection") == []

    # lint-ok: nothing is to happen: the watch, told the read is done, has gone.
    Process.sleep(BodyClock.grace_ms() + 100)
    assert :gen_tcp.send(client, "more") == :ok
    assert :gen_tcp.recv(server, 0, 1_000) == {:ok, "more"}
  end
end
