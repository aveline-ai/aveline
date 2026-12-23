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
    %{owner: owner, ws: ws, key: deployer(ws), port: listen()}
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
    port = ctx.port
    ws = ctx.ws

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
      :stalled_logo => fn -> stalled(port, papi(ws) <> "/logo", @form ++ session, picture(300_000)) end,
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
end
