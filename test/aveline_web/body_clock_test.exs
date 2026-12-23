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
    assert BodyLimits.clock_ms(nil, 1_500_000, 2_000) == 60_000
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
    assert declared.([{"transfer-encoding", "chunked"}]) == 60_000
    assert declared.([{"content-length", "junk"}]) == 60_000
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
        BodyClock.run(never, BodyClock.now() + 100, fn conn -> conn |> Plug.Conn.read_body() |> elem(2) end)
      end)

    assert_receive :reading
    assert {_, %{} = held} = Aveline.Chat.UploadSlots.held()
    assert held["clock-test:" <> inspect(test)] == 1

    # No socket of the server's to shut here: the process is ended, at the clock and its grace.
    assert_receive {:EXIT, ^request, :killed}, 100 + BodyClock.grace_ms() + 500
    {_, held} = Aveline.Chat.UploadSlots.held()
    refute Map.has_key?(held, "clock-test:" <> inspect(test))
  end

  test "a read that is done in time is left alone, and so is its process" do
    test = self()

    {reader, ref} =
      spawn_monitor(fn ->
        read = fn conn -> conn |> Plug.Conn.read_body() |> elem(2) end
        send(test, {:read, BodyClock.run(conn("abc"), BodyClock.now() + 50, read)})
        Process.sleep(:infinity)
      end)

    assert_receive {:read, %Plug.Conn{}}
    # Nothing ends it when the clock and its grace have passed.
    refute_receive {:DOWN, ^ref, _, _, _}, 50 + BodyClock.grace_ms() + 100
    Process.exit(reader, :kill)
  end
end
