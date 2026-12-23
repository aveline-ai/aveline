defmodule AvelineWeb.BodyClock do
  @moduledoc """
  A clock on the whole of a request's body, whatever reads it
  (`Plug.Parsers`' JSON, urlencoded and multipart all read through the
  connection's adapter, and so through this).

  `start/2` puts this module between the connection and the server's
  adapter until `stop/1` takes it out again; in between, every read of
  the body passes here. A read is made a piece at a time (the caller's
  `read_length`), and before each piece the clock is looked at: past
  `until`, the read raises `AvelineWeb.BodyClock.TooSlow` (a 408), and no
  piece is given longer than is left. So the time holds however the body
  comes: a sender that drips to keep each piece alive is cut between two
  of them.

  Only reading is passed on; an answer is never sent through it (the
  parsers do not send, and `stop/1` comes before anything else does).
  """

  @behaviour Plug.Conn.Adapter

  defmodule TooSlow do
    @moduledoc "The body did not come in the time the whole of it is given."
    defexception message: "the body took too long to arrive", plug_status: 408
  end

  @doc "The connection, its body's reads held to `until` (monotonic milliseconds)."
  @spec start(Plug.Conn.t(), integer()) :: Plug.Conn.t()
  def start(%Plug.Conn{adapter: {__MODULE__, _}} = conn, _until), do: conn

  def start(%Plug.Conn{adapter: {adapter, state}} = conn, until),
    do: %{conn | adapter: {__MODULE__, {until, adapter, state}}}

  @doc "The connection on the server's own adapter again."
  @spec stop(Plug.Conn.t()) :: Plug.Conn.t()
  def stop(%Plug.Conn{adapter: {__MODULE__, {_until, adapter, state}}} = conn), do: %{conn | adapter: {adapter, state}}
  def stop(conn), do: conn

  @doc """
  The connection with the clock its body gets: a minute, and its declared
  length (no more than `most`, what its door reads) at `floor` bytes a
  second (`AvelineWeb.BodyLimits.clock_ms/4`).
  """
  @spec start(Plug.Conn.t(), pos_integer(), pos_integer()) :: Plug.Conn.t()
  def start(conn, most, floor), do: start(conn, now() + whole_ms(conn, most, floor))

  @doc "How long the whole of this request's body may take."
  @spec whole_ms(Plug.Conn.t(), pos_integer(), pos_integer()) :: pos_integer()
  def whole_ms(conn, most, floor) do
    # The minute, which a test shortens.
    minute = Application.get_env(:aveline, :body_clock_ms, AvelineWeb.BodyLimits.minute_ms())
    AvelineWeb.BodyLimits.clock_ms(AvelineWeb.BodyLimits.declared(conn), most, floor, minute)
  end

  @doc "Monotonic milliseconds, as `start/2` counts them."
  @spec now() :: integer()
  def now, do: System.monotonic_time(:millisecond)

  @impl true
  def read_req_body({until, adapter, state}, opts) do
    length = Keyword.get(opts, :length, 8_000_000)
    piece = opts |> Keyword.get(:read_length, 1_000_000) |> min(length) |> max(1)
    pieces({until, adapter, state}, opts, piece, length, [])
  end

  # What the server's adapter would give for `length`, read `piece` by
  # `piece` with the clock looked at before each.
  defp pieces({until, adapter, state}, opts, piece, left, read) do
    case until - now() do
      gone when gone <= 0 ->
        raise TooSlow

      ms ->
        timeout = opts |> Keyword.get(:read_timeout, 15_000) |> min(ms)
        ask = min(piece, left)

        case adapter.read_req_body(state, Keyword.merge(opts, length: ask, read_length: ask, read_timeout: timeout)) do
          {:ok, data, state} ->
            {:ok, IO.iodata_to_binary([read, data]), {until, adapter, state}}

          {:more, data, state} when byte_size(data) >= left ->
            {:more, IO.iodata_to_binary([read, data]), {until, adapter, state}}

          {:more, data, state} ->
            pieces({until, adapter, state}, opts, piece, left - byte_size(data), [read, data])

          {:error, reason} ->
            {:error, reason}
        end
    end
  end

  # What a reader may ask of the connection besides its body.
  @impl true
  def get_http_protocol({_until, adapter, state}), do: adapter.get_http_protocol(state)
  @impl true
  def get_peer_data({_until, adapter, state}), do: adapter.get_peer_data(state)
  @impl true
  def get_sock_data({_until, adapter, state}), do: adapter.get_sock_data(state)
  @impl true
  def get_ssl_data({_until, adapter, state}), do: adapter.get_ssl_data(state)

  # Nothing is sent through the clock: `stop/1` first.
  @impl true
  def send_resp(_, _, _, _),
    do: raise(ArgumentError, "an answer sent with the body's clock still on: AvelineWeb.BodyClock.stop/1 first")

  @impl true
  def send_file(_, _, _, _, _, _), do: send_resp(nil, nil, nil, nil)
  @impl true
  def send_chunked(_, _, _), do: send_resp(nil, nil, nil, nil)
  @impl true
  def chunk(_, _), do: send_resp(nil, nil, nil, nil)
  @impl true
  def inform(_, _, _), do: send_resp(nil, nil, nil, nil)
  @impl true
  def upgrade(_, _, _), do: send_resp(nil, nil, nil, nil)
  @impl true
  def push(_, _, _), do: send_resp(nil, nil, nil, nil)
end
