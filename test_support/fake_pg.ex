defmodule Aveline.FakePg do
  @moduledoc """
  A hostile "Postgres" for the queries' tests: it speaks just enough of
  the protocol to be dialled (trust sign-in), then misbehaves without any
  SQL: `:flood_rows` answers the first statement (the driver's type
  bootstrap) with well-formed type rows, each 1 MB, forever, which the
  driver keeps; `:huge_error` refuses the sign-in with a
  100 MB error message; `:notice_flood` sends 1 MB notices forever after
  the sign-in; `:silent` never answers at all. It serves until stopped.

  And a server for the dial's failures: `{:refuse, sqlstate}` refuses
  the sign-in with that code (no TLS asked); `:no_tls` answers a TLS
  request "no"; `{:tls, cert}` (`Aveline.FakeCert`) speaks TLS with that
  certificate, then refuses the sign-in (28P01), so a dial that got that
  far reads as a refused sign-in, not as TLS.
  """

  @type mode ::
          :flood_rows
          | :huge_error
          | :notice_flood
          | :silent
          | {:refuse, String.t()}
          | :no_tls
          | {:tls, Aveline.FakeCert.t()}

  @spec start(mode()) :: {:inet.port_number(), pid()}
  def start(mode) do
    {:ok, listen} = :gen_tcp.listen(0, [:binary, active: false, reuseaddr: true, ip: {127, 0, 0, 1}])
    {:ok, port} = :inet.port(listen)
    pid = spawn(fn -> accept(listen, mode) end)
    :ok = :gen_tcp.controlling_process(listen, pid)
    {port, pid}
  end

  @doc """
  Stop the server and every connection it serves (they are linked to it),
  and return once all of them are gone: a connection dies of its link
  asynchronously, holding its socket and what it was sending until then.
  """
  @spec stop(pid()) :: :ok
  def stop(pid) do
    links = with {:links, links} <- Process.info(pid, :links), do: links
    refs = for p <- [pid | links], is_pid(p), do: Process.monitor(p)
    Process.exit(pid, :kill)

    for ref <- refs do
      receive do
        {:DOWN, ^ref, :process, _, _} -> :ok
      end
    end

    :ok
  end

  defp accept(listen, mode) do
    case :gen_tcp.accept(listen) do
      {:ok, sock} ->
        server = spawn_link(fn -> receive(do: (:go -> serve(sock, mode))) end)
        :ok = :gen_tcp.controlling_process(sock, server)
        send(server, :go)
        accept(listen, mode)

      _ ->
        :ok
    end
  end

  @ssl_request <<8::32, 80_877_103::32>>

  defp serve(sock, {:refuse, code}) do
    with {:ok, <<len::32>>} <- :gen_tcp.recv(sock, 4, 5_000),
         {:ok, _startup} <- :gen_tcp.recv(sock, len - 4, 5_000),
         do: send_msg(sock, ?E, refusal(code))

    :gen_tcp.close(sock)
  end

  defp serve(sock, :no_tls) do
    with {:ok, @ssl_request} <- :gen_tcp.recv(sock, 8, 5_000), do: :gen_tcp.send(sock, "N")
    :gen_tcp.close(sock)
  end

  defp serve(sock, {:tls, cert}) do
    with {:ok, @ssl_request} <- :gen_tcp.recv(sock, 8, 5_000),
         :ok <- :gen_tcp.send(sock, "S"),
         {:ok, tls} <- :ssl.handshake(sock, [cert: cert.cert, key: cert.key], 5_000) do
      with {:ok, <<len::32>>} <- :ssl.recv(tls, 4, 5_000),
           {:ok, _startup} <- :ssl.recv(tls, len - 4, 5_000),
           do: :ssl.send(tls, frame(?E, refusal("28P01")))

      :ssl.close(tls)
    end

    :gen_tcp.close(sock)
  end

  defp serve(sock, mode) do
    with {:ok, <<len::32>>} <- :gen_tcp.recv(sock, 4, 5_000),
         {:ok, _startup} <- :gen_tcp.recv(sock, len - 4, 5_000) do
      case mode do
        :silent ->
          # Reads the startup and never answers (the dial waits its 5 s).
          receive do
          end

        :huge_error ->
          # Streamed: the message says 100 MB and comes 1 MB at a time.
          size = 100_000_000
          head = ["SFATAL", 0, "C28P01", 0, "M"]
          :gen_tcp.send(sock, [?E, <<IO.iodata_length(head) + size + 2 + 4::32>> | head])
          chunk = :binary.copy("x", 1_000_000)

          Enum.reduce_while(1..100, :ok, fn _, _ ->
            if :gen_tcp.send(sock, chunk) == :ok, do: {:cont, :ok}, else: {:halt, :ok}
          end)

          :gen_tcp.send(sock, [0, 0])

        :notice_flood ->
          ready(sock)
          notice = ["SNOTICE", 0, "C00000", 0, "M", :binary.copy("n", 1_000_000), 0, 0]
          forever(fn -> send_msg(sock, ?N, notice) end)

        :flood_rows ->
          ready(sock)
          # Whatever the first statement is (the driver's type bootstrap):
          # a text column, then rows until the client goes.
          {:ok, _} = :gen_tcp.recv(sock, 0, 5_000)

          send_msg(sock, ?T, [
            <<10::16>>
            | for(n <- 1..10, do: ["c#{n}", 0, <<0::32, 0::16, 25::32, -1::signed-16, -1::signed-32, 0::16>>])
          ])

          # Rows the driver keeps (a type each, its name 1 MB long).
          cols = ["1", :binary.copy("r", 1_000_000), "S", "textsend", "textrecv", "textout", "textin", "0", "0", "{}"]
          row = [<<10::16>> | Enum.map(cols, &[<<byte_size(&1)::32>>, &1])]
          forever(fn -> send_msg(sock, ?D, row) end)
      end
    end

    :gen_tcp.close(sock)
  end

  defp ready(sock) do
    send_msg(sock, ?R, <<0::32>>)
    send_msg(sock, ?S, ["server_version", 0, "16.0", 0])
    send_msg(sock, ?S, ["client_encoding", 0, "UTF8", 0])
    send_msg(sock, ?K, <<1::32, 2::32>>)
    send_msg(sock, ?Z, "I")
  end

  defp forever(fun) do
    case fun.() do
      :ok -> forever(fun)
      _ -> :ok
    end
  end

  defp refusal(code), do: ["SFATAL", 0, "C", code, 0, "Mrefused by the fake", 0, 0]

  defp send_msg(sock, type, body), do: :gen_tcp.send(sock, frame(type, body))

  defp frame(type, body) do
    body = IO.iodata_to_binary(body)
    [type, <<byte_size(body) + 4::32>>, body]
  end
end
