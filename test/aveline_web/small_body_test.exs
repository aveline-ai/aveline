defmodule AvelineWeb.SmallBodyTest do
  use ExUnit.Case, async: true

  alias AvelineWeb.SmallBody

  # A connection whose body comes in these pieces, telling how each was asked for.
  defmodule Pieces do
    def read_req_body({test, [piece | rest]}, opts) do
      send(test, {:asked, opts})

      case {piece, rest} do
        {:cut, _} -> {:error, :closed}
        {:gone, _} -> raise Bandit.TransportError, message: "closed", error: :closed
        {_, []} -> {:ok, piece, {test, []}}
        _ -> {:more, piece, {test, rest}}
      end
    end
  end

  # Why not, given with the connection to answer on.
  defp reason({:error, reason, %Plug.Conn{}}), do: reason

  defp conn(pieces, headers \\ []),
    do: %{Plug.Test.conn(:post, "/") | adapter: {Pieces, {self(), pieces}}, req_headers: headers}

  test "piece by piece, each a little of it with a time of its own" do
    assert {:ok, "abc", %Plug.Conn{}} = SmallBody.read(conn(["a", "b", "c"]), 3, piece_ms: 50)

    for _ <- 1..3 do
      assert_received {:asked, opts}
      assert {opts[:length], opts[:read_length]} == {16_384, 16_384}
      assert opts[:read_timeout] == 50
    end
  end

  test "no piece is given longer than is left of the whole's time, and none is asked for when it is gone" do
    assert {:ok, "a", _} = SmallBody.read(conn(["a"]), 3, piece_ms: 900_000, whole_ms: 60_000)
    assert_received {:asked, opts}
    assert opts[:read_timeout] in 1..60_000

    assert SmallBody.read(conn(["a"]), 3, whole_ms: 0) |> reason() == :too_slow
    refute_received {:asked, _}
  end

  test "one byte past the most, and no further" do
    assert SmallBody.read(conn(["ab", "cd", "ef", "gh"]), 3) |> reason() == :too_big
    assert_received {:asked, _}
    assert_received {:asked, _}
    refute_received {:asked, _}
  end

  test "cut off; and one that does not say its length, whose every byte could take its time" do
    for how <- [:cut, :gone] do
      assert SmallBody.read(conn(["a", how]), 3) |> reason() == :cut_off
      assert_received {:asked, _}
      assert_received {:asked, _}
    end

    assert SmallBody.read(conn(["a"], [{"transfer-encoding", "chunked"}]), 3) |> reason() == :no_length
    refute_received {:asked, _}
  end
end
