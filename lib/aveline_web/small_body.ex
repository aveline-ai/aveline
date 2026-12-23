defmodule AvelineWeb.SmallBody do
  @moduledoc """
  A request's small body, read in pieces, for a door that takes a file as
  it is. Each piece has its own time, so a slow line gets there; the whole
  has one too, so a client that drips holds no process for longer; and no
  more than a piece past `max` is ever read. A chunked body is refused
  unread: the server times each of its chunks, not the piece, so chunks of
  one byte would get round both times.
  """

  @piece 16_384

  @type opts :: [piece_ms: pos_integer(), whole_ms: non_neg_integer()]

  @doc """
  The body, or why not: past `max` bytes, too slow (`whole_ms` gone), cut
  off, or sent without its length. A piece that takes longer than
  `piece_ms` is too slow as well (16 KB in 15 s: about 1 KB a second).
  Either way with the connection as it is after what was
  read: the answer must go on that one, which knows how much of the body
  is still to come (`AvelineWeb.Plugs.BodyEnd`).
  """
  @spec read(Plug.Conn.t(), pos_integer(), opts()) ::
          {:ok, binary(), Plug.Conn.t()}
          | {:error, :too_big | :too_slow | :cut_off | :no_length, Plug.Conn.t()}
  def read(conn, max, opts \\ []) do
    piece_ms = Keyword.get(opts, :piece_ms, 15_000)
    # A minute, and the time the most it may be takes at the floor.
    whole = AvelineWeb.BodyClock.whole_ms(conn, max, AvelineWeb.BodyLimits.json_floor())
    until = now() + Keyword.get(opts, :whole_ms, whole)

    if Plug.Conn.get_req_header(conn, "transfer-encoding") == [],
      do: pieces(conn, max, piece_ms, until, []),
      else: {:error, :no_length, conn}
  end

  defp pieces(conn, max, piece_ms, until, read) do
    case until - now() do
      left when left <= 0 ->
        {:error, :too_slow, conn}

      left ->
        case Plug.Conn.read_body(conn, length: @piece, read_length: @piece, read_timeout: min(piece_ms, left)) do
          {:error, _} -> {:error, :cut_off, conn}
          {state, piece, conn} -> piece(state, conn, max, piece_ms, until, [read, piece])
        end
    end
  rescue
    # Whoever was sending has gone: nothing here failed.
    Bandit.TransportError ->
      {:error, :cut_off, conn}

    # A piece that did not come in its time: the door's own sentence, not the server's 408.
    e in Bandit.HTTPError ->
      if Plug.Exception.status(e) == 408, do: {:error, :too_slow, conn}, else: reraise(e, __STACKTRACE__)
  end

  defp piece(state, conn, max, piece_ms, until, read) do
    cond do
      IO.iodata_length(read) > max -> {:error, :too_big, conn}
      state == :ok -> {:ok, IO.iodata_to_binary(read), conn}
      true -> pieces(conn, max, piece_ms, until, read)
    end
  end

  defp now, do: System.monotonic_time(:millisecond)
end
