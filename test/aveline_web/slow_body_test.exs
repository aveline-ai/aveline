defmodule AvelineWeb.SlowBodyTest do
  @moduledoc """
  A body that comes slowly, on a real connection (`AvelineWeb.RawHttp`):
  a sender that is moving gets there, at the speeds a poor line has, and
  one that stops is told so in the API's own words after the 15 s a read
  is given, with nothing in the log (`AvelineWeb.BodyLimits`). All at
  once, so the whole takes as long as the slowest.
  """
  use AvelineWeb.ChatCase, async: false

  import AvelineWeb.RawHttp
  import ExUnit.CaptureLog

  @json [{"content-type", "application/json"}]
  @form [{"content-type", "multipart/form-data; boundary=b"}]

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    ws = workspace(owner, "slow")
    # Another account, with a workspace of its own: an account's uploads are two at a time.
    other = account("other")
    %{owner: owner, ws: ws, key: deployer(ws), other: other, other_ws: workspace(other, "slow-too"), port: listen()}
  end

  defp bearer(key), do: [{"authorization", "Bearer " <> key}]

  defp session(user) do
    me = user |> signed_in() |> get("/papi/me")
    [cookie] = Plug.Conn.get_resp_header(me, "set-cookie")
    [{"cookie", cookie |> String.split(";") |> hd()}, {"x-csrf-token", Jason.decode!(me.resp_body)["csrf"]}]
  end

  defp doc(title, bytes),
    do: Jason.encode!(%{"title" => title, "why" => "w", "body" => String.duplicate("a", bytes)})

  defp picture(bytes) do
    "--b\r\ncontent-disposition: form-data; name=\"text\"\r\n\r\nx\r\n" <>
      "--b\r\ncontent-disposition: form-data; name=\"images[]\"; filename=\"a.png\"\r\n" <>
      "content-type: image/png\r\n\r\n" <> :binary.copy("x", bytes) <> "\r\n--b--\r\n"
  end

  # The whole body at `rate` bytes a second: the answer, and how long it took.
  defp slowly(port, path, headers, body, rate) do
    socket = open(port)
    began = System.monotonic_time(:millisecond)
    send_slowly(socket, "POST", path, headers, body, rate)
    {status, _headers, answer} = answer(socket, 20_000)
    {status, Jason.decode!(answer), System.monotonic_time(:millisecond) - began}
  end

  # Half the body, and then nothing: the answer, its headers, and how long it took.
  defp stalled(port, path, headers, body) do
    socket = open(port)
    began = System.monotonic_time(:millisecond)
    half = binary_part(body, 0, div(byte_size(body), 2))
    write(socket, "POST", path, [{"content-length", byte_size(body)} | headers], half)
    {status, answer_headers, answer} = answer(socket, 25_000)
    {status, answer_headers["connection"], Jason.decode!(answer)["error"], System.monotonic_time(:millisecond) - began}
  end

  test "a slow sender that keeps moving is read; one that stops is told, in the API's words", ctx do
    docs = api(ctx.ws) <> "/docs"
    messages = api(ctx.ws) <> "/messages"
    agent = bearer(ctx.key)
    session = session(ctx.owner)
    other = session(ctx.other)
    other_ws = ctx.other_ws
    port = ctx.port

    cases = %{
      # 90 KB of doc: 18 s, 4.5 s and 1.8 s.
      :doc_5 => fn -> slowly(port, docs, @json ++ agent, doc("Five", 90_000), 5_000) end,
      :doc_20 => fn -> slowly(port, docs, @json ++ agent, doc("Twenty", 90_000), 20_000) end,
      :doc_50 => fn -> slowly(port, docs, @json ++ agent, doc("Fifty", 90_000), 50_000) end,
      # Outside a workspace (the endpoint's parser): 60 KB at 4 KB a second, 15 s.
      :outside => fn ->
        slowly(port, "/papi/auth/start", @json, Jason.encode!(%{"email" => String.duplicate("a", 60_000)}), 4_000)
      end,
      # A picture of 2 MB at 100 KB a second (20 s), and one of 150 KB at 6 KB a second (25 s).
      :picture_100 => fn -> slowly(port, messages, @form ++ agent, picture(2_000_000), 100_000) end,
      :picture_6 => fn -> slowly(port, messages, @form ++ agent, picture(150_000), 6_000) end,
      # Senders that stop half way.
      :stalled_doc => fn -> stalled(port, docs, @json ++ agent, doc("Stalled", 90_000)) end,
      :stalled_outside => fn ->
        stalled(port, "/papi/auth/start", @json, Jason.encode!(%{"email" => String.duplicate("a", 60_000)}))
      end,
      :stalled_logo => fn -> stalled(port, papi(other_ws) <> "/logo", @form ++ other, picture(300_000)) end,
      :stalled_photo => fn ->
        stalled(port, "/papi/me/photo", [{"content-type", "image/jpeg"} | session], :binary.copy(<<0xFF>>, 100_000))
      end
    }

    {got, log} =
      with_log(fn ->
        cases
        |> Enum.map(fn {name, run} -> {name, Task.async(run)} end)
        |> Map.new(fn {name, task} -> {name, Task.await(task, 60_000)} end)
      end)

    # Slow and moving: read whole. The docs are saved.
    for name <- [:doc_5, :doc_20, :doc_50] do
      assert {200, %{"ok" => true}, _took} = got[name], inspect(name)
    end

    assert {_, _, took} = got[:doc_5]
    assert took > 15_000, "the slowest doc took #{took} ms: no slower than a read's time, so it shows nothing"

    # Read whole, and answered for what they are (a page with no
    # token; bytes that are no picture), not for their pace.
    assert {403, %{"error" => %{"code" => "csrf"}}, _} = got[:outside]

    for name <- [:picture_100, :picture_6] do
      assert {422, %{"error" => %{"code" => "validation_failed"}}, _} = got[name], inspect(name)
    end

    # Stopped: the 408 in the envelope after a read's 15 s, and closed.
    slow = %{"code" => "too_slow", "message" => AvelineWeb.BodyLimits.too_slow()}

    for name <- [:stalled_doc, :stalled_outside, :stalled_logo] do
      assert {408, "close", ^slow, took} = got[name], inspect(name)
      assert took in 14_500..18_000, "#{inspect(name)}: #{took} ms"
    end

    # The photo's door says its own.
    assert {422, "close", %{"message" => "The photo took too long to arrive. Try again."}, took} = got[:stalled_photo]
    assert took in 14_500..18_000

    # A poor line is no error of ours.
    refute log =~ "[error]"
    assert Aveline.Chat.UploadSlots.held() == {0, %{}}
  end

  test "the whole body has a clock: a sender that keeps every piece alive and is too slow over all is cut", ctx do
    # The minute every body is given, made 3 s: the rest of the clock is the length at the floor.
    Application.put_env(:aveline, :body_clock_ms, 3_000)
    on_exit(fn -> Application.delete_env(:aveline, :body_clock_ms) end)

    agent = bearer(ctx.key)
    port = ctx.port
    docs = api(ctx.ws) <> "/docs"
    messages = api(ctx.ws) <> "/messages"

    # 12 KB of JSON at 1.2 KB a second needs 10 s and has 3 + 6; 60 KB of
    # picture at 5 KB a second needs 12 s and has 3 + 7.5. Each piece
    # would have come within its own 15 s.
    cut = fn path, headers, body, rate ->
      socket = open(port)
      began = System.monotonic_time(:millisecond)
      Task.start(fn -> send_slowly(socket, "POST", path, headers, body, rate) end)
      {status, answer_headers, answer} = answer(socket, 20_000)

      {status, answer_headers["connection"], Jason.decode!(answer)["error"]["code"],
       System.monotonic_time(:millisecond) - began}
    end

    {got, log} =
      with_log(fn ->
        [
          doc: fn -> cut.(docs, @json ++ agent, doc("Slow over all", 12_000 - 40), 1_200) end,
          outside: fn ->
            cut.("/papi/auth/start", @json, Jason.encode!(%{"email" => String.duplicate("a", 12_000)}), 1_200)
          end,
          picture: fn -> cut.(messages, @form ++ agent, picture(60_000), 5_000) end
        ]
        |> Enum.map(fn {name, run} -> {name, Task.async(run)} end)
        |> Map.new(fn {name, task} -> {name, Task.await(task, 30_000)} end)
      end)

    assert {408, "close", "too_slow", took} = got.doc
    assert took in 8_500..10_000, "#{took} ms"
    assert {408, "close", "too_slow", took} = got.outside
    assert took in 8_500..10_000, "#{took} ms"
    assert {408, "close", "too_slow", took} = got.picture
    assert took in 10_000..11_800, "#{took} ms"

    refute log =~ "[error]"
    # The slot is given back with the answer.
    assert Aveline.Chat.UploadSlots.held() == {0, %{}}
    assert %{"docs" => docs} = person_get(ctx.ws, ctx.owner, "/docs") |> ok!()
    refute Enum.any?(docs, &(&1["title"] == "Slow over all"))
  end

  # The whole clock made short (a body with no length has its door's most at the floor, minutes of it).
  defp whole_clock(ms) do
    Application.put_env(:aveline, :body_clock_most_ms, ms)
    on_exit(fn -> Application.delete_env(:aveline, :body_clock_most_ms) end)
  end

  # Every answer the endpoint goes to send, as `{:sent, status, path}` to the test.
  defp answers_sent do
    test = self()
    name = {__MODULE__, make_ref()}

    :telemetry.attach(
      name,
      [:phoenix, :endpoint, :stop],
      fn _event, _measures, %{conn: conn}, _ -> send(test, {:sent, conn.status, conn.request_path}) end,
      nil
    )

    on_exit(fn -> :telemetry.detach(name) end)
  end

  test "a body without its length, in chunks of a byte, is ended at the clock", ctx do
    whole_clock(2_000)
    answers_sent()

    port = ctx.port
    agent = bearer(ctx.key)
    session = session(ctx.owner)
    chunked = [{"transfer-encoding", "chunked"}]

    # A chunk of one byte every half second: each chunk is in time by the
    # server's count, and the piece they are read into never fills.
    dripped = fn path, headers ->
      socket = open(port)
      began = System.monotonic_time(:millisecond)
      write(socket, "POST", path, chunked ++ headers, "1\r\n{\r\n")

      {:ok, drip} =
        Task.start(fn ->
          Stream.repeatedly(fn -> Process.sleep(500) && :gen_tcp.send(socket, "1\r\n \r\n") end)
          |> Enum.find(&(&1 != :ok))
        end)

      got =
        case answer(socket, 15_000) do
          {status, headers, body} -> {status, headers["connection"], Jason.decode!(body)["error"]["code"]}
          other -> other
        end

      Process.exit(drip, :kill)
      {got, System.monotonic_time(:millisecond) - began}
    end

    {got, log} =
      with_log(fn ->
        [
          doc: fn -> dripped.(api(ctx.ws) <> "/docs", @json ++ agent) end,
          person_doc: fn -> dripped.(papi(ctx.ws) <> "/docs", @json ++ session) end,
          picture: fn -> dripped.(api(ctx.ws) <> "/messages", @form ++ agent) end,
          logo: fn -> dripped.(papi(ctx.other_ws) <> "/logo", @form ++ session(ctx.other)) end,
          outside: fn -> dripped.("/papi/auth/start", @json) end
        ]
        |> Enum.map(fn {name, run} -> {name, Task.async(run)} end)
        |> Map.new(fn {name, task} -> {name, Task.await(task, 30_000)} end)
      end)

    for {name, {answer, took}} <- got do
      # No read comes back to be told the time: the connection is ended
      # from outside, a little past the 2 s, with no answer.
      assert answer == :closed, inspect(name)
      assert took in 2_000..3_500, "#{inspect(name)}: #{took} ms"
    end

    refute log =~ "[error]"
    wait_until(fn -> Aveline.Chat.UploadSlots.held() == {0, %{}} end)

    # Each request reached its refusal: the watch shut the connection's
    # reading side and the request went on to the 408 it could no longer
    # deliver. (A watch that cannot find the server's socket kills the
    # request instead, and no 408 is on its way: after an upgrade of
    # Bandit or Thousand Island, that is what this says. docs/deploy.md.)
    for path <- [
          api(ctx.ws) <> "/docs",
          papi(ctx.ws) <> "/docs",
          api(ctx.ws) <> "/messages",
          papi(ctx.other_ws) <> "/logo",
          "/papi/auth/start"
        ] do
      assert_receive {:sent, 408, ^path}, 1_000, "#{path} did not reach its refusal"
    end
  end

  test "a body that ends just as the watch cuts in: every answer is either on a good connection or says close", ctx do
    whole_clock(1_000)
    port = ctx.port
    docs = api(ctx.ws) <> "/docs"
    agent = bearer(ctx.key)
    cut = 1_000 + AvelineWeb.BodyClock.grace_ms()

    # A doc with no length, then a chunk of one space every 100 ms (so
    # that the read in hand never times out), its end sent `late` ms
    # either side of the cut.
    one = fn late ->
      body = doc("Swept #{late}", 10)
      socket = open(port)
      began = System.monotonic_time(:millisecond)

      write(
        socket,
        "POST",
        docs,
        [{"transfer-encoding", "chunked"} | @json ++ agent],
        "#{Integer.to_string(byte_size(body), 16)}\r\n#{body}\r\n"
      )

      for _ <- 1..div(cut + late - 50, 100) do
        Process.sleep(100)
        :gen_tcp.send(socket, "1\r\n \r\n")
      end

      Process.sleep(max(began + cut + late - System.monotonic_time(:millisecond), 0))
      :gen_tcp.send(socket, "0\r\n\r\n")

      case answer(socket, 5_000) do
        {status, headers, _} = first ->
          if headers["connection"] == "close" do
            {late, status, :says_close}
          else
            # Kept: then it must carry another request.
            write(socket, "GET", "/papi/me", [], "")

            {late, status,
             if(match?({200, _, _}, answer(socket, 3_000)), do: :kept_and_good, else: {:kept_and_dead, first})}
          end

        :closed ->
          {late, nil, :closed}
      end
    end

    # Every millisecond from 30 before the cut to 150 after (the server's
    # clock starts a little after the client's), a third of them at a time.
    got =
      for offset <- 0..2,
          answer <-
            (-30 + offset)..150//3 |> Enum.map(&Task.async(fn -> one.(&1) end)) |> Enum.map(&Task.await(&1, 20_000)),
          do: answer

    for {late, _status, what} <- got do
      assert what in [:says_close, :kept_and_good, :closed], "#{late} ms from the cut: #{inspect(what)}"
    end

    # The sweep crossed the cut: some were read whole, and some were not.
    assert Enum.any?(got, &match?({_, 200, _}, &1))
    assert Enum.any?(got, fn {_, status, _} -> status != 200 end)
  end

  test "over HTTP/2, a body with its length that is too slow over all: the clock's own 408, not a killed stream", ctx do
    whole_clock(3_000)
    path = Path.join(System.tmp_dir!(), "slow-body-#{System.unique_integer([:positive])}.json")
    File.write!(path, doc("Slow over HTTP/2", 20_000))
    on_exit(fn -> File.rm(path) end)

    # 20 KB at 2 KB a second: its first piece (16 KB) comes back to the
    # clock at about 8 s, long after the 3 s; the watch waits for that.
    curl =
      "curl -s -m 30 --http2-prior-knowledge --limit-rate 2k -X POST -H 'content-type: application/json' " <>
        "-H 'authorization: Bearer #{ctx.key}' --data-binary @#{path} " <>
        "-w ' %{http_code} %{http_version}' http://localhost:#{ctx.port}#{api(ctx.ws)}/docs"

    {{out, _}, log} = with_log(fn -> System.cmd("sh", ["-c", curl], stderr_to_stdout: true) end)

    assert out ==
             ~s({"ok":false,"error":{"code":"too_slow","message":"That took too long to arrive. Try again."}} 408 2)

    refute log =~ "[error]"
  end

  test "the same drip over HTTP/2, where each frame comes back to the clock: the 408", ctx do
    whole_clock(2_000)

    # curl, sending a byte every half second for 8 s with no length.
    drip = "(printf '{'; for i in 1 2 3 4 5 6 7 8 9 10 11 12 13 14 15 16; do sleep 0.5; printf ' '; done)"

    curl =
      drip <>
        " | curl -s -m 12 --http2-prior-knowledge -X POST -H 'content-type: application/json' -T - " <>
        "-w ' %{http_code} %{http_version} %{time_starttransfer}' http://localhost:#{ctx.port}/papi/auth/start"

    {{out, _}, log} = with_log(fn -> System.cmd("sh", ["-c", curl], stderr_to_stdout: true) end)

    told = ~s({"ok":false,"error":{"code":"too_slow","message":"That took too long to arrive. Try again."}} 408 2 )
    assert String.starts_with?(out, told), out
    # When the answer began to come (curl goes on sending what it has).
    {seconds, ""} = out |> String.replace_prefix(told, "") |> Float.parse()
    assert seconds >= 2.0 and seconds < 4.0, out
    refute log =~ "[error]"
  end

  test "a body that says it is longer than its door reads is told at once, unread", ctx do
    agent = bearer(ctx.key)

    # Only the head is sent: what it says is enough.
    told = fn path, headers, length ->
      socket = open(ctx.port)
      began = System.monotonic_time(:millisecond)
      write(socket, "POST", path, [{"content-length", length} | headers], "")
      {status, answer_headers, body} = answer(socket)

      {status, answer_headers["connection"], Jason.decode!(body)["error"]["message"],
       System.monotonic_time(:millisecond) - began}
    end

    for {door, path, headers, length, sentence} <- [
          {"outside a workspace", "/papi/auth/start", @json, 64_001,
           "That is too much to send at once: 64 KB at most."},
          {"a doc", api(ctx.ws) <> "/docs", @json ++ agent, 1_500_001, AvelineWeb.BodyLimits.sentence(:json)},
          {"a message's images", api(ctx.ws) <> "/messages", @form ++ agent, 26_064_001,
           AvelineWeb.BodyLimits.sentence(:message)},
          {"a sync", api(ctx.ws) <> "/skills/sync", @json ++ agent, 8_000_001,
           "A sync is 8 MB at most: send fewer changed skills at once."}
        ] do
      assert {status, "close", ^sentence, took} = told.(path, headers, length), door
      assert status in [413, 422], door
      assert took < 1_000, "#{door}: #{took} ms"
    end

    assert Aveline.Chat.UploadSlots.held() == {0, %{}}
  end

  test "one account, with the keys it minted, holds half the node's upload slots and no more", ctx do
    port = ctx.port
    session = session(ctx.owner)
    logo = papi(ctx.ws) <> "/logo"
    messages = api(ctx.ws) <> "/messages"
    upload = picture(100_000)

    # Two uploads of the owner's in flight (sent half way, and held there).
    held =
      for _ <- 1..2 do
        socket = open(port)
        half = binary_part(upload, 0, 50_000)
        write(socket, "POST", logo, [{"content-length", byte_size(upload)} | @form ++ session], half)
        socket
      end

    wait_until(fn -> elem(Aveline.Chat.UploadSlots.held(), 0) == 2 end)

    # The deployer key the owner minted is the owner's account: it gets no third.
    {:ok, %{key: minted}} = Aveline.Agents.mint_deployer(ctx.ws.scope, ctx.owner.id, DateTime.utc_now())
    socket = open(port)
    send_post(socket, messages, "multipart/form-data; boundary=b", upload, bearer(minted))
    assert {429, _, body} = answer(socket)
    assert Jason.decode!(body)["error"]["code"] == "upload_busy"
    assert elem(Aveline.Chat.UploadSlots.held(), 0) == 2

    # Another account's workspace is not held up: its upload is read and answered.
    other_key = deployer(ctx.other_ws)
    socket = open(port)
    text = "--b\r\ncontent-disposition: form-data; name=\"text\"\r\n\r\nNot held up\r\n--b--\r\n"
    send_post(socket, api(ctx.other_ws) <> "/messages", "multipart/form-data; boundary=b", text, bearer(other_key))
    assert {200, _, body} = answer(socket)
    assert %{"ok" => true} = Jason.decode!(body)

    Enum.each(held, &:gen_tcp.close/1)
    wait_until(fn -> Aveline.Chat.UploadSlots.held() == {0, %{}} end)
  end

  defp wait_until(check, tries \\ 100) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it did not come to pass")
      true -> Process.sleep(20) && wait_until(check, tries - 1)
    end
  end
end
