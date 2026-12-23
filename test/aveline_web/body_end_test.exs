defmodule AvelineWeb.BodyEndTest do
  @moduledoc """
  A refusal and the request after it, on one real connection (the
  server's own HTTP/1, on a port of the test's; `Phoenix.ConnTest` has no
  connection to spoil). For every way a request with a body is refused:
  the answer is the refusal's, and then either the body had been read and
  the connection is as good as new (a second request on it is answered)
  or the answer said `connection: close` and the server closed it. Never
  a second request that waits, or is read as the tail of the first.
  """
  use AvelineWeb.ChatCase, async: false

  alias AvelineWeb.BodyLimits
  alias AvelineWeb.Plugs.BodyEnd

  @json "application/json"
  @form "multipart/form-data; boundary=b"

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    ws = workspace(owner, "end")
    key = deployer(ws)
    server = start_supervised!({Bandit, plug: AvelineWeb.Endpoint, port: 0, ip: :loopback, startup_log: false})
    {:ok, {_address, port}} = ThousandIsland.listener_info(server)
    %{owner: owner, ws: ws, key: key, port: port}
  end

  # ---------- a client that keeps its connection ----------

  defp open(port) do
    {:ok, socket} = :gen_tcp.connect(~c"localhost", port, [:binary, active: false, send_timeout: 20_000])
    socket
  end

  defp write(socket, method, path, headers, body) do
    head =
      ["#{method} #{path} HTTP/1.1\r\nhost: localhost\r\n", for({k, v} <- headers, do: "#{k}: #{v}\r\n"), "\r\n"]

    # A server that stopped reading may refuse the rest: that is the case under test.
    _ = :gen_tcp.send(socket, [head, body])
    :ok
  end

  defp send_post(socket, path, type, body, headers \\ []),
    do: write(socket, "POST", path, [{"content-type", type}, {"content-length", byte_size(body)} | headers], body)

  # The next answer on the connection, or what became of it, within `ms`.
  defp answer(socket, ms \\ 8_000), do: heading(socket, "", System.monotonic_time(:millisecond) + ms)

  defp heading(socket, got, deadline) do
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

  defp body(_socket, got, length, _deadline) when byte_size(got) >= length, do: binary_part(got, 0, length)

  defp body(socket, got, length, deadline) do
    case :gen_tcp.recv(socket, 0, max(deadline - System.monotonic_time(:millisecond), 0)) do
      {:ok, more} -> body(socket, got <> more, length, deadline)
      {:error, _} -> got
    end
  end

  defp code(body), do: Jason.decode!(body)["error"]["code"]

  # What a connection is good for after a refusal: `:kept` (a second
  # request on it is answered at once), or `:closed` (the refusal said so,
  # and the server closed it). Anything else fails.
  defp afterwards(socket, {_status, headers, _body}) do
    case Map.get(headers, "connection") do
      "close" ->
        write(socket, "GET", "/papi/me", [], "")
        assert answer(socket, 3_000) == :closed, "it said close, and did not"
        :closed

      _ ->
        write(socket, "GET", "/papi/me", [], "")
        assert {200, _, me} = answer(socket, 3_000), "the next request on the connection was not answered"
        assert %{"ok" => true} = Jason.decode!(me)
        :kept
    end
  end

  # One refusal: its status and code, and the connection after it.
  defp refusal(port, send) do
    socket = open(port)
    began = System.monotonic_time(:millisecond)
    send.(socket)
    assert {status, _headers, body} = first = answer(socket)
    # A body that is all there is refused at once: nothing is waited for that will not come.
    took = System.monotonic_time(:millisecond) - began
    assert took < 3_000, "the refusal took #{took} ms"
    after_it = afterwards(socket, first)
    :gen_tcp.close(socket)
    {status, code(body), after_it}
  end

  defp bearer(key), do: [{"authorization", "Bearer " <> key}]
  defp part(name, value), do: "--b\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n\r\n" <> value <> "\r\n"

  defp file(name, value),
    do:
      "--b\r\ncontent-disposition: form-data; name=\"#{name}\"; filename=\"a.png\"\r\n" <>
        "content-type: image/png\r\n\r\n" <> value <> "\r\n"

  defp form(parts), do: Enum.join(parts) <> "--b--\r\n"
  defp long_json(bytes), do: ~s({"title":"T","why":"w","body":") <> String.duplicate("a", bytes) <> ~s("})
  defp dense, do: ~s({"x":[) <> String.duplicate(~s({"a":1},), 150_000) <> ~s({"a":1}]})

  # ---------- a parser raised: the connection's own account is lost, so it closes ----------

  test "a body longer than its door reads: the sentence, then closed", ctx do
    over = long_json(BodyLimits.json_bytes())
    docs = api(ctx.ws) <> "/docs"
    messages = api(ctx.ws) <> "/messages"

    for {door, send} <- [
          {"outside a workspace", &send_post(&1, "/papi/auth/start", @json, over)},
          {"the agent's JSON door", &send_post(&1, docs, @json, over, bearer(ctx.key))},
          {"JSON at a door that takes images", &send_post(&1, messages, @json, over, bearer(ctx.key))},
          {"a multipart's fields",
           &send_post(&1, messages, @form, form([part("text", String.duplicate("a", 1_000_001))]), bearer(ctx.key))},
          {"a multipart's files",
           &send_post(
             &1,
             messages,
             @form,
             form([part("text", "x"), file("images[]", :binary.copy("x", 25_000_001))]),
             bearer(ctx.key)
           )}
        ] do
      assert refusal(ctx.port, send) == {413, "too_large", :closed}, door
    end

    sync = api(ctx.ws) <> "/skills/sync"

    assert refusal(ctx.port, &send_post(&1, sync, @json, :binary.copy(" ", 8_000_001), bearer(ctx.key))) ==
             {422, "sync_too_big", :closed}

    assert Aveline.Chat.UploadSlots.held() == {0, %{}}
  end

  test "several times the length, and still the sentence: the rest is read away first", ctx do
    docs = api(ctx.ws) <> "/docs"

    for megabytes <- [2, 8, 30] do
      body = long_json(megabytes * 1_000_000)

      assert refusal(ctx.port, &send_post(&1, docs, @json, body, bearer(ctx.key))) == {413, "too_large", :closed},
             "#{megabytes} MB"

      assert refusal(ctx.port, &send_post(&1, "/papi/auth/start", @json, body)) == {413, "too_large", :closed},
             "#{megabytes} MB"
    end
  end

  test "JSON too dense to decode, or not JSON: a 400, then closed (it was read, but only the parser knew)", ctx do
    docs = api(ctx.ws) <> "/docs"

    for {what, body} <- [
          {"dense", dense()},
          {"not JSON", "{not json"},
          {"long and not JSON", "{" <> String.duplicate("a", 400_000)},
          {"not UTF-8", <<"{\"a\":\"", 0xFF, "\"}">>}
        ] do
      assert refusal(ctx.port, &send_post(&1, "/papi/auth/start", @json, body)) == {400, "bad_request", :closed}, what

      assert refusal(ctx.port, &send_post(&1, docs, @json, body, bearer(ctx.key))) == {400, "bad_request", :closed},
             what
    end

    broken = "--b\r\ncontent-disposition: form-data; name=\"text\"\r\n\r\nno end"
    messages = api(ctx.ws) <> "/messages"
    assert {400, "bad_request", :closed} = refusal(ctx.port, &send_post(&1, messages, @form, broken, bearer(ctx.key)))
  end

  # ---------- refused before the body is read: it is read away, the answer given, and closed ----------

  test "a refusal that never read the body: the answer, then closed; one that read it keeps the connection", ctx do
    body = long_json(1_000_000)
    docs = api(ctx.ws) <> "/docs"
    messages = api(ctx.ws) <> "/messages"
    upload = form([part("text", "x"), file("images[]", :binary.copy("x", 1_000_000))])

    # Both of the agent's upload slots taken: a third upload is told to wait.
    agent_id =
      Repo.query!("SELECT id FROM agents WHERE kind = 'deployer' ORDER BY id DESC LIMIT 1", []).rows |> hd() |> hd()

    {:ok, one} = Aveline.Chat.UploadSlots.acquire("agent:#{agent_id}")
    {:ok, two} = Aveline.Chat.UploadSlots.acquire("agent:#{agent_id}")
    assert refusal(ctx.port, &send_post(&1, messages, @form, upload, bearer(ctx.key))) == {429, "upload_busy", :closed}
    Aveline.Chat.UploadSlots.release(one)
    Aveline.Chat.UploadSlots.release(two)

    for {what, send, expected} <- [
          {"a form at a JSON door", &send_post(&1, docs, @form, upload, bearer(ctx.key)),
           {415, "unsupported_media_type", :closed}},
          {"a key that is nobody's", &send_post(&1, docs, @json, body, bearer("avk_" <> String.duplicate("0", 40))),
           {404, "not_found", :closed}},
          {"no key at all", &send_post(&1, docs, @json, body), {404, "not_found", :closed}},
          {"no session at a workspace's door", &send_post(&1, papi(ctx.ws) <> "/docs", @json, body),
           {404, "not_found", :closed}},
          {"an address that names nothing", &send_post(&1, "/papi/workspaces/no-such-place/docs", @json, body),
           {404, "not_found", :closed}},
          {"a body read, and refused by a rule",
           &send_post(&1, docs, @json, ~s({"title":"","body":"b","why":"w"}), bearer(ctx.key)),
           {422, "validation_failed", :kept}}
        ] do
      assert refusal(ctx.port, send) == expected, what
    end
  end

  test "a session's request without its CSRF token, its body read by the endpoint: refused, the connection kept", ctx do
    socket = open(ctx.port)
    write(socket, "GET", "/papi/me", [], "")
    assert {200, headers, _} = answer(socket)
    # Any session cookie the server set (a signed-out reader has a CSRF token of their own).
    cookie = headers |> Map.get("set-cookie", "") |> String.split(";") |> hd()
    send_post(socket, "/papi/workspaces", @json, long_json(1_000_000), [{"cookie", cookie}])
    assert {status, _, body} = first = answer(socket)
    assert {status, code(body)} in [{403, "csrf"}, {401, "signed_out"}]
    assert afterwards(socket, first) == :kept
  end

  # ---------- more than is read away, or slower ----------

  test "a body past what is read away is cut: the answer says close", ctx do
    huge = :binary.copy("a", BodyEnd.most_bytes() + 4_000_000)
    docs = api(ctx.ws) <> "/docs"
    socket = open(ctx.port)
    send_post(socket, docs, @json, huge, bearer("avk_" <> String.duplicate("0", 40)))

    case answer(socket) do
      # The answer, if the client got to read it before the close.
      {404, headers, _} = first ->
        assert headers["connection"] == "close"
        assert afterwards(socket, first) == :closed

      :closed ->
        :ok
    end
  end

  test "a body that stops coming is waited for no longer than the most, then closed", ctx do
    docs = api(ctx.ws) <> "/docs"
    socket = open(ctx.port)
    # 2 MB promised, 1,000 bytes sent.
    write(socket, "POST", docs, [{"content-type", @json}, {"content-length", 2_000_000}], String.duplicate("a", 1_000))
    began = System.monotonic_time(:millisecond)
    assert {404, headers, _} = first = answer(socket, BodyEnd.most_ms() + 3_000)
    took = System.monotonic_time(:millisecond) - began
    assert took >= BodyEnd.most_ms() - 500 and took < BodyEnd.most_ms() + 2_000, "#{took} ms"
    assert headers["connection"] == "close"
    assert afterwards(socket, first) == :closed
  end

  test "an answer that is no refusal is left alone", ctx do
    socket = open(ctx.port)
    send_post(socket, api(ctx.ws) <> "/docs", @json, ~s({"title":"Kept","body":"b","why":"w"}), bearer(ctx.key))
    assert {200, headers, _} = first = answer(socket)
    refute Map.has_key?(headers, "connection") and headers["connection"] == "close"
    assert afterwards(socket, first) == :kept
  end
end
