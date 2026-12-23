defmodule AvelineWeb.RawHttp do
  @moduledoc """
  The server's own HTTP/1 on a port of the test's, and a client that is
  a bare socket: what a connection does after an answer, and how a body
  that comes slowly is read, are things `Phoenix.ConnTest` has no
  connection to show.
  """

  @doc "The endpoint, listening for the test: its port."
  def listen do
    server =
      ExUnit.Callbacks.start_supervised!(
        {Bandit, plug: AvelineWeb.Endpoint, port: 0, ip: :loopback, startup_log: false}
      )

    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    port
  end

  def open(port) do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false, send_timeout: 20_000])
    socket
  end

  def write(socket, method, path, headers, body) do
    head =
      ["#{method} #{path} HTTP/1.1\r\nhost: localhost\r\n", for({k, v} <- headers, do: "#{k}: #{v}\r\n"), "\r\n"]

    # A server that stopped reading may refuse the rest: that is the case under test.
    _ = :gen_tcp.send(socket, [head, body])
    :ok
  end

  def send_post(socket, path, type, body, headers \\ []),
    do: write(socket, "POST", path, [{"content-type", type}, {"content-length", byte_size(body)} | headers], body)

  # The next answer on the connection, or what became of it, within `ms`.
  def answer(socket, ms \\ 8_000), do: heading(socket, "", System.monotonic_time(:millisecond) + ms)

  def heading(socket, got, deadline) do
    case :binary.split(got, "\r\n\r\n") do
      [head, rest] ->
        ["HTTP/1.1 " <> status | lines] = String.split(head, "\r\n")

        headers =
          Map.new(lines, fn line ->
            [k, v] = String.split(line, ": ", parts: 2)
            {String.downcase(k), v}
          end)

        length = String.to_integer(Map.get(headers, "content-length", "0"))
        {String.to_integer(binary_part(status, 0, 3)), headers, body(socket, rest, length, deadline)}

      [_] ->
        case :gen_tcp.recv(socket, 0, max(deadline - System.monotonic_time(:millisecond), 0)) do
          {:ok, more} -> heading(socket, got <> more, deadline)
          {:error, :timeout} -> :waited
          {:error, _} -> :closed
        end
    end
  end

  def body(_socket, got, length, _deadline) when byte_size(got) >= length, do: binary_part(got, 0, length)

  def body(socket, got, length, deadline) do
    case :gen_tcp.recv(socket, 0, max(deadline - System.monotonic_time(:millisecond), 0)) do
      {:ok, more} -> body(socket, got <> more, length, deadline)
      {:error, _} -> got
    end
  end

  @doc """
  The request's head (with the body's length), then the body at `rate`
  bytes a second, a tenth of a second's worth at a time; `:ok`, or what
  the socket said when it would take no more.
  """
  def send_slowly(socket, method, path, headers, body, rate) do
    write(socket, method, path, [{"content-length", byte_size(body)} | headers], "")
    piece = max(div(rate, 10), 1)

    for(<<part::binary-size(piece) <- body>>, do: part)
    |> Kernel.++([binary_part(body, byte_size(body) - rem(byte_size(body), piece), rem(byte_size(body), piece))])
    |> Enum.reduce_while(:ok, fn part, :ok ->
      Process.sleep(100)
      if :gen_tcp.send(socket, part) == :ok, do: {:cont, :ok}, else: {:halt, :refused}
    end)
  end
end
