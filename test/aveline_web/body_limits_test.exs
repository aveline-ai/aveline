defmodule AvelineWeb.BodyLimitsTest do
  @moduledoc """
  How long a body each kind of door reads, at its edges, through the real
  parsers (a raw body, never a params map), and what a longer one is told:
  the API's own 413 with the most it reads, the same bytes at every door,
  with the upload's slot given back and its files gone.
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
    do: conn |> put_req_header("content-type", type) |> Phoenix.ConnTest.dispatch(@endpoint, :post, path, body)

  defp bytes(conn), do: {conn.status, conn.resp_body}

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

      assert signed_in(ctx.owner) |> raw(path, padded(doc("Past it"), @json + 1)) |> bytes() == @json_refusal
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
      assert as_agent(ctx.key) |> raw(path, padded(doc("Past it"), @json + 1)) |> bytes() == @json_refusal
    end
  end

  describe "a door that takes images" do
    test "JSON and a form's fields: the same length, the same sentence", ctx do
      path = papi(ctx.ws) <> "/threads"
      json = Jason.encode!(%{text: "Said in JSON"})
      assert %{"thread" => _} = signed_in(ctx.owner) |> raw(path, padded(json, @json)) |> ok!()
      assert signed_in(ctx.owner) |> raw(path, padded(json, @json + 1)) |> bytes() == @json_refusal

      urlencoded = "application/x-www-form-urlencoded"
      over = "text=" <> String.duplicate("a", @json)
      assert signed_in(ctx.owner) |> raw(path, over, urlencoded) |> bytes() == @json_refusal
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

      assert signed_in(ctx.owner) |> form(path, [part("text", String.duplicate("a", 1_000_001))]) |> bytes() ==
               @message_refusal

      # Two fields that are too much only together.
      halves = [part("text", String.duplicate("a", 600_000)), part("title", String.duplicate("b", 600_000))]
      assert signed_in(ctx.owner) |> form(path, halves) |> bytes() == @message_refusal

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
      assert signed_in(ctx.owner) |> form(path, over) |> bytes() == @message_refusal

      # Files that are too much only together.
      five = for _ <- 1..5, do: file("images[]", :binary.copy("x", 5_100_000))
      assert signed_in(ctx.owner) |> form(path, five) |> bytes() == @message_refusal

      assert as_agent(ctx.key)
             |> form(api(ctx.ws) <> "/messages", [part("title", "T"), part("text", "x") | five])
             |> bytes() ==
               @message_refusal

      assert temp_files() == []
      assert none_held()
    end
  end

  describe "a workspace's logo" do
    test "a field past 1 MB, like a file past a logo's length, is the logo's own refusal", ctx do
      path = papi(ctx.ws) <> "/logo"
      logo = {422, ~s({"ok":false,"error":{"code":"validation_failed","message":"A logo is 6 MB at most."}})}

      assert signed_in(ctx.owner) |> form(path, [part("note", String.duplicate("a", 1_000_001))]) |> bytes() == logo

      too_long = Aveline.Workspaces.LogoRules.max_body_bytes() + 1
      assert signed_in(ctx.owner) |> form(path, [file("logo", :binary.copy("x", too_long))]) |> bytes() == logo

      # Within both it is read: not a picture, said so (a small field beside it is no matter).
      read = signed_in(ctx.owner) |> form(path, [part("note", "n"), file("logo", :binary.copy("x", 100_000))])

      assert bytes(read) ==
               {422,
                ~s({"ok":false,"error":{"code":"validation_failed","message":"A logo is a PNG, JPEG or WebP image."}})}

      assert temp_files() == []
      assert none_held()
    end
  end

  describe "outside a workspace (the endpoint's own parser)" do
    test "a body past the length is the same 413, never the error page's", ctx do
      over = padded(~s({"name":"Too long a body"}), @json + 1)
      answer = signed_in(ctx.owner) |> raw("/papi/workspaces", over)
      assert bytes(answer) == @json_refusal
      assert Plug.Conn.get_resp_header(answer, "content-type") == ["application/json; charset=utf-8"]

      form = "name=" <> String.duplicate("a", @json)

      assert signed_in(ctx.owner) |> raw("/papi/workspaces", form, "application/x-www-form-urlencoded") |> bytes() ==
               @json_refusal

      # Signed out it is no different: nothing is read past the length.
      assert Phoenix.ConnTest.build_conn() |> raw("/papi/sign-in/start", over) |> bytes() == @json_refusal

      at = signed_in(ctx.owner) |> raw("/papi/workspaces", padded(~s({"name":"Just fits"}), @json))
      refute at.status == 413
    end
  end
end
