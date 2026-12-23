defmodule AvelineWeb.BodyLimitsTest do
  @moduledoc """
  How long a body each kind of door reads, at its edges, through the real
  parsers (a raw body, never a params map), and what a longer one is told:
  the API's own 413 with the most it reads, the same bytes at every door,
  with the upload's slot given back and its files gone, and `connection:
  close` (the rest of the body is still coming). JSON within the length
  that is too dense to decode is another thing: read whole, a 400, and
  closed as well (test/aveline_web/body_end_test.exs has why, and what a
  real connection does after each).
  """
  use AvelineWeb.ChatCase, async: false

  alias AvelineWeb.BodyLimits

  @json BodyLimits.json_bytes()
  @json_refusal {413,
                 ~s({"ok":false,"error":{"code":"too_large","message":"That is too much to send at once: 1.5 MB at most."}})}
  @message_refusal {413,
                    ~s({"ok":false,"error":{"code":"too_large","message":"That is too much to send at once: ) <>
                      ~s(the images on one message are 24 MB at most, and the rest of it 1 MB."}})}

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    ws = workspace(owner, "body")
    %{owner: owner, ws: ws, key: deployer(ws)}
  end

  defp raw(conn, path, body, type \\ "application/json"),
    do:
      conn
      |> put_req_header("content-type", type)
      |> put_req_header("content-length", Integer.to_string(byte_size(body)))
      |> Phoenix.ConnTest.dispatch(@endpoint, :post, path, body)

  defp bytes(conn), do: {conn.status, conn.resp_body}

  # The answer, once it is seen to close the connection.
  defp closing(conn) do
    assert Plug.Conn.get_resp_header(conn, "connection") == ["close"]
    bytes(conn)
  end

  @not_a_request {400, ~s({"ok":false,"error":{"code":"bad_request","message":"That is not a request."}})}

  # JSON well within the length that takes more memory to decode than a
  # request may: 150,000 small objects.
  defp dense do
    body = ~s({"title":"Dense","why":"w","body":"b","x":[) <> String.duplicate(~s({"a":1},), 150_000) <> ~s({"a":1}]})
    true = byte_size(body) < 1_300_000
    body
  end

  # JSON of exactly `size` bytes: spaces after it are JSON too.
  defp padded(json, size) when byte_size(json) <= size, do: json <> String.duplicate(" ", size - byte_size(json))

  defp doc(title, body \\ "b"), do: Jason.encode!(%{title: title, body: body, why: "w"})

  defp part(name, value), do: "--b\r\ncontent-disposition: form-data; name=\"#{name}\"\r\n\r\n" <> value <> "\r\n"

  defp file(name, value),
    do:
      "--b\r\ncontent-disposition: form-data; name=\"#{name}\"; filename=\"a.png\"\r\n" <>
        "content-type: image/png\r\n\r\n" <> value <> "\r\n"

  defp form(conn, path, parts),
    do: raw(conn, path, Enum.join(parts) <> "--b--\r\n", "multipart/form-data; boundary=b")

  defp temp_files do
    :ets.lookup(Plug.Upload.Path, self()) |> Enum.map(fn {_, path} -> path end) |> Enum.filter(&File.exists?/1)
  end

  defp none_held, do: Aveline.Chat.UploadSlots.held() == {0, %{}}

  test "the JSON length holds the longest doc there can be, every character escaped, with room" do
    assert BodyLimits.longest_doc_bytes() == 12 * (100_000 + 200 + 255 + 500 + 20 * 140)
    assert BodyLimits.json_bytes() - BodyLimits.longest_doc_bytes() > 200_000
    assert BodyLimits.field_bytes() == 1_000_000
    assert BodyLimits.message_file_bytes() == 25_000_000
    assert BodyLimits.message_file_bytes() > Aveline.Chat.Rules.max_message_image_bytes()
  end

  describe "a door that reads JSON alone" do
    test "reads a body of exactly the length, and refuses one byte more", ctx do
      path = papi(ctx.ws) <> "/docs"

      assert %{"doc" => %{"title" => "At the edge"}} =
               signed_in(ctx.owner) |> raw(path, padded(doc("At the edge"), @json)) |> ok!()

      assert signed_in(ctx.owner) |> raw(path, padded(doc("Past it"), @json + 1)) |> closing() == @json_refusal
      assert %{"docs" => docs} = person_get(ctx.ws, ctx.owner, "/docs") |> ok!()
      refute Enum.any?(docs, &(&1["title"] == "Past it"))
    end

    test "a doc of the most characters, each escaped as a pair, is saved", ctx do
      # What a client that escapes all but ASCII sends: twelve bytes a character.
      escaped = String.duplicate("\\ud83d\\ude00", 100_000)
      body = ~s({"title":"Faces","why":"w","body":") <> escaped <> ~s("})
      assert byte_size(body) > 1_200_000
      assert %{"doc" => %{"slug" => slug}} = signed_in(ctx.owner) |> raw(papi(ctx.ws) <> "/docs", body) |> ok!()
      assert %{"doc" => %{"body" => saved}} = person_get(ctx.ws, ctx.owner, "/docs/#{slug}") |> ok!()
      assert String.length(saved) == 100_000
    end

    test "the agent's doors are the same", ctx do
      path = api(ctx.ws) <> "/docs"
      assert %{"doc" => _} = as_agent(ctx.key) |> raw(path, padded(doc("An agent's"), @json)) |> ok!()
      assert as_agent(ctx.key) |> raw(path, padded(doc("Past it"), @json + 1)) |> closing() == @json_refusal
    end
  end

  describe "a door that takes images" do
    test "JSON and a form's fields: the same length, the same sentence", ctx do
      path = papi(ctx.ws) <> "/threads"
      json = Jason.encode!(%{text: "Said in JSON"})
      assert %{"thread" => _} = signed_in(ctx.owner) |> raw(path, padded(json, @json)) |> ok!()
      assert signed_in(ctx.owner) |> raw(path, padded(json, @json + 1)) |> closing() == @json_refusal

      urlencoded = "application/x-www-form-urlencoded"
      over = "text=" <> String.duplicate("a", @json)
      assert signed_in(ctx.owner) |> raw(path, over, urlencoded) |> closing() == @json_refusal
      # Read whole, and then told by the words' own rule.
      under = "text=" <> String.duplicate("a", @json - 5)
      assert {422, "validation_failed"} = signed_in(ctx.owner) |> raw(path, under, urlencoded) |> refused()
    end

    test "multipart: 1 MB of fields at most, whatever the files", ctx do
      path = papi(ctx.ws) <> "/threads"

      # Under it the field is read, and its own rule answers.
      read = signed_in(ctx.owner) |> form(path, [part("text", String.duplicate("a", 990_000))])
      assert {422, "validation_failed"} = refused(read)
      assert Jason.decode!(read.resp_body)["error"]["message"] == "Keep it under 8,000 characters."

      assert signed_in(ctx.owner) |> form(path, [part("text", String.duplicate("a", 1_000_001))]) |> closing() ==
               @message_refusal

      # Two fields that are too much only together.
      halves = [part("text", String.duplicate("a", 600_000)), part("title", String.duplicate("b", 600_000))]
      assert signed_in(ctx.owner) |> form(path, halves) |> closing() == @message_refusal

      # A file's bytes are not a field's: a small field beside 2 MB of file is read.
      beside = [part("text", "With a picture"), file("images[]", String.duplicate("x", 2_000_000))]
      assert {422, "validation_failed"} = signed_in(ctx.owner) |> form(path, beside) |> refused()

      assert temp_files() == []
      assert none_held()
    end

    test "multipart: 25 MB of files at most, read to there and no further", ctx do
      path = papi(ctx.ws) <> "/threads"

      # Within it the files are read, and the images' own rule answers.
      read = signed_in(ctx.owner) |> form(path, [part("text", "Big"), file("images[]", :binary.copy("x", 24_999_000))])
      assert {422, "validation_failed"} = refused(read)
      assert Jason.decode!(read.resp_body)["error"]["message"] =~ "6 MB"

      over = [part("text", "Bigger"), file("images[]", :binary.copy("x", 25_000_001))]
      assert signed_in(ctx.owner) |> form(path, over) |> closing() == @message_refusal

      # Files that are too much only together.
      five = for _ <- 1..5, do: file("images[]", :binary.copy("x", 5_100_000))
      assert signed_in(ctx.owner) |> form(path, five) |> closing() == @message_refusal

      assert as_agent(ctx.key)
             |> form(api(ctx.ws) <> "/messages", [part("title", "T"), part("text", "x") | five])
             |> closing() == @message_refusal

      assert temp_files() == []
      assert none_held()
    end
  end

  describe "a workspace's logo" do
    test "a file past a logo's length is the logo's own refusal; fields past 1 MB beside it are told apart", ctx do
      path = papi(ctx.ws) <> "/logo"
      logo = {422, ~s({"ok":false,"error":{"code":"validation_failed","message":"A logo is 6 MB at most."}})}

      beside =
        {413,
         ~s({"ok":false,"error":{"code":"too_large","message":"That is too much to send with a logo: send the image alone."}})}

      # What is sent beside the file has its own sentence, with or without a file.
      assert signed_in(ctx.owner) |> form(path, [part("note", String.duplicate("a", 1_000_001))]) |> closing() == beside

      with_file = [file("logo", :binary.copy("x", 100_000)), part("note", String.duplicate("a", 1_000_001))]
      assert signed_in(ctx.owner) |> form(path, with_file) |> closing() == beside

      too_long = Aveline.Workspaces.LogoRules.max_body_bytes() + 1
      assert signed_in(ctx.owner) |> form(path, [file("logo", :binary.copy("x", too_long))]) |> closing() == logo

      # A body that does not say how long it is (sent in chunks) is taken for a long one.
      unsaid =
        signed_in(ctx.owner)
        |> put_req_header("content-type", "multipart/form-data; boundary=b")
        |> put_req_header("transfer-encoding", "chunked")
        |> Phoenix.ConnTest.dispatch(
          @endpoint,
          :post,
          path,
          part("note", String.duplicate("a", 1_000_001)) <> "--b--\r\n"
        )

      assert closing(unsaid) == logo

      # JSON sent to it: JSON's own length.
      assert signed_in(ctx.owner) |> raw(path, padded(~s({"logo":"x"}), @json + 1)) |> closing() == @json_refusal

      # Within both it is read: not a picture, said so (a small field beside it is no matter).
      read = signed_in(ctx.owner) |> form(path, [part("note", "n"), file("logo", :binary.copy("x", 100_000))])

      assert bytes(read) ==
               {422,
                ~s({"ok":false,"error":{"code":"validation_failed","message":"A logo is a PNG, JPEG or WebP image."}})}

      assert temp_files() == []
      assert none_held()
    end
  end

  describe "JSON within the length, too dense to decode in the memory a request may take" do
    test "is read whole and is not a request, at every kind of door", ctx do
      for {door, conn, path} <- [
            {"a JSON door", signed_in(ctx.owner), papi(ctx.ws) <> "/docs"},
            {"the agent's", as_agent(ctx.key), api(ctx.ws) <> "/docs"},
            {"a door that takes images", signed_in(ctx.owner), papi(ctx.ws) <> "/threads"},
            {"the logo's", signed_in(ctx.owner), papi(ctx.ws) <> "/logo"}
          ] do
        assert raw(conn, path, dense()) |> closing() == @not_a_request, door
      end

      assert %{"docs" => docs} = person_get(ctx.ws, ctx.owner, "/docs") |> ok!()
      refute Enum.any?(docs, &(&1["title"] == "Dense"))
      assert none_held()
    end

    test "plug says which of the two it was in its message", _ctx do
      opts = Plug.Parsers.init(parsers: [{:json, length: 100}], json_decoder: Jason)

      long =
        Plug.Test.conn(:post, "/", String.duplicate(" ", 101)) |> put_req_header("content-type", "application/json")

      e = assert_raise Plug.Parsers.RequestTooLargeError, fn -> Plug.Parsers.call(long, opts) end
      refute Exception.message(e) =~ "max_parse_heap_size"

      opts = Plug.Parsers.init(parsers: [{:json, length: 2_000_000}], json_decoder: Jason)
      heavy = Plug.Test.conn(:post, "/", dense()) |> put_req_header("content-type", "application/json")
      e = assert_raise Plug.Parsers.RequestTooLargeError, fn -> Plug.Parsers.call(heavy, opts) end
      assert Exception.message(e) =~ "max_parse_heap_size"
    end
  end

  describe "the skills' sync" do
    test "a body past its own length closes the connection too", ctx do
      answer = as_agent(ctx.key) |> raw(api(ctx.ws) <> "/skills/sync", :binary.copy(" ", 8_000_001))
      assert {422, "sync_too_big"} = refused(answer)
      assert Plug.Conn.get_resp_header(answer, "connection") == ["close"]
    end
  end

  describe "outside a workspace (the endpoint's own parser, before anyone is known)" do
    @outside AvelineWeb.BodyLimits.outside_bytes()
    @outside_refusal {413,
                      ~s({"ok":false,"error":{"code":"too_large","message":"That is too much to send at once: 64 KB at most."}})}

    test "64 KB, which is many times the longest thing sent there" do
      assert @outside == 64_000
    end

    test "a body past the length is its own 413, never the error page's", ctx do
      over = padded(~s({"name":"Too long a body"}), @outside + 1)
      answer = signed_in(ctx.owner) |> raw("/papi/workspaces", over)
      assert closing(answer) == @outside_refusal
      assert Plug.Conn.get_resp_header(answer, "content-type") == ["application/json; charset=utf-8"]

      form = "name=" <> String.duplicate("a", @outside)

      assert signed_in(ctx.owner) |> raw("/papi/workspaces", form, "application/x-www-form-urlencoded") |> closing() ==
               @outside_refusal

      # Signed out it is no different: nothing is read past the length.
      for path <- ["/papi/auth/start", "/papi/auth/code", "/papi/auth/link", "/papi/me/username", "/papi/me/zone"] do
        assert Phoenix.ConnTest.build_conn() |> raw(path, over) |> closing() == @outside_refusal, path
      end

      at = signed_in(ctx.owner) |> raw("/papi/workspaces", padded(~s({"name":"Just fits"}), @outside))
      refute at.status == 413
    end

    test "a length said on a request that carries no body refuses nothing", ctx do
      for path <- ["/papi/me", papi(ctx.ws) <> "/docs"] do
        asked =
          signed_in(ctx.owner)
          |> put_req_header("content-length", "99999999")
          |> Phoenix.ConnTest.dispatch(@endpoint, :get, path, nil)

        assert asked.status == 200, path
      end
    end

    test "a workspace's doors still read 1.5 MB: the short length is the endpoint's alone", ctx do
      path = papi(ctx.ws) <> "/docs"
      assert signed_in(ctx.owner) |> raw(path, padded(doc("Long, inside"), @outside + 1)) |> Map.fetch!(:status) != 413
    end
  end

  describe "an upload refused because the slots were taken" do
    test "spends none of the member's uploads for the minute", ctx do
      # Both of the owner's slots held: every upload is told to wait, more of them than a minute allows.
      {:ok, one} = Aveline.Chat.UploadSlots.acquire(ctx.owner.id)
      {:ok, two} = Aveline.Chat.UploadSlots.acquire(ctx.owner.id)
      upload = "--b\r\ncontent-disposition: form-data; name=\"note\"\r\n\r\nx\r\n--b--\r\n"
      send = fn -> signed_in(ctx.owner) |> raw(papi(ctx.ws) <> "/logo", upload, "multipart/form-data; boundary=b") end

      for _ <- 1..(Aveline.Chat.People.uploads_per_minute() + 5) do
        assert %{"error" => %{"code" => "upload_busy"}} = Jason.decode!(send.().resp_body)
      end

      Aveline.Chat.UploadSlots.release(one)
      Aveline.Chat.UploadSlots.release(two)
      wait_for(fn -> Aveline.Chat.UploadSlots.held() == {0, %{}} end)

      # The minute is untouched: the next is read, and refused for what it is.
      refute Jason.decode!(send.().resp_body)["error"]["code"] in ["upload_busy", "rate_limited"]
      assert none_held()
    end
  end

  defp wait_for(check, tries \\ 100) do
    cond do
      check.() -> :ok
      tries == 0 -> flunk("it did not come to pass")
      true -> Process.sleep(10) && wait_for(check, tries - 1)
    end
  end
end
