defmodule AvelineWeb.Workshop.PeopleChatTest do
  @moduledoc """
  People talking to people (docs/workshop.md, "Asides", "Reactions",
  "Typing"): a message that tags a role-holder is an aside, kept from the
  agent at every one of its doors and rung on the tagged person's bell;
  reactions are on and off, one of a kind per person, live, and never the
  agent's; typing is relayed to the thread's others only.

  Ported from the Workshop's `Workshop.Web.PeopleChatTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  import Phoenix.ChannelTest, except: [push: 3]

  alias Aveline.Chat.Rules

  defp unique(base), do: "#{base}#{System.unique_integer([:positive])}"

  defp new_thread(user, text, extra \\ %{}) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads", Map.merge(%{"text" => text}, extra))
    |> json_response(200)
  end

  defp say(user, thread_id, text) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads/#{thread_id}/messages", %{"text" => text})
    |> json_response(200)
    |> Map.fetch!("message")
  end

  defp l_agent_get(path), do: agent() |> get("/papi/workshop/agent" <> path)

  describe "tags (Aveline.Chat.Rules.tags/2)" do
    @people [
      {"a", "Ann"},
      {"b", "Ann Lee"},
      {"c", "kim"},
      {"d", "Bo_b"}
    ]

    test "a role-holder's name after an @, any case, the longest name first" do
      assert Rules.tags("@ann look", @people) == [{"a", "@ann"}]
      assert Rules.tags("@ANN LEE look", @people) == [{"b", "@ANN LEE"}]

      assert Rules.tags("hey @Kim, and @ann lee.", @people) == [
               {"c", "@Kim"},
               {"b", "@ann lee"}
             ]

      assert Rules.tags("@Ann", @people) == [{"a", "@Ann"}]
      assert Rules.tags("(@bo_b)", @people) == [{"d", "@bo_b"}]
    end

    test "anything else after an @ is plain text" do
      assert Rules.tags("@Annie hi", @people) == []
      assert Rules.tags("mail ann@example.com", @people) == []
      assert Rules.tags("x@Ann", @people) == []
      assert Rules.tags("@ nobody", @people) == []
      assert Rules.tags("@someone", @people) == []
      assert Rules.tags("@", @people) == []
      assert Rules.tags("@ann", []) == []
    end

    test "each person once, in the order first tagged" do
      assert Rules.tags("@kim @ann @Kim", @people) == [{"c", "@kim"}, {"a", "@ann"}]
    end

    test "a tag ends at punctuation and at the end of the text" do
      assert Rules.tags("@ann!", @people) == [{"a", "@ann"}]
      assert Rules.tags("hi @kim", @people) == [{"c", "@kim"}]
      assert Rules.tags("@ann\nnext", @people) == [{"a", "@ann"}]
    end
  end

  describe "asides" do
    test "a tag makes an aside: people see it with its chip; untagged words are as before" do
      owner = named("owner", unique("Alex "))
      member = named("member", unique("Kim"))
      thread = new_thread(owner, "Plain words")["thread"]["id"]

      plain = say(owner, thread, "nothing for anyone")
      assert plain["aside"] == false
      assert plain["tags"] == []

      lower = String.downcase(member.name)
      aside = say(owner, thread, "@#{lower} look at this prompt")
      assert aside["aside"] == true

      assert aside["tags"] == [
               %{"id" => member.id, "name" => member.name, "written" => "@#{lower}"}
             ]

      page =
        member
        |> signed_in()
        |> get("/papi/workshop/threads/#{thread}")
        |> json_response(200)

      assert Enum.map(page["messages"], & &1["aside"]) == [false, false, true]
      # Who is here, as `GET members` says them.
      assert %{"name" => name, "photo" => nil, "role" => "member", "joined_at_ms" => joined} =
               Enum.find(page["people"], &(&1["id"] == member.id))

      assert name == member.name and is_integer(joined)
      assert page["people"] == (member |> signed_in() |> get("/papi/workshop/members") |> json_response(200))["members"]

      assert Enum.map(page["reactions"], & &1["reaction"]) ==
               ~w(up down laugh heart fire eyes skull)

      # A rename: the chip says the name now; the words stay as written.
      renamed = unique("Kav")
      Repo.query!("UPDATE users SET username = $2 WHERE id = $1::text::uuid", [member.id, renamed])

      again =
        member |> signed_in() |> get("/papi/workshop/threads/#{thread}") |> json_response(200)

      assert List.last(again["messages"])["tags"] == [
               %{"id" => member.id, "name" => renamed, "written" => "@#{lower}"}
             ]
    end

    test "only a role-holder now is tagged: a revoked name is plain text; tagging yourself is an aside" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      plain = named(nil, unique("Plain"))
      thread = new_thread(owner, "Roles")["thread"]["id"]

      assert say(owner, thread, "@#{plain.name} hi")["aside"] == false
      assert say(owner, thread, "@#{member.name} hi")["aside"] == true

      {:ok, _} = revoke(member.name)
      assert say(owner, thread, "@#{member.name} hi again")["aside"] == false

      mine = say(owner, thread, "@#{owner.name} note to self")
      assert mine["aside"] == true
      # Nobody's bell rings for it: not even the author's.
      assert Enum.all?(bell_notes(owner.id), &(&1.note == false))
    end

    test "the agent's inbox never carries an aside, the cursor passes over it, and it wakes nobody" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = new_thread(owner, "Inbox")["thread"]["id"]
      cursor = WStore.latest_id()

      Phoenix.PubSub.subscribe(Aveline.PubSub, WStore.inbox_topic())
      aside = say(owner, thread, "@#{member.name} roast this")
      refute_received :aveline_inbox

      # Only an aside after the cursor: nothing, the cursor where it was,
      # and latest_id is not the aside's.
      only = l_agent_get("/inbox?after=#{cursor}") |> json_response(200)
      assert only["messages"] == []
      assert only["cursor"] == cursor
      assert only["latest_id"] < aside["id"]
      first = l_agent_get("/inbox?after=0&wait=0") |> json_response(200)
      assert first["latest_id"] < aside["id"]

      # The long poll is not woken by an aside: it waits its second out.
      started = System.monotonic_time(:millisecond)
      waited = l_agent_get("/inbox?after=#{cursor}&wait=1") |> json_response(200)
      assert waited["messages"] == []
      assert System.monotonic_time(:millisecond) - started >= 900
      # (The request ran in this process and left the topic as it ended.)
      Phoenix.PubSub.subscribe(Aveline.PubSub, WStore.inbox_topic())

      next = say(member, thread, "plain words for the agent")
      assert_received :aveline_inbox

      inbox = l_agent_get("/inbox?after=#{cursor}") |> json_response(200)
      assert Enum.map(inbox["messages"], & &1["id"]) == [next["id"]]
      assert inbox["cursor"] == next["id"]
      assert inbox["latest_id"] == next["id"]

      # Nothing of tags or reactions on the agent's line.
      [line] = inbox["messages"]
      refute Map.has_key?(line, "aside")
      refute Map.has_key?(line, "tags")
      refute Map.has_key?(line, "reactions")
    end

    test "the agent's thread, list, files and cards leave the aside out" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = new_thread(owner, "Shown to the agent")["thread"]["id"]
      said = say(member, thread, "for the agent")

      aside =
        owner
        |> signed_in()
        |> post("/papi/workshop/threads/#{thread}/messages", %{
          "text" => "@#{member.name} a still",
          "images" => [png_upload()]
        })
        |> json_response(200)
        |> Map.fetch!("message")

      assert aside["aside"]
      [image] = aside["images"]

      read = l_agent_get("/threads/#{thread}") |> json_response(200)
      assert Enum.map(read["messages"], & &1["text"]) == ["Shown to the agent", "for the agent"]
      assert read["thread"]["last_message_id"] == said["id"]
      assert read["thread"]["last_message_ms"] == said["at_ms"]

      # The list: its preview, its last message and its order are the
      # agent's to read, never the aside's. A test's rows share one
      # transaction's clock, so the moments are set: `thread`'s plain words
      # ten minutes ago and its aside now; `other` five minutes ago. People
      # see `thread` first, the agent `other`.
      other = new_thread(owner, "Older thread")["thread"]["id"]
      newer = say(owner, thread, "@#{member.name} again")
      assert newer["aside"]

      ago = fn minutes -> "(now() AT TIME ZONE 'UTC') - interval '#{minutes} minutes'" end

      Repo.query!(
        "UPDATE messages SET inserted_at = #{ago.(10)} WHERE thread_id = $1 AND NOT aside",
        [thread]
      )

      Repo.query!("UPDATE messages SET inserted_at = #{ago.(5)} WHERE thread_id = $1", [
        other
      ])

      Repo.query!("UPDATE threads SET last_message_at = #{ago.(5)} WHERE id = $1", [
        other
      ])

      said =
        Map.put(
          said,
          "at_ms",
          hd(
            l_agent_get("/threads/#{thread}")
            |> json_response(200)
            |> Map.fetch!("messages")
            |> Enum.reverse()
          )["at_ms"]
        )

      people_list = owner |> signed_in() |> get("/papi/workshop") |> json_response(200)
      assert hd(people_list["threads"])["id"] == thread

      list = l_agent_get("/threads") |> json_response(200)
      assert hd(list["threads"])["id"] == other
      row = Enum.find(list["threads"], &(&1["id"] == thread))
      assert row["preview"]["text"] == "for the agent"
      assert row["last_message_id"] == said["id"]
      assert row["last_message_ms"] == said["at_ms"]
      assert row["unread"] == 0

      # A second page by the agent's cursor still reaches every thread.
      assert list["more"] == nil

      # Its image: people's, never the agent's.
      assert owner |> signed_in() |> get("/papi/workshop/files/#{image["id"]}") |> response(200)
      assert l_agent_get("/files/#{image["id"]}") |> json_response(404)

      # Its id is no card.
      assert l_agent_get("/approvals/#{aside["id"]}") |> json_response(404)

      for door <- ["spend", "withdraw"] do
        assert agent()
               |> post("/papi/workshop/agent/approvals/#{aside["id"]}/#{door}", %{})
               |> json_response(404)
      end
    end

    test "a thread whose first message is an aside: titled Aside, and not there for the agent until a plain one" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))

      made = new_thread(owner, "@#{member.name} secret plans for the bar")
      thread = made["thread"]["id"]
      assert made["thread"]["title"] == "Aside"
      assert made["message"]["aside"]

      assert l_agent_get("/threads/#{thread}") |> json_response(404)
      list = l_agent_get("/threads") |> json_response(200)
      refute Enum.any?(list["threads"], &(&1["id"] == thread))

      for {method, path, body} <- [
            {:post, "/messages", %{"thread_id" => thread, "text" => "hi"}},
            {:post, "/approvals", %{"thread_id" => thread, "title" => "Ship", "body" => "b", "ref" => "r-aside"}},
            {:put, "/status", %{"thread_id" => thread, "state" => "building", "text" => "x"}},
            {:post, "/releases",
             %{
               "version" => "v900",
               "sha" => String.duplicate("a", 40),
               "text" => "words",
               "thread_ids" => [thread]
             }}
          ] do
        conn =
          case method do
            :post -> agent() |> post("/papi/workshop/agent" <> path, body)
            :put -> agent() |> put("/papi/workshop/agent" <> path, body)
          end

        assert conn.status in [404, 422], "#{path} answered #{conn.status}"
      end

      # A plain message: the thread is the agent's now, titled as people
      # left it (never from the aside's words).
      plain = say(member, thread, "ok, what should the bar do?")
      read = l_agent_get("/threads/#{thread}") |> json_response(200)
      assert read["thread"]["title"] == "Aside"
      assert Enum.map(read["messages"], & &1["id"]) == [plain["id"]]
      refute read |> Jason.encode!() |> String.contains?("secret plans")
    end

    test "a page of the agent's thread is fifty of its own messages, asides passed over" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = new_thread(owner, "Long")["thread"]["id"]

      # Straight to the rows: a hundred posts are past a minute's budget.
      for i <- 1..52 do
        text(thread, owner.id, "plain #{i}")

        WStore.post(%{
          thread_id: thread,
          user_id: owner.id,
          kind: "text",
          body: "@#{member.name} aside #{i}",
          replies: [],
          card: nil,
          answer_of: nil,
          uploads: [],
          tags: [{member.id, "@#{member.name}"}]
        })
      end

      page = l_agent_get("/threads/#{thread}") |> json_response(200)
      assert length(page["messages"]) == 50
      assert page["more"] == true
      refute Enum.any?(page["messages"], &String.contains?(&1["text"], "aside"))

      older =
        l_agent_get("/threads/#{thread}?before=#{hd(page["messages"])["id"]}") |> json_response(200)

      assert Enum.map(older["messages"], & &1["text"]) == ["Long", "plain 1", "plain 2"]
      assert older["more"] == false
    end

    test "the tagged person's bell rings with a note; others' do not; reading it quiets it" do
      owner = named("owner", unique("Alex"))
      member = named("member", unique("Kim"))
      bystander = named("member", unique("Other"))
      thread = new_thread(member, "Prompts")["thread"]["id"]
      before = bell_unread(member.id)

      aside = say(owner, thread, "@#{member.name} this prompt is a crime")

      assert bell_unread(member.id) == before + 1
      assert bell_unread(member.id) == before + 1

      body = member |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      item = Enum.find(body["items"], &(&1["subject"] == "#{thread}"))

      assert %{
               "kind" => "workshop",
               "note" => true,
               "line" => line,
               "sub" => "Prompts",
               "unread" => true,
               "card" => false
             } = item

      assert line == "#{owner.name} left you a note"
      assert item["by"] == %{"id" => owner.id, "name" => owner.name}
      assert item["path"] == "#{page_base()}/t/#{thread}"

      refute Enum.any?(bell_notes(bystander.id), &(&1.subject == "#{thread}"))
      refute Enum.any?(bell_notes(owner.id), &(&1.subject == "#{thread}"))

      # Untagged readers still count the aside unread in their list (it is
      # a message in the thread for people).
      list = bystander |> signed_in() |> get("/papi/workshop") |> json_response(200)
      assert Enum.find(list["threads"], &(&1["id"] == thread))["unread"] >= 1

      member
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread}/read", %{"message_id" => aside["id"]})
      |> json_response(200)

      assert bell_unread(member.id) == before
      read = Enum.find(bell_notes(member.id), &(&1.subject == "#{thread}"))
      assert read.unread == false
      assert read.line == "#{owner.name} left you a note"

      # The agent's newer words take the entry back.
      agent()
      |> post("/papi/workshop/agent/messages", %{"thread_id" => thread, "text" => "Done"})
      |> json_response(200)

      assert Enum.find(bell_notes(member.id), &(&1.subject == "#{thread}")).line ==
               "The agent wrote"
    end

    test "a note in an archived thread rings while unread" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = new_thread(owner, "Archived")["thread"]["id"]

      owner
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread}/archive", %{})
      |> json_response(200)

      aside = say(owner, thread, "@#{member.name} still here")
      assert Enum.any?(bell_notes(member.id), &(&1.subject == "#{thread}" and &1.unread))

      member
      |> signed_in()
      |> post("/papi/workshop/threads/#{thread}/read", %{"message_id" => aside["id"]})
      |> json_response(200)

      refute Enum.any?(bell_notes(member.id), &(&1.subject == "#{thread}"))
    end
  end

  describe "reactions" do
    defp react(user, message_id, reaction) do
      user
      |> signed_in()
      |> post("/papi/workshop/messages/#{message_id}/react", %{"reaction" => reaction})
    end

    test "on, then off; one of a kind per person; counts and who, in the set's order" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = new_thread(owner, "React")["thread"]["id"]
      m = say(member, thread, "my dumb prompt")

      a = react(owner, m["id"], "down") |> json_response(200)
      assert a["message_id"] == m["id"]

      assert a["reactions"] == [
               %{
                 "reaction" => "down",
                 "count" => 1,
                 "by" => [%{"id" => owner.id, "name" => owner.name}]
               }
             ]

      b = react(member, m["id"], "skull") |> json_response(200)
      c = react(member, m["id"], "down") |> json_response(200)
      assert length(b["reactions"]) == 2

      assert Enum.map(c["reactions"], &{&1["reaction"], &1["count"]}) == [
               {"down", 2},
               {"skull", 1}
             ]

      # Again: taken back.
      d = react(owner, m["id"], "down") |> json_response(200)

      assert Enum.map(d["reactions"], &{&1["reaction"], &1["count"]}) == [
               {"down", 1},
               {"skull", 1}
             ]

      # The table's key: one of a kind per person per message.
      assert_raise Postgrex.Error, fn ->
        Repo.query!(
          "INSERT INTO reactions (message_id, user_id, reaction, inserted_at) VALUES ($1, $2::text::uuid, 'down', now())",
          [m["id"], member.id]
        )
      end

      page = owner |> signed_in() |> get("/papi/workshop/threads/#{thread}") |> json_response(200)
      shown = Enum.find(page["messages"], &(&1["id"] == m["id"]))
      assert Enum.map(shown["reactions"], & &1["reaction"]) == ["down", "skull"]
    end

    test "the fixed set only; a text or a card only; nothing there is 404" do
      owner = named("owner", unique("Own"))
      thread = new_thread(owner, "Set")["thread"]["id"]
      m = say(owner, thread, "words")

      assert react(owner, m["id"], "thumbsup") |> json_response(422)
      assert react(owner, m["id"], "") |> json_response(422)

      assert owner
             |> signed_in()
             |> post("/papi/workshop/messages/#{m["id"]}/react", %{"reaction" => 1})
             |> json_response(422)

      assert react(owner, 999_999_999, "up") |> json_response(404)
      assert react(owner, "nope", "up") |> json_response(404)

      card = card(thread, "deploy-react")
      assert react(owner, card.id, "fire") |> json_response(200)

      status =
        agent()
        |> post("/papi/workshop/agent/messages", %{
          "thread_id" => thread,
          "text" => "working",
          "kind" => "status"
        })
        |> json_response(200)

      assert react(owner, status["message"]["id"], "up") |> json_response(404)
    end

    test "live for everyone with the thread open; never the agent's, the reactor's bell or an unread count" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = new_thread(owner, "Live")["thread"]["id"]
      m = say(owner, thread, "react to me")
      cursor = WStore.latest_id()

      {:ok, _, _} =
        user_socket(member.id)
        |> subscribe_and_join(AvelineWeb.WorkspaceChannel, thread_topic(thread))

      bell = bell_unread(member.id)
      list = owner |> signed_in() |> get("/papi/workshop") |> json_response(200)
      unread = Enum.find(list["threads"], &(&1["id"] == thread))["unread"]
      Phoenix.PubSub.subscribe(Aveline.PubSub, WStore.inbox_topic())

      react(member, m["id"], "laugh") |> json_response(200)

      assert_push "reactions", %{"message_id" => id, "reactions" => [%{"reaction" => "laugh"}]}
      assert id == m["id"]
      refute_received :aveline_inbox

      # The reactor's bell is quiet (the author's note: reaction_notes_test).
      assert bell_unread(member.id) == bell
      list = owner |> signed_in() |> get("/papi/workshop") |> json_response(200)
      assert Enum.find(list["threads"], &(&1["id"] == thread))["unread"] == unread

      assert (l_agent_get("/inbox?after=#{cursor}") |> json_response(200))["messages"] == []

      for path <- ["/threads/#{thread}", "/threads", "/inbox?after=0"] do
        text = l_agent_get(path) |> response(200)
        refute text =~ "reactions"
        refute text =~ "laugh"
      end
    end

    test "nobody without a role reacts: the unknown answer" do
      owner = named("owner", unique("Own"))
      plain = named(nil, unique("Plain"))
      thread = new_thread(owner, "Doors")["thread"]["id"]
      m = say(owner, thread, "words")

      for conn <- [guest(), signed_in(plain), signed_in(owner, viewing: true)] do
        assert {:unknown, 404} =
                 unknown_answer(fn ->
                   post(conn, "/papi/workshop/messages/#{m["id"]}/react", %{"reaction" => "up"})
                 end)
      end

      assert Repo.query!("SELECT 1 FROM reactions", []).num_rows == 0
    end
  end

  describe "typing" do
    # A socket of the account's on the topic, its pushes coming to this
    # process; the topic's broadcasts are heard only by a test that
    # subscribes to them itself (once).
    defp enter(user_id, topic) do
      {:ok, _, socket} =
        user_socket(user_id)
        |> Phoenix.ChannelTest.join(AvelineWeb.WorkspaceChannel, topic)

      socket
    end

    # A socket's transport for the test: tells `to` each push it gets, and
    # lives on (a transport that ends closes its channels).
    defp relay(to) do
      receive do
        %Phoenix.Socket.Message{event: "typing", payload: p} -> send(to, {:owner_heard, p})
        _ -> :ok
      end

      relay(to)
    end

    defp rows do
      Enum.map(~w(messages reactions aside_tags), fn t ->
        [[n]] = Repo.query!("SELECT count(*) FROM #{t}", []).rows
        n
      end)
    end

    test "relayed to the thread's others with the server's name, never to the sender, never stored" do
      owner = named("owner", unique("Alex"))
      member = named("member", unique("Kim"))
      thread = WStore.create_thread("Typing", owner.id)
      stored = rows()

      sender = enter(member.id, thread_topic(thread.id))
      Process.unlink(sender.channel_pid)

      # A receiver: a socket of the owner's whose pushes go to a process of
      # their own, which tells this one what it heard.
      me = self()

      owner_transport = spawn_link(fn -> relay(me) end)

      {:ok, _, _} =
        user_socket(owner.id)
        |> Map.put(:transport_pid, owner_transport)
        |> Phoenix.ChannelTest.join(AvelineWeb.WorkspaceChannel, thread_topic(thread.id))

      Phoenix.ChannelTest.push(sender, "typing", %{
        "name" => "Someone Else",
        "user_id" => owner.id
      })

      assert_receive {:owner_heard, payload}, 2000
      assert payload == %{"user_id" => member.id, "name" => member.name, "typing" => true}

      # The sender's own channel never hears itself.
      refute_receive %Phoenix.Socket.Message{event: "typing"}, 200
      assert rows() == stored
    end

    test "a second within 0.4 s is dropped; the lobby relays nothing; a revoked account's socket stops" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = WStore.create_thread("Flood", owner.id)

      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(thread.id))
      sender = enter(member.id, thread_topic(thread.id))
      Process.unlink(sender.channel_pid)

      Phoenix.ChannelTest.push(sender, "typing", %{})
      assert_receive %Phoenix.Socket.Broadcast{event: "typing"}, 1000

      for _ <- 1..5, do: Phoenix.ChannelTest.push(sender, "typing", %{})
      refute_receive %Phoenix.Socket.Broadcast{event: "typing", payload: %{"typing" => true}}, 300

      lobby = enter(member.id, lobby_topic())
      Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
      Phoenix.ChannelTest.push(lobby, "typing", %{})
      refute_receive %Phoenix.Socket.Broadcast{event: "typing", topic: "w:" <> _}, 200

      # A socket that has not typed yet, its account's role taken behind
      # its back (no role-change message): the rule is asked again first.
      fresh = enter(member.id, thread_topic(thread.id))
      Process.unlink(fresh.channel_pid)
      ref = Process.monitor(fresh.channel_pid)
      revoke(member.name)
      Phoenix.ChannelTest.push(fresh, "typing", %{})
      assert_receive {:DOWN, ^ref, :process, _, _}, 2000
      refute_received %Phoenix.Socket.Broadcast{event: "typing", payload: %{"typing" => true}}
    end

    test "an account's typing over all its sockets is capped a minute" do
      owner = named("owner", unique("Own"))
      thread = WStore.create_thread("Cap", owner.id)
      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(thread.id))

      # Many sockets of one account, each sending once: past the minute's
      # budget, dropped.
      heard =
        Enum.reduce(1..(AvelineWeb.WorkspaceChannel.typing_per_minute() + 5), 0, fn _, n ->
          s = enter(owner.id, thread_topic(thread.id))
          Phoenix.ChannelTest.push(s, "typing", %{})

          receive do
            %Phoenix.Socket.Broadcast{event: "typing", payload: %{"typing" => true}} -> n + 1
          after
            100 -> n
          end
        end)

      assert heard == AvelineWeb.WorkspaceChannel.typing_per_minute()
    end

    test "leaving right after typing says it stopped" do
      owner = named("owner", unique("Own"))
      member = named("member", unique("Mem"))
      thread = WStore.create_thread("Leave", owner.id)
      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(thread.id))

      sender = enter(member.id, thread_topic(thread.id))
      Process.unlink(sender.channel_pid)
      Phoenix.ChannelTest.push(sender, "typing", %{})

      assert_receive %Phoenix.Socket.Broadcast{event: "typing", payload: %{"typing" => true}},
                     1000

      leave(sender)

      assert_receive %Phoenix.Socket.Broadcast{
                       event: "typing",
                       payload: %{"typing" => false, "user_id" => id}
                     },
                     1000

      assert id == member.id
    end
  end
end
