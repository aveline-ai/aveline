defmodule AvelineWeb.Plugs.BodyEnd do
  @moduledoc """
  What becomes of a request's body when the answer is a refusal (first in
  the endpoint, so its work is the last thing before the answer is
  written, after an upload's slot is given back).

  A refusal is often written before the body is read (a door that turns
  the caller away, a 415, a 429, a body longer than its door reads). On
  HTTP/1 the body is still on the connection then, and whatever is left
  of it would be read as the next request, or waited for in its place.
  So, for every answer of 400 and over to a request that carries a body:

    * if nothing of the body is left unread (a parser read it and a rule
      refused it), the answer goes as it is and the connection is kept;
    * otherwise the rest of the body is read and thrown away first,
      `most_bytes/0` and `most_ms/0` at most, whichever comes first, a
      piece at a time (nothing is kept), so that a client still sending
      has finished, or nearly, when the answer comes, and reads it; and
      the answer says `connection: close`, and the server closes it. A
      body many times a door's length, or a slow one, is cut at the most:
      such a client may see the connection fail rather than the answer.

  The connection closes even when the whole body was thrown away: what is
  read while the answer is being sent (a `before_send` callback, the only
  place every refusal passes) is not counted by the server's own account
  of the connection, which `Plug.Conn.send_resp/1` takes from before the
  callbacks ran. A closed connection is always right; a kept one would
  be wrong by exactly the bytes read here.

  Two cases know more than the connection does. A parser that raised
  took the connection's account of what it read with it
  (`AvelineWeb.Plugs.ChatBody`, `AvelineWeb.Plugs.Parsers`), so the
  rescuer says which: after `read/1` nothing is left to throw away; after
  `partly_read/1` the rest is read until it stops coming for `quiet_ms/0`,
  since how much is left is no longer known. Both close.

  The most that is thrown away is more than any door reads (26 MB, a
  message's), and the time less than an upload of that may take, so a
  refusal costs the server no more than the request it refuses. An
  upload's slot is given back before any of it.
  """

  @behaviour Plug

  import Plug.Conn

  @most_bytes 32_000_000
  @most_ms 5_000
  @quiet_ms 300
  @piece 65_536

  @spec most_bytes() :: pos_integer()
  def most_bytes, do: @most_bytes

  @spec most_ms() :: pos_integer()
  def most_ms, do: @most_ms

  @spec quiet_ms() :: pos_integer()
  def quiet_ms, do: @quiet_ms

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts), do: if(body?(conn), do: register_before_send(conn, &settle/1), else: conn)

  @doc "The body was read whole by a parser that then raised: nothing is left of it."
  @spec read(Plug.Conn.t()) :: Plug.Conn.t()
  def read(conn), do: put_private(conn, :body_end, :read)

  @doc "A parser raised part of the way through the body: how much is left is not known."
  @spec partly_read(Plug.Conn.t()) :: Plug.Conn.t()
  def partly_read(conn), do: put_private(conn, :body_end, :partly_read)

  defp body?(conn) do
    get_req_header(conn, "transfer-encoding") != [] or
      Enum.any?(get_req_header(conn, "content-length"), &(&1 != "0"))
  end

  defp settle(%Plug.Conn{status: status} = conn) when is_integer(status) and status >= 400 do
    case {get_http_protocol(conn) in [:"HTTP/1.0", :"HTTP/1.1"], conn.private[:body_end]} do
      # HTTP/2 ends the stream, not the connection: nothing to do.
      {false, _} ->
        conn

      {true, :read} ->
        close(conn)

      {true, :partly_read} ->
        {_, conn} = discard(conn, @quiet_ms)
        close(conn)

      {true, _} ->
        case discard(conn, @most_ms) do
          {:nothing, conn} -> conn
          {_, conn} -> close(conn)
        end
    end
  end

  defp settle(conn), do: conn

  defp close(conn), do: put_resp_header(conn, "connection", "close")

  # `:nothing`: none of the body was left to read. `:ended`: its rest was
  # read to the end. `:cut`: the most was reached, or it stopped coming.
  defp discard(conn, quiet_ms),
    do: discard(conn, quiet_ms, System.monotonic_time(:millisecond) + @most_ms, @most_bytes, :nothing)

  defp discard(conn, quiet_ms, deadline, left, so_far) do
    wait = min(quiet_ms, deadline - System.monotonic_time(:millisecond))

    if wait <= 0 or left <= 0 do
      {:cut, conn}
    else
      case read_body(conn, length: @piece, read_length: @piece, read_timeout: wait) do
        {:ok, "", conn} -> {so_far, conn}
        {:ok, _data, conn} -> {:ended, conn}
        {:more, data, conn} -> discard(conn, quiet_ms, deadline, left - max(byte_size(data), 1), :ended)
        {:error, _reason} -> {:cut, conn}
      end
    end
  rescue
    # The server's own error for a read that timed out, or a body it cannot follow.
    _ -> {:cut, conn}
  catch
    _, _ -> {:cut, conn}
  end
end
