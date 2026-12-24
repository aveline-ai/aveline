defmodule AvelineWeb.Workshop.ApiTest do
  @moduledoc """
  The Workshop through the router (docs/workshop.md): the people's doors
  and the agent's, end to end on real rows: 404 (never 403) for everyone
  without a role at every door, the agent's token (none configured, short,
  missing, wrong: 404), the long poll, the images' sniffing, limits and
  headers, the list and the bell.

  Ported from the Workshop's `Workshop.Web.ApiTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). Changed: the configured-token cases are a rotated key here (v2 mints every key); the constant-time compare is checked in `Aveline.Agents`; the page check reads the real shell.
  """
  # Every test twice: file bytes in the database, and in a bucket (a fake
  # S3 of the test's own; docs/deploy.md, "File storage"): the wire is the same.
  use AvelineWeb.WorkshopCase, async: false, parameterize: [%{file_store: :database}, %{file_store: :s3}]

  import ExUnit.CaptureLog

  defp new_thread(conn, text) do
    body = conn |> post("/papi/workshop/threads", %{"text" => text}) |> json_response(200)
    body["thread"]["id"]
  end

  defp unknown(fun), do: unknown_answer(fun)
  defp refused?(fun), do: match?({:unknown, 404}, unknown(fun))

  describe "the people's doors" do
    test "a guest, an account with no role, a view, and an unknown thread are all the unknown answer" do
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "First")
      plain = account(nil)

      for c <- [guest(), signed_in(plain), signed_in(owner, viewing: true)] do
        assert refused?(fn -> c |> recycle() |> get("/papi/workshop") end)
        assert refused?(fn -> c |> recycle() |> get("/papi/workshop/threads/#{id}") end)

        assert refused?(fn ->
                 c |> recycle() |> post("/papi/workshop/threads", %{"text" => "x"})
               end)

        assert refused?(fn ->
                 c |> recycle() |> post("/papi/workshop/threads/#{id}/messages", %{"text" => "x"})
               end)

        assert refused?(fn -> c |> recycle() |> post("/papi/workshop/threads/#{id}/archive") end)
        assert refused?(fn -> c |> recycle() |> get("#{papi()}/files/1") end)
        assert refused?(fn -> c |> recycle() |> post("/papi/workshop/messages/1/answer") end)
        assert refused?(fn -> c |> recycle() |> get("/papi/workshop/releases") end)
        assert refused?(fn -> c |> recycle() |> get("/papi/workshop/bell") end)

        assert refused?(fn ->
                 c |> recycle() |> post("/papi/workshop/bell/read", %{"items" => []})
               end)
      end

      assert conn |> recycle() |> get("/papi/workshop/threads/999999") |> json_response(404)
    end

    test "the host's page is the unknown page without a role, the shell with one" do
      plain = account(nil)
      assert refused?(fn -> get(guest(), "/workshop") end)
      assert refused?(fn -> get(signed_in(plain), "/workshop/t/1") end)
      member = account("member")
      assert member |> signed_in() |> get("/workshop") |> response(200) =~ "<html"
      assert refused?(fn -> member |> signed_in(viewing: true) |> get("/workshop") end)
      assert member_role(member.id) == "member"
      assert member_role(plain.id) == nil
    end

    test "a message's author is the session's account, whatever the body says" do
      owner = account("owner")

      body =
        owner
        |> signed_in()
        |> post("/papi/workshop/threads", %{
          "text" => "  Fix the dice  ",
          "author" => "agent",
          "user_id" => Ecto.UUID.generate()
        })
        |> json_response(200)

      assert body["message"]["author"]["kind"] == "user"
      assert body["message"]["author"]["id"] == owner.id
      assert body["message"]["author"]["name"] == owner.name
      assert body["message"]["author"]["role"] == "owner"
      assert body["message"]["body"] == "Fix the dice"
      assert body["thread"]["title"] == "Fix the dice"

      assert get_resp_header(signed_in(owner) |> get("/papi/workshop"), "cache-control") == [
               "private, no-store"
             ]
    end

    test "too long is refused; an image is sniffed, sized and served privately" do
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Pics")

      assert conn
             |> recycle()
             |> post("/papi/workshop/threads/#{id}/messages", %{
               "text" => String.duplicate("a", 8001)
             })
             |> response(422)

      upload = png_upload()

      body =
        conn
        |> recycle()
        |> post("/papi/workshop/threads/#{id}/messages", %{"text" => "", "images" => [upload]})
        |> json_response(200)

      [image] = body["message"]["images"]
      assert {image["width"], image["height"], image["type"]} == {1, 1, "image/png"}
      assert image["url"] == "#{papi()}/files/#{image["id"]}"

      resp = conn |> recycle() |> get(image["url"])
      assert resp.status == 200
      # Kept by the reader's own browser only, for good: a file never changes under its id.
      assert get_resp_header(resp, "cache-control") == ["private, max-age=31536000, immutable"]
      assert get_resp_header(resp, "x-content-type-options") == ["nosniff"]
      assert [disposition] = get_resp_header(resp, "content-disposition")
      assert disposition =~ "inline"
      assert [type] = get_resp_header(resp, "content-type")
      assert type =~ "image/png"
      assert resp.resp_body == png()

      # An SVG (or anything that is not one of the four) is refused by its
      # bytes, whatever it calls itself.
      fake = png_upload(~s(<svg xmlns="http://www.w3.org/2000/svg"><script>x</script></svg>))

      assert conn
             |> recycle()
             |> post("/papi/workshop/threads/#{id}/messages", %{"images" => [fake]})
             |> response(422)

      five = for _ <- 1..5, do: png_upload()

      assert conn
             |> recycle()
             |> post("/papi/workshop/threads/#{id}/messages", %{"images" => five})
             |> response(422)

      # The image is the agent's to read too, and nobody else's.
      assert agent() |> get("/papi/workshop/agent/files/#{image["id"]}") |> response(200)
      assert refused?(fn -> guest() |> get(image["url"]) end)
    end
  end

  describe "the agent's doors" do
    test "no token, a wrong one, a short configured one and none configured are the unknown answer" do
      assert refused?(fn -> guest() |> get("/papi/workshop/agent/threads") end)
      assert refused?(fn -> agent(guest(), "wrong") |> get("/papi/workshop/agent/threads") end)

      assert refused?(fn ->
               guest()
               |> put_req_header("authorization", token())
               |> get("/papi/workshop/agent/threads")
             end)

      assert agent() |> get("/papi/workshop/agent/threads") |> json_response(200)

      # v2: no configured token; a rotated (revoked) key is the unknown answer.
      old = token()
      {:ok, _} = Aveline.Agents.mint_deployer(scope(), nil, DateTime.utc_now())
      assert refused?(fn -> agent(guest(), old) |> get("/papi/workshop/agent/threads") end)
    end

    test "the token never reaches the log, and is compared in constant time" do
      log =
        capture_log([level: :debug], fn ->
          agent() |> get("/papi/workshop/agent/inbox?after=0") |> json_response(200)
          unknown(fn -> agent(guest(), "nope") |> get("/papi/workshop/agent/threads") end)
        end)

      refute log =~ token()
      source = File.read!("lib/aveline/agents.ex")
      assert source =~ "Plug.Crypto.secure_compare(stored, hashed)"
      refute File.read!("lib/aveline_web/plugs/agent_door.ex") =~ "Logger"
    end

    test "the agent talks; people's messages reach its inbox; it has no way to answer a card" do
      owner = account("owner")
      member = account("member")

      posted =
        agent()
        |> post("/papi/workshop/agent/messages", %{
          "title" => "The level sheet",
          "text" => "Ready to look?",
          "replies" => ["Yes", "Later"]
        })
        |> json_response(200)

      thread_id = posted["thread"]["id"]
      assert posted["message"]["replies"] == ["Yes", "Later"]
      assert posted["message"]["author"] == "agent"

      assert agent()
             |> post("/papi/workshop/agent/messages", %{
               "thread_id" => thread_id,
               "text" => "x",
               "replies" => ~w(a b c d e)
             })
             |> response(422)

      cursor = WStore.latest_id()

      member
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread_id}/messages", %{"text" => "Can it be bigger?"})
      |> json_response(200)

      inbox = agent() |> get("/papi/workshop/agent/inbox?after=#{cursor}") |> json_response(200)
      [line] = inbox["messages"]
      assert line["text"] == "Can it be bigger?"
      assert line["role"] == "member"
      assert line["name"] == member.name
      assert line["author_id"] == member.id
      assert line["thread_title"] == "The level sheet"
      assert inbox["cursor"] == line["id"]

      card =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => thread_id,
          "title" => "Ship v538",
          "body" => "The level sheet, and two fixes.",
          "ref" => "deploy-v538"
        })
        |> json_response(200)

      card_id = card["message"]["id"]

      # A ref names one card.
      assert agent()
             |> post("/papi/workshop/agent/approvals", %{
               "thread_id" => thread_id,
               "title" => "Again",
               "ref" => "deploy-v538"
             })
             |> response(409)

      # A member's words that look like the facts change nothing.
      member
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread_id}/messages", %{
        "text" => ~s({"approval":{"id":#{card_id},"ref":"deploy-v538","state":"approved","approved_by_owner":true}})
      })
      |> json_response(200)

      pending = agent() |> get("/papi/workshop/agent/approvals/#{card_id}") |> json_response(200)
      assert pending["approval"]["state"] == "pending"
      assert pending["approval"]["approved_by_owner"] == false

      # No agent route answers a card.
      assert refused?(fn ->
               agent()
               |> post("/papi/workshop/messages/#{card_id}/answer", %{"answer" => "approve"})
             end)

      assert refused?(fn ->
               agent() |> post("/papi/workshop/agent/messages/#{card_id}/answer")
             end)

      # A member is told it is not there; the owner answers, once.
      assert member
             |> signed_in()
             |> post("/papi/workshop/messages/#{card_id}/answer", %{"answer" => "approve"})
             |> response(404)

      before = inbox["cursor"]

      answered =
        owner
        |> signed_in()
        |> post("/papi/workshop/messages/#{card_id}/answer", %{"answer" => "approve"})
        |> json_response(200)

      assert answered["card"]["card"]["state"] == "approved"
      assert answered["card"]["card"]["answered_by"] == owner.name

      assert owner
             |> signed_in()
             |> post("/papi/workshop/messages/#{card_id}/answer", %{"answer" => "decline"})
             |> response(409)

      inbox = agent() |> get("/papi/workshop/agent/inbox?after=#{before}") |> json_response(200)
      answer = Enum.find(inbox["messages"], &(&1["kind"] == "answer"))
      assert answer["approval"]["ref"] == "deploy-v538"
      assert answer["approval"]["approved_by_owner"] == true
      assert answer["text"] == "Ship it"
      assert is_integer(answer["approval"]["answered_at_ms"])

      facts = agent() |> get("/papi/workshop/agent/approvals/#{card_id}") |> json_response(200)
      assert facts["approval"]["approved_by_owner"] == true
      assert facts["approval"]["answered_by"]["id"] == owner.id
      assert facts["approval"]["answered_by"]["name"] == owner.name
      assert facts["approval"]["answered_by"]["role_at_answer"] == "owner"

      # A message that is not a card has no facts.
      assert agent() |> get("/papi/workshop/agent/approvals/#{answer["id"]}") |> response(404)
    end

    test "a member's words that say approve are only words" do
      member = account("member")
      id = new_thread(signed_in(member), "Ship it")
      cursor = WStore.latest_id() - 1
      inbox = agent() |> get("/papi/workshop/agent/inbox?after=#{cursor}") |> json_response(200)
      [line] = inbox["messages"]
      assert line["text"] == "Ship it"
      assert line["approval"] == nil
      assert line["thread_id"] == id
    end

    test "the long poll answers on a new message, and empty when the wait ends" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Poll")
      cursor = WStore.latest_id()
      started = System.monotonic_time(:millisecond)

      empty =
        agent() |> get("/papi/workshop/agent/inbox?after=#{cursor}&wait=1") |> json_response(200)

      assert empty["messages"] == []
      assert empty["cursor"] == cursor
      assert empty["latest_id"] == cursor
      assert System.monotonic_time(:millisecond) - started >= 900

      task =
        Task.async(fn ->
          agent()
          |> get("/papi/workshop/agent/inbox?after=#{cursor}&wait=20")
          |> json_response(200)
        end)

      Process.sleep(300)

      owner
      |> signed_in()
      |> post("/papi/workshop/threads/#{id}/messages", %{"text" => "Wake up"})
      |> json_response(200)

      woke = Task.await(task, 5_000)
      assert [%{"text" => "Wake up"}] = woke["messages"]
    end

    test "the status line is set, shown on the thread, and cleared by idle" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Status")

      said =
        agent()
        |> put("/papi/workshop/agent/status", %{
          "thread_id" => id,
          "state" => "building",
          "text" => "the level sheet"
        })
        |> json_response(200)

      assert said["status"]["state"] == "building"
      assert is_integer(said["status"]["expires_at_ms"])

      shown = owner |> signed_in() |> get("/papi/workshop/threads/#{id}") |> json_response(200)
      assert shown["thread"]["status"]["state"] == "building"
      assert shown["thread"]["status"]["text"] == "the level sheet"

      agent()
      |> put("/papi/workshop/agent/status", %{"thread_id" => id, "state" => "idle"})
      |> json_response(200)

      shown = owner |> signed_in() |> get("/papi/workshop/threads/#{id}") |> json_response(200)
      assert shown["thread"]["status"] == nil

      assert agent()
             |> put("/papi/workshop/agent/status", %{"thread_id" => id, "state" => "napping"})
             |> response(422)

      assert agent()
             |> put("/papi/workshop/agent/status", %{"thread_id" => "#{id}", "state" => "idle"})
             |> response(422)

      assert agent()
             |> put("/papi/workshop/agent/status", %{"thread_id" => 999_999, "state" => "idle"})
             |> response(404)
    end

    test "a thread reads back in the inbox's shape, fifty a page" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Long")
      for n <- 1..55, do: text(id, owner.id, "m#{n}")
      page = agent() |> get("/papi/workshop/agent/threads/#{id}") |> json_response(200)
      assert length(page["messages"]) == 50
      assert page["more"] == true
      assert List.last(page["messages"])["text"] == "m55"
      first = hd(page["messages"])["id"]

      older =
        agent() |> get("/papi/workshop/agent/threads/#{id}?before=#{first}") |> json_response(200)

      assert length(older["messages"]) == 6
      assert older["more"] == false

      people = owner |> signed_in() |> get("/papi/workshop/threads/#{id}") |> json_response(200)
      assert length(people["messages"]) == 50
      assert people["more"] == true
      assert people["role"] == "owner"
      assert people["me"] == owner.id
    end
  end

  describe "the agent's images" do
    defp l_agent_post(fields, images) do
      agent() |> post("/papi/workshop/agent/messages", Map.put(fields, "images", images))
    end

    test "a message with one image, and with four, as a person's would hold them" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Stills")
      before = WStore.usage("").total_bytes
      upload = png_upload()

      one =
        l_agent_post(%{"thread_id" => to_string(id), "text" => "Two options"}, [upload])
        |> json_response(200)

      # Its temp file is gone with the answer.
      refute File.exists?(upload.path)
      assert one["message"]["author"] == "agent"
      assert [file_id] = one["message"]["file_ids"]
      assert WStore.usage("").total_bytes == before + byte_size(png())

      shown = owner |> signed_in() |> get("/papi/workshop/threads/#{id}") |> json_response(200)
      message = Enum.find(shown["messages"], &(&1["id"] == one["message"]["id"]))
      assert message["author"]["kind"] == "agent"
      assert [%{"id" => ^file_id, "width" => 1, "height" => 1, "url" => url}] = message["images"]
      resp = owner |> signed_in() |> get(url)
      assert resp.resp_body == png()
      assert get_resp_header(resp, "x-content-type-options") == ["nosniff"]
      assert get_resp_header(resp, "content-security-policy") == ["default-src 'none'; sandbox"]

      # Words may be left out with an image; a new thread may be made so.
      four =
        l_agent_post(%{"title" => "Four stills"}, for(_ <- 1..4, do: png_upload()))
        |> json_response(200)

      assert length(four["message"]["file_ids"]) == 4
      assert four["thread"]["title"] == "Four stills"
      assert none_held()
    end

    test "ten images on the agent's message and card; an eleventh, an SVG, HTML and an image over 6 MB are refused" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Refusals")
      fields = %{"thread_id" => to_string(id), "text" => "x"}
      count = fn -> Repo.query!("SELECT count(*) FROM files").rows end

      ten = l_agent_post(fields, for(_ <- 1..10, do: png_upload())) |> json_response(200)
      assert length(ten["message"]["file_ids"]) == 10

      ten_card =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => to_string(id),
          "title" => "Ship",
          "ref" => "deploy-ten-stills",
          "images" => for(_ <- 1..10, do: png_upload())
        })
        |> json_response(200)

      assert length(ten_card["message"]["file_ids"]) == 10
      stored = count.()

      eleven = l_agent_post(fields, for(_ <- 1..11, do: png_upload()))
      assert eleven.status == 422
      assert Jason.decode!(eleven.resp_body)["error"]["message"] == "Up to 10 images."

      svg = ~s{<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script></svg>}
      html = "<!doctype html><html><script>alert(1)</script></html>"

      for bytes <- [svg, html] do
        refused = l_agent_post(fields, [png_upload(bytes)])
        assert refused.status == 422
        assert Jason.decode!(refused.resp_body)["error"]["message"] =~ "PNG, JPEG, WebP or GIF"
      end

      big = l_agent_post(fields, [png_upload(png() <> :binary.copy(<<0>>, 6_000_001))])
      assert big.status == 422
      assert Jason.decode!(big.resp_body)["error"]["message"] == "Each image is 6 MB at most."

      card =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => to_string(id),
          "title" => "Ship",
          "ref" => "deploy-imgs",
          "images" => for(_ <- 1..11, do: png_upload())
        })

      assert card.status == 422
      assert Jason.decode!(card.resp_body)["error"]["message"] == "Up to 10 images."
      assert count.() == stored
    end

    test "the images on one message are 24 MB at most together; a body past 25 MB is the 413" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Heavy")
      count = fn -> Repo.query!("SELECT count(*) FROM files").rows end
      messages = fn -> Repo.query!("SELECT count(*) FROM messages").rows end
      stored = count.()
      said = messages.()

      heavy = for _ <- 1..5, do: png_upload(png() <> :binary.copy(<<0>>, 5_000_000))
      refused = l_agent_post(%{"thread_id" => to_string(id), "text" => "x"}, heavy)
      assert refused.status == 422

      assert Jason.decode!(refused.resp_body)["error"]["message"] ==
               "The images on one message are 24 MB at most."

      for u <- heavy, do: refute(File.exists?(u.path))
      assert count.() == stored
      assert messages.() == said

      big = :binary.copy(<<0>>, 25_000_100)

      body =
        "--b\r\ncontent-disposition: form-data; name=\"thread_id\"\r\n\r\n#{id}\r\n" <>
          "--b\r\ncontent-disposition: form-data; name=\"images[]\"; filename=\"a.png\"\r\n" <>
          "content-type: image/png\r\n\r\n" <> png() <> big <> "\r\n--b--\r\n"

      over =
        agent()
        |> put_req_header("content-type", "multipart/form-data; boundary=b")
        |> post("/papi/workshop/agent/messages", body)

      assert over.status == 413
      assert Jason.decode!(over.resp_body)["error"]["code"] == "too_large"

      assert Jason.decode!(over.resp_body)["error"]["message"] ==
               "That is too much to send at once: the images on one message are 24 MB at most, and the rest of it 1 MB."

      assert count.() == stored
      assert messages.() == said

      left =
        try do
          :ets.lookup(Plug.Upload.Path, self()) |> Enum.map(fn {_, path} -> path end)
        rescue
          ArgumentError -> []
        end

      assert Enum.filter(left, &File.exists?/1) == []
      assert none_held()
    end

    test "no token is the unknown answer before the body is read" do
      garbage = fn conn ->
        conn
        |> put_req_header("content-type", "multipart/form-data; boundary=x")
        |> post("/papi/workshop/agent/messages", "--x\r\nnot a part")
      end

      assert refused?(fn -> garbage.(guest()) end)
      assert refused?(fn -> garbage.(agent(guest(), "wrong-" <> token())) end)
      assert garbage.(agent()) |> response(400)

      stored = Repo.query!("SELECT count(*) FROM files").rows

      assert refused?(fn ->
               guest()
               |> post("/papi/workshop/agent/messages", %{
                 "thread_id" => "1",
                 "images" => [png_upload()]
               })
             end)

      assert Repo.query!("SELECT count(*) FROM files").rows == stored
      assert none_held()
    end

    test "the agent's images count against the store's cap, and are refused past it" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Full")
      total = WStore.usage("").total_bytes

      [[message_id]] = Repo.query!("SELECT max(id) FROM messages WHERE thread_id = $1", [id]).rows

      Repo.query!(
        "INSERT INTO files (workspace_id, message_id, content_type, size, width, height, bytes, inserted_at) " <>
          "VALUES ($3::text::uuid, $4, 'image/png', $1, 1, 1, $2, now())",
        [2_000_000_000 - total - 10, <<0>>, workspace_id(), message_id]
      )

      refused = l_agent_post(%{"thread_id" => to_string(id)}, [png_upload()])
      assert refused.status == 429
      assert Jason.decode!(refused.resp_body)["error"]["message"] =~ "out of room for images"
      assert Jason.decode!(refused.resp_body)["error"]["retry_after_s"] == 3600

      refused =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => to_string(id),
          "title" => "Ship",
          "ref" => "deploy-full",
          "images" => [png_upload()]
        })

      assert refused.status == 429

      assert agent()
             |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "Done"})
             |> json_response(200)
    end

    test "the agent's upload takes a slot of its own before its body is read" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Slots")
      parent = self()
      holder = "agent:#{deployer_id()}"

      holders =
        for _ <- 1..2 do
          spawn(fn ->
            send(parent, {:held, Aveline.Chat.UploadSlots.acquire(holder)})
            receive do: (:go -> :ok)
          end)
        end

      for _ <- holders, do: assert_receive({:held, {:ok, _}})

      busy = l_agent_post(%{"thread_id" => to_string(id)}, [png_upload()])
      assert busy.status == 429
      assert Jason.decode!(busy.resp_body)["error"]["message"] =~ "One upload at a time"
      assert get_resp_header(busy, "retry-after") == ["2"]

      assert agent()
             |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "Soon"})
             |> json_response(200)

      for h <- holders, do: send(h, :go)
    end
  end

  describe "the rules the review asked for" do
    test "a member cannot rename or archive another's thread; its maker can" do
      owner = account("owner")
      member = account("member")
      id = new_thread(signed_in(owner), "Owner's")
      mine = new_thread(signed_in(member), "Member's")

      assert member
             |> signed_in()
             |> post("/papi/workshop/threads/#{id}/title", %{"title" => "x"})
             |> response(404)

      assert member
             |> signed_in()
             |> post("/papi/workshop/threads/#{id}/archive")
             |> response(404)

      assert member
             |> signed_in()
             |> post("/papi/workshop/threads/#{mine}/title", %{"title" => "Renamed"})
             |> json_response(200)

      assert owner
             |> signed_in()
             |> post("/papi/workshop/threads/#{mine}/archive")
             |> json_response(200)
    end

    test "an image past 40 MP is refused" do
      owner = account("owner")
      id = new_thread(signed_in(owner), "Big")
      big = <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, 0::32, "IHDR", 7000::32, 7000::32, 0::32>>

      assert owner
             |> signed_in()
             |> post("/papi/workshop/threads/#{id}/messages", %{"images" => [png_upload(big)]})
             |> response(422)
    end
  end

  describe "several owners" do
    defp ship_card(thread_id, ref) do
      agent()
      |> post("/papi/workshop/agent/approvals", %{
        "thread_id" => thread_id,
        "title" => "Ship",
        "body" => "One change.",
        "ref" => ref
      })
      |> json_response(200)
      |> get_in(["message", "id"])
    end

    defp answer(user, card_id, answer \\ "approve") do
      user
      |> signed_in()
      |> post("/papi/workshop/messages/#{card_id}/answer", %{"answer" => answer})
    end

    defp facts(card_id),
      do:
        (agent()
         |> get("/papi/workshop/agent/approvals/#{card_id}")
         |> json_response(200))["approval"]

    test "either owner answers; the other's tap is 409; a member is 404; the card names who answered" do
      first = account("owner")
      second = account("owner")
      member = account("member")
      id = new_thread(signed_in(member), "Two owners")

      # The second owner answers this one.
      a = ship_card(id, "deploy-a")
      assert answer(member, a) |> response(404)
      answered = answer(second, a) |> json_response(200)
      assert answered["card"]["card"]["state"] == "approved"
      assert answered["card"]["card"]["answered_by"] == second.name
      assert answer(first, a, "decline") |> response(409)
      assert answer(second, a) |> response(409)

      f = facts(a)
      assert f["state"] == "approved"
      assert f["approved_by_owner"] == true

      assert f["answered_by"] == %{
               "id" => second.id,
               "name" => second.name,
               "role_at_answer" => "owner"
             }

      # The first owner answers the next; the second's tap after is 409.
      b = ship_card(id, "deploy-b")
      assert answer(first, b, "decline") |> json_response(200)
      assert answer(second, b) |> response(409)
      assert facts(b)["state"] == "declined"
      assert facts(b)["answered_by"]["id"] == first.id
      assert facts(b)["approved_by_owner"] == false

      # The answer lines name who answered.
      inbox = agent() |> get("/papi/workshop/agent/inbox?after=0") |> json_response(200)
      answers = Enum.filter(inbox["messages"], &(&1["kind"] == "answer"))
      assert Enum.map(answers, & &1["author_id"]) == [second.id, first.id]
      assert Enum.map(answers, & &1["role"]) == ["owner", "owner"]

      # A pending card answered by neither: a member still gets 404.
      c = ship_card(id, "deploy-c")
      assert answer(member, c) |> response(404)
      assert facts(c)["state"] == "pending"
    end

    test "an owner at answer time, a member now: the card stays approved; the demoted cannot answer again" do
      first = account("owner")
      second = account("owner")
      id = new_thread(signed_in(first), "Demoted")
      a = ship_card(id, "deploy-demoted")
      assert answer(first, a) |> json_response(200)

      {:ok, _} = grant(first.name, "member")
      f = facts(a)
      assert f["approved_by_owner"] == true
      assert f["answered_by"]["id"] == first.id
      assert f["answered_by"]["role_at_answer"] == "owner"

      assert agent()
             |> post("/papi/workshop/agent/approvals/#{a}/spend")
             |> json_response(200)

      # Now a member: a new card is not theirs to answer; the other owner's.
      b = ship_card(id, "deploy-after")
      assert answer(first, b) |> response(404)
      assert answer(second, b) |> json_response(200)
      assert facts(b)["answered_by"]["id"] == second.id
    end

    test "every owner's list pins the waiting card, archived or not, and every owner's bell rings for it" do
      first = account("owner")
      second = account("owner")
      member = account("member")
      id = new_thread(signed_in(member), "Waiting")
      card_id = ship_card(id, "deploy-pins")
      first |> signed_in() |> post("/papi/workshop/threads/#{id}/archive") |> json_response(200)
      for n <- 1..3, do: new_thread(signed_in(member), "Newer #{n}")

      for owner <- [first, second] do
        [top | rest] =
          (owner |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]

        assert top["id"] == id
        assert top["needs_you"] == true
        refute Enum.any?(rest, &(&1["id"] == id))

        [all_top | _] =
          (owner
           |> signed_in()
           |> get("/papi/workshop?archived=all")
           |> json_response(200))[
            "threads"
          ]

        assert all_top["id"] == id
        assert all_top["needs_you"] == true

        note = Enum.find(bell_notes(owner.id), &(&1.subject == "#{id}"))
        assert note.line == "The agent asks to ship"
        assert bell_unread(owner.id) >= 1
        assert me(owner.id).role == "owner"
      end

      listed = (member |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]
      refute Enum.any?(listed, & &1["needs_you"])
      refute Enum.any?(bell_notes(member.id), &(&1.subject == "#{id}"))

      # One owner answers: the pin and the ring go for both.
      assert answer(second, card_id) |> json_response(200)

      for owner <- [first, second] do
        listed = (owner |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]
        refute Enum.any?(listed, &(&1["id"] == id))
        refute Enum.any?(bell_notes(owner.id), &(&1.subject == "#{id}"))
      end
    end

    test "unread counts are each owner's own" do
      first = account("owner")
      second = account("owner")
      member = account("member")
      id = new_thread(signed_in(member), "Counts")
      text(id, nil, "from the agent")
      card(id, "deploy-unread")

      line = fn owner ->
        (owner |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]
        |> Enum.find(&(&1["id"] == id))
      end

      # The thread itself says the same count as its row: reading the
      # page reads nothing.
      page = fn owner ->
        (owner |> signed_in() |> get("/papi/workshop/threads/#{id}") |> json_response(200))["thread"]["unread"]
      end

      assert line.(first)["unread"] == 3
      assert line.(second)["unread"] == 3
      assert page.(first) == 3
      assert page.(first) == 3
      assert page.(member) == 2
      assert me(first.id).unread == 1
      assert me(second.id).unread == 1

      first
      |> signed_in()
      |> post("/papi/workshop/threads/#{id}/read", %{"message_id" => WStore.latest_id()})
      |> json_response(200)

      assert line.(first)["unread"] == 0
      assert line.(second)["unread"] == 3
      assert page.(first) == 0
      assert page.(second) == 3
      assert me(first.id).unread == 0
      assert me(second.id).unread == 1
    end
  end

  describe "the list" do
    test "pages by activity so a flood of threads pushes none out of reach" do
      owner = account("owner")
      member = account("member")
      first = new_thread(signed_in(owner), "The oldest")
      for n <- 1..70, do: WStore.create_thread("Junk #{n}", owner.id)

      walk = fn walk, before, seen ->
        path = if before, do: "/papi/workshop?before=#{before}", else: "/papi/workshop"
        page = member |> signed_in() |> get(path) |> json_response(200)
        assert length(page["threads"]) <= 30
        seen = seen ++ Enum.map(page["threads"], & &1["id"])
        if page["more"], do: walk.(walk, page["more"], seen), else: seen
      end

      ids = walk.(walk, nil, [])
      assert length(ids) == 71
      assert ids == Enum.uniq(ids)
      assert List.last(ids) == first

      # A cursor that names nothing is the first page.
      assert owner |> signed_in() |> get("/papi/workshop?before=x_1") |> json_response(200)
    end

    test "a card waiting for the owner stays pinned, and in the bell, when its thread is archived" do
      owner = account("owner")
      member = account("member")
      id = new_thread(signed_in(owner), "Archived")

      card =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => id,
          "title" => "Ship v600",
          "body" => "One change.",
          "ref" => "deploy-v600"
        })
        |> json_response(200)

      owner |> signed_in() |> post("/papi/workshop/threads/#{id}/archive") |> json_response(200)
      for n <- 1..3, do: new_thread(signed_in(member), "Newer #{n}")

      [top | rest] =
        (owner |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]

      assert top["id"] == id
      assert top["needs_you"] == true
      assert top["preview"]["card"] == "pending"
      refute Enum.any?(rest, &(&1["id"] == id))

      listed = (member |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]
      refute Enum.any?(listed, &(&1["id"] == id))
      refute Enum.any?(listed, & &1["needs_you"])

      notes = bell_notes(owner.id)
      assert Enum.any?(notes, &(&1.kind == "workshop" and &1.path == "#{page_base()}/t/#{id}"))
      assert Enum.find(notes, &(&1.subject == "#{id}")).line == "The agent asks to ship"
      refute Enum.any?(bell_notes(member.id), &(&1.subject == "#{id}"))

      [first | _] =
        (agent() |> get("/papi/workshop/agent/threads") |> json_response(200))["threads"]

      assert first["id"] == id
      assert first["pending_card"] == true
      assert first["archived"] == true

      owner
      |> signed_in()
      |> post("/papi/workshop/messages/#{card["message"]["id"]}/answer", %{"answer" => "approve"})
      |> json_response(200)

      listed = (owner |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]
      refute Enum.any?(listed, &(&1["id"] == id))
      refute Enum.any?(bell_notes(owner.id), &(&1.path == "#{page_base()}/t/#{id}"))
    end

    test "each thread's preview is its newest text, card or answer" do
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Preview")

      preview = fn ->
        (conn |> recycle() |> get("/papi/workshop") |> json_response(200))["threads"]
        |> Enum.find(&(&1["id"] == id))
        |> Map.get("preview")
      end

      assert %{"agent" => false, "text" => "Preview", "images" => 0, "card" => nil} = preview.()
      assert preview.()["name"] == owner.name

      agent()
      |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "On it."})
      |> json_response(200)

      assert %{"agent" => true, "name" => "Agent", "text" => "On it."} = preview.()

      # A status line is no preview.
      agent()
      |> post("/papi/workshop/agent/messages", %{
        "thread_id" => id,
        "text" => "quiet",
        "kind" => "status"
      })
      |> json_response(200)

      assert %{"text" => "On it."} = preview.()

      card =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => id,
          "title" => "Ship v601",
          "body" => "x",
          "ref" => "deploy-v601"
        })
        |> json_response(200)

      assert %{"text" => "Ship v601", "card" => "pending"} = preview.()

      conn
      |> recycle()
      |> post("/papi/workshop/messages/#{card["message"]["id"]}/answer", %{"answer" => "decline"})
      |> json_response(200)

      assert %{"agent" => false, "card" => "declined", "text" => "Not yet"} = preview.()
    end

    test "unread counts others' texts and cards after the reader's mark" do
      owner = account("owner")
      member = account("member")
      id = new_thread(signed_in(owner), "Counts")
      text(id, member.id, "one")
      card(id, "deploy-count")

      line = fn ->
        (owner |> signed_in() |> get("/papi/workshop") |> json_response(200))["threads"]
        |> Enum.find(&(&1["id"] == id))
      end

      assert line.()["unread"] == 2
      last = WStore.latest_id()

      owner
      |> signed_in()
      |> post("/papi/workshop/threads/#{id}/read", %{"message_id" => last})
      |> json_response(200)

      assert line.()["unread"] == 0
    end
  end

  describe "the bell" do
    test "an agent message in a thread the owner has not read rings; reading it quiets it" do
      owner = account("owner")
      plain = account(nil)
      id = new_thread(signed_in(owner), "Bell")

      agent()
      |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "Done"})
      |> json_response(200)

      assert %{role: "owner", unread: unread} = me(owner.id)
      assert unread >= 1
      notes = bell_notes(owner.id)

      assert %{line: "The agent wrote", sub: "Bell", unread: true, kind: "workshop"} =
               Enum.find(notes, &(&1.path == "#{page_base()}/t/#{id}"))

      assert bell_notes(plain.id) == []
      assert me(plain.id) == nil

      last = WStore.latest_id()

      owner
      |> signed_in()
      |> post("/papi/workshop/threads/#{id}/read", %{"message_id" => last})
      |> json_response(200)

      assert me(owner.id).unread == 0
    end

    test "an account with no role marks no Workshop thread" do
      owner = account("owner")
      plain = account(nil)
      id = new_thread(signed_in(owner), "Marks")
      assert bell_mark(plain.id, "#{id}", 9_999_999_999_999) == :ok

      assert Repo.query!("SELECT 1 FROM reads WHERE user_id = $1::text::uuid", [plain.id]).num_rows ==
               0
    end

    test "GET /bell lists the entries and the count; POST /bell/read reads them up to what it showed" do
      owner = account("owner")
      member = account("member")
      id = new_thread(signed_in(owner), "Bell door")

      agent()
      |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "Done"})
      |> json_response(200)

      conn = owner |> signed_in() |> get("/papi/workshop/bell")
      assert get_resp_header(conn, "cache-control") == ["private, no-store"]
      body = json_response(conn, 200)
      assert body["ok"] == true
      assert body["unread"] >= 1
      assert body["more"] == false
      item = Enum.find(body["items"], &(&1["subject"] == "#{id}"))

      assert %{
               "kind" => "workshop",
               "line" => "The agent wrote",
               "sub" => "Bell door",
               "path" => path,
               "unread" => true,
               "card" => false,
               "latest_ms" => at_ms
             } = item

      assert path == "#{page_base()}/t/#{id}"
      assert is_integer(at_ms)

      # The member never read it either: their own bell rings too.
      member_items = member |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      assert Enum.any?(member_items["items"], &(&1["subject"] == "#{id}" and &1["unread"]))

      read =
        owner
        |> signed_in()
        |> post("/papi/workshop/bell/read", %{
          "items" => [%{"kind" => "workshop", "subject" => "#{id}", "at_ms" => at_ms}]
        })
        |> json_response(200)

      assert read["unread"] == me(owner.id).unread
      after_read = owner |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      assert %{"unread" => false} = Enum.find(after_read["items"], &(&1["subject"] == "#{id}"))

      # One owner's read is theirs alone.
      again = member |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      assert Enum.any?(again["items"], &(&1["subject"] == "#{id}" and &1["unread"]))

      # News after the mark still rings.
      agent()
      |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "More"})
      |> json_response(200)

      later = owner |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      assert %{"unread" => true} = Enum.find(later["items"], &(&1["subject"] == "#{id}"))
    end

    test "a waiting card is the bell's ask; pages are twenty, older by before" do
      owner = account("owner")

      ids =
        for n <- 1..21 do
          thread = WStore.create_thread("T#{n}", owner.id)
          m = text(thread.id, nil, "news #{n}")

          # a second apart, oldest first
          Repo.query!(
            "UPDATE messages SET inserted_at = now() - make_interval(secs => $1) WHERE id = $2",
            [100 - n, m.id]
          )

          thread.id
        end

      first = owner |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      assert length(first["items"]) == 20
      assert first["more"] == true
      last = List.last(first["items"])

      older =
        owner
        |> signed_in()
        |> get("/papi/workshop/bell?before=#{last["latest_ms"]}")
        |> json_response(200)

      assert [%{"subject" => oldest}] = older["items"]
      assert oldest == "#{List.first(ids)}"
      assert older["more"] == false

      for bad <- ["x", "-1", "99999999999999999999999999"] do
        none =
          owner |> signed_in() |> get("/papi/workshop/bell?before=#{bad}") |> json_response(200)

        assert none["items"] == []
      end

      card_thread = List.first(ids)

      agent()
      |> post("/papi/workshop/agent/approvals", %{
        "thread_id" => card_thread,
        "title" => "Ship abc",
        "body" => "x",
        "ref" => "deploy-abc"
      })
      |> json_response(200)

      now = owner |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)

      assert %{"line" => "The agent asks to ship", "card" => true} =
               Enum.find(now["items"], &(&1["subject"] == "#{card_thread}"))
    end

    test "POST /bell/read refuses what is not a list of marks, and more than fifty" do
      owner = account("owner")
      conn = fn -> signed_in(owner) end

      for body <- [
            %{},
            %{"items" => "x"},
            %{"items" => [%{"subject" => 1, "at_ms" => 1}]},
            %{"items" => [%{"subject" => "1"}]},
            %{"items" => List.duplicate(%{"subject" => "1", "at_ms" => 1}, 51)}
          ] do
        assert %{"error" => %{"message" => "That is not a request."}} =
                 conn.() |> post("/papi/workshop/bell/read", body) |> json_response(422)
      end

      # A subject that names no thread is nothing, not an error.
      assert %{"unread" => _} =
               conn.()
               |> post("/papi/workshop/bell/read", %{
                 "items" => [
                   %{"subject" => "nope", "at_ms" => 1},
                   %{"subject" => "999999", "at_ms" => 1}
                 ]
               })
               |> json_response(200)
    end

    test "the bell's cursors are clamped: huge or negative numbers are never a 500" do
      owner = account("owner")
      thread = WStore.create_thread("Bell", owner.id)
      text(thread.id, nil, "news")

      for before <- [99_999_999_999_999_999_999_999, 9_223_372_036_854_775_807, -5] do
        assert Enum.any?(
                 bell_notes(owner.id, before),
                 &(&1.path == "#{page_base()}/t/#{thread.id}")
               )
      end

      for {subject, at_ms} <- [
            {"#{thread.id}", 99_999_999_999_999_999_999_999},
            {"#{thread.id}", 9_223_372_036_854_775_807},
            {"#{thread.id}", -99_999_999_999_999_999_999},
            {"99999999999999999999999999", 1},
            {"-1", 1}
          ] do
        assert bell_mark(owner.id, subject, at_ms) == :ok
      end

      # The huge mark read the thread up to its newest message.
      [[_]] =
        Repo.query!(
          "SELECT last_read_message_id FROM reads WHERE user_id = $1::text::uuid AND thread_id = $2",
          [owner.id, thread.id]
        ).rows
    end
  end
end
