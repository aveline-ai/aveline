defmodule AvelineWeb.Workshop.HardeningTest do
  @moduledoc """
  The security reviews' fixes (docs/workshop.md): a spent approval never
  passes twice; a withdrawn card is never answered, approved or spent;
  uploads take a slot and a minute's budget before their bodies are read,
  and the budget is checked under a lock with the write; JSON doors refuse
  forms; enormous numbers are "nothing there".

  Ported from the Workshop's `Workshop.Web.HardeningTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.UploadSlots

  defp refused?(fun), do: match?({:unknown, 404}, unknown_answer(fun))

  describe "a spent approval" do
    test "is spent once, by the agent, and only when the owner approved it" do
      owner = account("owner")
      thread = WStore.create_thread("Ship", owner.id)
      c = card(thread.id, "deploy-#{String.duplicate("a", 40)}")

      assert agent() |> post("/papi/workshop/agent/approvals/#{c.id}/spend") |> response(409)
      assert agent() |> post("/papi/workshop/agent/approvals/999999/spend") |> response(404)
      assert refused?(fn -> guest() |> post("/papi/workshop/agent/approvals/#{c.id}/spend") end)

      owner
      |> signed_in()
      |> post("/papi/workshop/messages/#{c.id}/answer", %{"answer" => "approve"})
      |> json_response(200)

      facts = agent() |> get("/papi/workshop/agent/approvals/#{c.id}") |> json_response(200)
      assert facts["approval"]["spent"] == false

      first =
        agent() |> post("/papi/workshop/agent/approvals/#{c.id}/spend") |> json_response(200)

      assert first["approval"]["spent"] == true
      at = first["approval"]["spent_at_ms"]
      assert is_integer(at)

      # A second spend is refused: a card is used once.
      again = agent() |> post("/papi/workshop/agent/approvals/#{c.id}/spend") |> json_response(409)
      assert again["error"]["code"] == "spent"

      facts = agent() |> get("/papi/workshop/agent/approvals/#{c.id}") |> json_response(200)
      assert facts["approval"]["spent"] == true
      assert facts["approval"]["spent_at_ms"] == at
    end
  end

  describe "a withdrawn card" do
    test "only the agent withdraws, only a waiting card, once; it is never answered or spent" do
      owner = account("owner")
      member = account("member")
      thread = WStore.create_thread("Choices", owner.id)
      a = card(thread.id, "choice-a")
      b = card(thread.id, "choice-b")
      path = "/papi/workshop/agent/approvals/#{b.id}/withdraw"

      assert refused?(fn -> guest() |> post(path) end)
      assert refused?(fn -> agent(guest(), "wrong-" <> token()) |> post(path) end)
      assert refused?(fn -> member |> signed_in() |> post(path) end)

      assert refused?(fn ->
               member |> signed_in() |> post("/papi/workshop/messages/#{b.id}/withdraw")
             end)

      owner
      |> signed_in()
      |> post("/papi/workshop/messages/#{a.id}/answer", %{"answer" => "approve"})
      |> json_response(200)

      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(thread.id))
      first = agent() |> post(path) |> json_response(200)
      assert first["approval"]["state"] == "withdrawn"
      assert first["approval"]["withdrawn"] == true
      assert first["approval"]["approved_by_owner"] == false
      at = first["approval"]["withdrawn_at_ms"]
      assert is_integer(at)
      # The owner's open thread swaps the card at once.
      assert_receive %Phoenix.Socket.Broadcast{
        event: "card",
        payload: %{"card" => %{"state" => "withdrawn"}}
      }

      again = agent() |> post(path) |> json_response(200)
      assert again["approval"]["withdrawn_at_ms"] == at
      refute_receive %Phoenix.Socket.Broadcast{event: "card"}, 50

      assert agent() |> post("/papi/workshop/agent/approvals/#{a.id}/withdraw") |> response(409)
      assert agent() |> post("/papi/workshop/agent/approvals/999999/withdraw") |> response(404)

      refused =
        owner
        |> signed_in()
        |> post("/papi/workshop/messages/#{b.id}/answer", %{"answer" => "approve"})

      assert refused.status == 409
      assert Jason.decode!(refused.resp_body)["error"]["message"] == "That card was withdrawn."
      assert agent() |> post("/papi/workshop/agent/approvals/#{b.id}/spend") |> response(409)

      facts = agent() |> get("/papi/workshop/agent/approvals/#{b.id}") |> json_response(200)
      assert facts["approval"]["state"] == "withdrawn"
      assert facts["approval"]["answered_by"] == nil

      listed = owner |> signed_in() |> get("/papi/workshop") |> json_response(200)
      line = Enum.find(listed["threads"], &(&1["id"] == thread.id))
      assert line["needs_you"] == false
      assert line["pending_card"] == false
    end

    test "no token is the unknown answer before the withdraw route reads its body" do
      owner = account("owner")
      thread = WStore.create_thread("Unread", owner.id)
      c = card(thread.id, "choice-unread")
      path = "/papi/workshop/agent/approvals/#{c.id}/withdraw"

      garbage = fn conn ->
        conn |> put_req_header("content-type", "application/json") |> post(path, "{not json")
      end

      assert refused?(fn -> garbage.(guest()) end)
      assert refused?(fn -> garbage.(agent(guest(), "wrong-" <> token())) end)
      assert garbage.(agent()) |> response(400)
      facts = agent() |> get("/papi/workshop/agent/approvals/#{c.id}") |> json_response(200)
      assert facts["approval"]["state"] == "pending"
    end

    test "a tap racing a withdrawal: exactly one lands" do
      owner = account("owner")
      thread = WStore.create_thread("Race", owner.id)

      for round <- 1..12 do
        c = card(thread.id, "race-#{round}")
        tap = signed_in(owner)

        [answer, withdraw] =
          [
            fn ->
              post(tap, "/papi/workshop/messages/#{c.id}/answer", %{"answer" => "approve"})
            end,
            fn -> agent() |> post("/papi/workshop/agent/approvals/#{c.id}/withdraw") end
          ]
          |> Task.async_stream(& &1.(), timeout: :infinity, max_concurrency: 2)
          |> Enum.map(fn {:ok, conn} -> conn.status end)

        facts = agent() |> get("/papi/workshop/agent/approvals/#{c.id}") |> json_response(200)
        state = facts["approval"]["state"]

        answers =
          Repo.query!(
            "SELECT count(*) FROM messages WHERE kind = 'answer' AND answer_of = $1",
            [c.id]
          ).rows

        case {answer, withdraw} do
          {200, 409} ->
            assert state == "approved"
            assert facts["approval"]["withdrawn"] == false
            assert answers == [[1]]

          {409, 200} ->
            assert state == "withdrawn"
            assert facts["approval"]["answered_by"] == nil
            assert answers == [[0]]

          other ->
            flunk("round #{round}: both or neither landed: #{inspect(other)} (#{state})")
        end
      end
    end

    test "an unread withdrawn card in an open thread never rings as asking to ship" do
      owner = account("owner")
      thread = WStore.create_thread("Open choice", owner.id)
      c = card(thread.id, "choice-open")

      line = fn ->
        bell_notes(owner.id)
        |> Enum.find(&(&1.subject == "#{thread.id}"))
        |> Map.fetch!(:line)
      end

      assert line.() == "The agent asks to ship"
      agent() |> post("/papi/workshop/agent/approvals/#{c.id}/withdraw") |> json_response(200)
      assert line.() == "The agent wrote"

      [note] =
        Enum.filter(WStore.bell_notes(owner.id, 0, 50), &(&1.thread_id == thread.id))

      assert note.approval == false
      assert note.unread == true
    end

    test "a withdrawn card leaves the owner's pins and bell" do
      owner = account("owner")
      thread = WStore.create_thread("Archived choice", owner.id)
      c = card(thread.id, "choice-archived")
      WStore.archive_thread(thread.id)

      pinned = fn ->
        owner
        |> signed_in()
        |> get("/papi/workshop")
        |> json_response(200)
        |> Map.fetch!("threads")
        |> Enum.any?(&(&1["id"] == thread.id))
      end

      rung = fn -> Enum.any?(bell_notes(owner.id), &(&1.subject == "#{thread.id}")) end
      assert pinned.()
      assert rung.()
      agent() |> post("/papi/workshop/agent/approvals/#{c.id}/withdraw") |> json_response(200)
      refute pinned.()
      refute rung.()
      assert WStore.pending_threads(owner.id) |> Enum.all?(&(&1.thread.id != thread.id))
    end
  end

  describe "uploads" do
    test "an account with two uploads in flight is told to wait, before its body is read" do
      owner = account("owner")
      thread = WStore.create_thread("Up", owner.id)
      {:ok, _} = Task.async(fn -> UploadSlots.acquire(owner.id) end) |> Task.await()
      {:ok, _} = Task.async(fn -> UploadSlots.acquire(owner.id) end) |> Task.await()
      # The tasks that held them have ended: their monitors give them back.
      assert none_held()

      parent = self()

      holders =
        for _ <- 1..2 do
          spawn(fn ->
            send(parent, {:held, UploadSlots.acquire(owner.id)})
            receive do: (:go -> :ok)
          end)
        end

      for _ <- holders, do: assert_receive({:held, {:ok, _}})

      refused =
        owner
        |> signed_in()
        |> post("/papi/workshop/threads/#{thread.id}/messages", %{"images" => [png_upload()]})

      assert refused.status == 429
      assert Jason.decode!(refused.resp_body)["error"]["message"] =~ "One upload at a time"
      for h <- holders, do: send(h, :go)
      assert none_held()

      owner
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread.id}/messages", %{"images" => [png_upload()]})
      |> json_response(200)

      assert none_held()
    end

    test "an account's minute of uploads is spent before the body is read" do
      owner = account("owner")
      thread = WStore.create_thread("Minute", owner.id)
      for _ <- 1..20, do: Aveline.Chat.Limiter.allow([{"chat_upload:#{owner.id}:minute", 20, 60}])

      refused =
        owner
        |> signed_in()
        |> post("/papi/workshop/threads/#{thread.id}/messages", %{"images" => [png_upload()]})

      assert refused.status == 429
      assert [_] = get_resp_header(refused, "retry-after")
      assert none_held()
    end

    test "an upload's temp file is gone once the answer is sent" do
      owner = account("owner")
      thread = WStore.create_thread("Tmp", owner.id)
      upload = png_upload()

      owner
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread.id}/messages", %{"images" => [upload]})
      |> json_response(200)

      refute File.exists?(upload.path)
      uploads = for _ <- 1..5, do: png_upload()

      refused =
        owner
        |> signed_in()
        |> post("/papi/workshop/threads/#{thread.id}/messages", %{"images" => uploads})

      assert refused.status in 400..499
      for u <- uploads, do: refute(File.exists?(u.path))
      assert none_held()
    end

    test "the agent's message takes the older `image` too; any other file part is a 422" do
      owner = account("owner")
      thread = WStore.create_thread("Parts", owner.id)
      post_parts = fn fields -> agent() |> post("/papi/workshop/agent/messages", fields) end
      base = %{"thread_id" => to_string(thread.id), "text" => "Stills"}

      one = png_upload()
      ok = post_parts.(Map.put(base, "image", one)) |> json_response(200)
      assert length(ok["message"]["file_ids"]) == 1
      refute File.exists?(one.path)

      both = for _ <- 1..4, do: png_upload()

      mixed =
        post_parts.(
          base
          |> Map.put("images", Enum.take(both, 3))
          |> Map.put("image", List.last(both))
        )
        |> json_response(200)

      assert length(mixed["message"]["file_ids"]) == 4

      eleven = for _ <- 1..11, do: png_upload()

      over =
        post_parts.(
          base
          |> Map.put("images", Enum.take(eleven, 10))
          |> Map.put("image", List.last(eleven))
        )

      assert over.status == 422
      assert Jason.decode!(over.resp_body)["error"]["message"] == "Up to 10 images."
      for u <- eleven, do: refute(File.exists?(u.path))

      stored = Repo.query!("SELECT count(*) FROM files").rows
      messages = Repo.query!("SELECT count(*) FROM messages").rows
      [a, b, c, d, e] = for _ <- 1..5, do: png_upload()

      strays = [
        {Map.put(base, "picture", a), [a]},
        {Map.put(base, "text", b), [b]},
        {base |> Map.put("images", [c]) |> Map.put("extra", %{"a" => d}), [c, d]},
        {Map.put(base, "replies", [e]), [e]}
      ]

      for {fields, uploads} <- strays do
        stray = post_parts.(fields)
        assert stray.status == 422, inspect(Map.keys(fields))
        assert Jason.decode!(stray.resp_body)["error"]["message"] =~ "images[]"
        for u <- uploads, do: refute(File.exists?(u.path))
      end

      assert Repo.query!("SELECT count(*) FROM files").rows == stored
      assert Repo.query!("SELECT count(*) FROM messages").rows == messages
      assert none_held()

      card =
        agent()
        |> post("/papi/workshop/agent/approvals", %{
          "thread_id" => to_string(thread.id),
          "title" => "Ship",
          "ref" => "parts-card",
          "picture" => png_upload()
        })

      assert card.status == 422
      assert none_held()
    end

    test "words alone go as JSON: no upload slot, so two quick sends both land" do
      owner = account("owner")
      thread = WStore.create_thread("Words", owner.id)
      parent = self()

      holders =
        for _ <- 1..2 do
          spawn(fn ->
            send(parent, {:held, UploadSlots.acquire(owner.id)})
            receive do: (:go -> :ok)
          end)
        end

      for _ <- holders, do: assert_receive({:held, {:ok, _}})

      for text <- ["one", "two"] do
        sent =
          owner
          |> signed_in()
          |> put_req_header("content-type", "application/json")
          |> post(
            "/papi/workshop/threads/#{thread.id}/messages",
            Jason.encode!(%{text: text, client_ref: text})
          )
          |> json_response(200)

        assert sent["message"]["body"] == text
        assert sent["message"]["client_ref"] == text
      end

      for h <- holders, do: send(h, :go)
      assert none_held()
    end

    test "a body parse that raises anything gives its slot back before the exception goes on" do
      {:ok, ref} = UploadSlots.acquire("acct-raise")
      assert {1, _} = UploadSlots.held()

      conn =
        Plug.Test.conn(:post, "/papi/workshop/threads/1/messages", "")
        |> Plug.Conn.put_req_header("content-type", "application/json")
        |> Plug.Conn.put_private(:chat_upload_slot, ref)
        # An adapter whose read raises what none of the three rescues names.
        |> Map.put(:adapter, {Plug.Adapters.Test.Conn, %{req_body: nil}})

      assert_raise ArgumentError, fn -> AvelineWeb.Plugs.ChatBody.call(conn, []) end
      assert none_held()
    end

    test "the node holds four at most, across accounts" do
      parent = self()

      holders =
        for n <- 1..4 do
          spawn(fn ->
            send(parent, {:held, UploadSlots.acquire("acct-#{n}")})
            receive do: (:go -> :ok)
          end)
        end

      for _ <- holders, do: assert_receive({:held, {:ok, _}})
      assert {:busy, :node} = UploadSlots.acquire("acct-5")
      for h <- holders, do: send(h, :go)
      assert none_held()
    end

    test "two posts at the day's cap: the lock lets one through" do
      owner = account("owner")
      thread = WStore.create_thread("Cap", owner.id)

      draft = %{
        thread_id: thread.id,
        user_id: owner.id,
        kind: "text",
        body: "x",
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: []
      }

      check = fn usage ->
        Process.sleep(100)
        if usage.day_messages >= 1, do: {:error, "Full."}, else: :ok
      end

      results =
        [
          Task.async(fn -> WStore.post_budgeted(draft, check) end),
          Task.async(fn -> WStore.post_budgeted(draft, check) end)
        ]
        |> Task.await_many(5000)

      assert Enum.count(results, &match?({:ok, _}, &1)) == 1
      assert Enum.count(results, &(&1 == {:error, "Full."})) == 1
    end

    test "an image fetched past the minute's budget is a 429" do
      member = account("member")
      thread = WStore.create_thread("Pics", member.id)

      m =
        WStore.post(%{
          thread_id: thread.id,
          user_id: member.id,
          kind: "text",
          body: "",
          replies: [],
          card: nil,
          answer_of: nil,
          uploads: [%{content_type: "image/png", width: 1, height: 1, bytes: png()}]
        })

      [image] = m.images
      conn = signed_in(member)

      for _ <- 1..120 do
        assert conn |> recycle() |> get("#{papi()}/files/#{image.id}") |> response(200)
      end

      assert conn |> recycle() |> get("#{papi()}/files/#{image.id}") |> response(429)
    end

    test "posting past the minute's thirty is a 429 that names its wait" do
      owner = account("owner")
      thread = WStore.create_thread("Flood", owner.id)
      conn = signed_in(owner)

      for n <- 1..30 do
        conn
        |> recycle()
        |> post("/papi/workshop/threads/#{thread.id}/messages", %{"text" => "#{n}"})
        |> json_response(200)
      end

      flood =
        conn
        |> recycle()
        |> post("/papi/workshop/threads/#{thread.id}/messages", %{"text" => "x"})

      assert flood.status == 429
      error = Jason.decode!(flood.resp_body)["error"]
      assert error["code"] == "rate_limited"
      assert error["message"] == "That's a lot at once. Try again in a minute."
      assert error["retry_after_s"] >= 1
    end
  end

  describe "bodies" do
    test "a form or multipart body on a JSON door is a 415, never a crash" do
      owner = account("owner")
      thread = WStore.create_thread("Forms", owner.id)

      assert owner
             |> signed_in()
             |> put_req_header("content-type", "multipart/form-data; boundary=x")
             |> post(
               "/papi/workshop/threads/#{thread.id}/title",
               "--x\r\ncontent-disposition: form-data; name=\"title\"\r\n\r\nNew\r\n--x--\r\n"
             )
             |> response(415)

      assert owner
             |> signed_in()
             |> put_req_header("content-type", "application/x-www-form-urlencoded")
             |> post("/papi/workshop/threads/#{thread.id}/read", "message_id=1")
             |> response(415)

      assert agent()
             |> put_req_header("content-type", "application/x-www-form-urlencoded")
             |> put("/papi/workshop/agent/status", "thread_id=1&state=idle")
             |> response(415)
    end

    test "a holder's JSON answer through the endpoint needs its CSRF token" do
      owner = account("owner")
      thread = WStore.create_thread("Csrf", owner.id)
      c = card(thread.id, "deploy-csrf-json")
      {page, token} = page(owner)

      json = fn headers ->
        Enum.reduce(headers, recycle(page), fn {k, v}, conn -> put_req_header(conn, k, v) end)
        |> put_private(:plug_skip_csrf_protection, false)
        |> put_req_header("content-type", "application/json")
        |> post("/papi/workshop/messages/#{c.id}/answer", ~s({"answer":"approve"}))
      end

      refused = json.([])
      assert refused.status == 403
      assert Jason.decode!(refused.resp_body)["error"]["code"] == "csrf"

      [[state]] =
        Repo.query!("SELECT approval_state FROM messages WHERE id = $1", [c.id]).rows

      assert state == "pending"

      answered = json.([{"x-csrf-token", token}])
      assert answered.status == 200

      [[state]] =
        Repo.query!("SELECT approval_state FROM messages WHERE id = $1", [c.id]).rows

      assert state == "approved"
    end
  end

  describe "numbers" do
    test "an enormous id or cursor is nothing there, not a 500" do
      owner = account("owner")
      huge = "99999999999999999999999999"
      conn = signed_in(owner)
      assert conn |> recycle() |> get("/papi/workshop/threads/#{huge}") |> response(404)

      assert conn
             |> recycle()
             |> get("/papi/workshop?before=#{huge}_#{huge}")
             |> json_response(200)

      assert conn |> recycle() |> get("#{papi()}/files/#{huge}") |> response(404)

      assert conn
             |> recycle()
             |> get("/papi/workshop/threads/#{huge}?before=#{huge}")
             |> response(404)

      assert agent() |> get("/papi/workshop/agent/inbox?after=#{huge}") |> json_response(200)
      assert agent() |> get("/papi/workshop/agent/threads/#{huge}") |> response(404)
      assert agent() |> get("/papi/workshop/agent/approvals/#{huge}") |> response(404)
      assert agent() |> get("/papi/workshop/agent/files/#{huge}") |> response(404)

      assert agent()
             |> get("/papi/workshop/agent/threads?before=4611686018427387904_4611686018427387904")
             |> json_response(200)

      assert agent() |> get("/papi/workshop/agent/releases?before=#{huge}") |> json_response(200)
    end
  end
end
