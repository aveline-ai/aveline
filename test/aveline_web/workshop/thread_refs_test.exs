defmodule AvelineWeb.Workshop.ThreadRefsTest do
  @moduledoc """
  Thread references and thread names (docs/workshop.md, "Thread
  references", "Thread names"): `#12` in a message's words names thread 12;
  people's wire resolves each that exists to its title now; it is never a
  tag, an aside, a note or an unread count elsewhere, and the agent reads
  the words as they were written. A person's name for a thread stands: the
  agent's rename is refused once a person has named it, and is never a
  message.

  Ported from the Workshop's `Workshop.Web.ThreadRefsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.Rules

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

  defp read(user, thread_id),
    do: user |> signed_in() |> get("/papi/workshop/threads/#{thread_id}") |> json_response(200)

  defp rename(user, thread_id, title) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads/#{thread_id}/title", %{"title" => title})
  end

  defp agent_rename(thread_id, title) do
    agent() |> post("/papi/workshop/agent/threads/#{thread_id}/title", %{"title" => title})
  end

  describe "references (Aveline.Chat.Rules.refs/1)" do
    test "# and an id, at the start or after a character that is not a word's" do
      assert Rules.refs("#12") == [12]
      assert Rules.refs("see #12, and #7.") == [12, 7]
      assert Rules.refs("(#3) #3 #4\n#5!") == [3, 4, 5]
      assert Rules.refs("@ann see #9") == [9]
    end

    test "anything else after a # is plain text" do
      assert Rules.refs("a#12 #12b #0 #012 # 12 #x ##") == []
      assert Rules.refs("#" <> String.duplicate("9", 20)) == []
      assert Rules.refs("#4611686018427387905") == []
      assert Rules.refs("#4611686018427387904") == [4_611_686_018_427_387_904]
      assert Rules.refs("color: #fff") == []
    end

    test "each once, at most twenty" do
      many = Enum.map_join(1..30, " ", &"##{&1}")
      assert Rules.refs(many) == Enum.to_list(1..20)
      assert Rules.refs("#2 #2 #1") == [2, 1]
    end
  end

  describe "on people's wire" do
    test "a reference that exists is its id and title now; one that does not is left out" do
      owner = account("owner")
      member = account("member")
      target = new_thread(owner, "Dark mode is too dark", %{"title" => "dark-contrast"})["thread"]
      here = new_thread(member, "Elsewhere")["thread"]["id"]

      said = say(member, here, "like ##{target["id"]} and #999999 but not a##{target["id"]}")
      assert said["refs"] == [%{"id" => target["id"], "title" => "dark-contrast"}]
      assert said["body"] =~ "##{target["id"]}"
      assert said["aside"] == false
      assert said["tags"] == []

      # Renamed: the reference shows the title now; archived: still there.
      rename(owner, target["id"], "dark-mode-contrast") |> json_response(200)
      owner |> signed_in() |> post("/papi/workshop/threads/#{target["id"]}/archive", %{})

      [_, again] = read(owner, here)["messages"]

      assert again["refs"] == [
               %{"id" => target["id"], "title" => "dark-mode-contrast"}
             ]
    end

    test "a reference is not a tag, a note or an unread count elsewhere; with a tag it is still an aside" do
      owner = account("owner")
      member = account("member")
      target = new_thread(member, "Theirs")["thread"]["id"]
      here = new_thread(owner, "Mine")["thread"]["id"]

      member |> signed_in() |> post("/papi/workshop/threads/#{target}/read", %{"message_id" => 0})
      before = member |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)

      say(owner, here, "see ##{target}")
      aside = say(owner, here, "@#{member.name} see ##{target}")
      assert aside["aside"] == true
      assert [%{"id" => ^target}] = aside["refs"]

      # The member's bell rings for the note only, and the referenced
      # thread gained no unread for anyone.
      bell = member |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)
      assert bell["unread"] == before["unread"] + 1

      listed =
        member |> signed_in() |> get("/papi/workshop") |> json_response(200)

      line = Enum.find(listed["threads"], &(&1["id"] == target))
      assert line["unread"] == 0
    end

    test "the agent reads the words as written: #12 in the text, no refs of its own; an aside's never" do
      owner = account("owner")
      member = account("member")
      target = new_thread(owner, "Target")["thread"]["id"]
      here = new_thread(owner, "Here")["thread"]["id"]
      cursor = WStore.latest_id()

      plain = say(owner, here, "look at ##{target}")
      say(owner, here, "@#{member.name} and ##{target} too")

      inbox =
        agent() |> get("/papi/workshop/agent/inbox?after=#{cursor}&wait=0") |> json_response(200)

      assert [line] = inbox["messages"]
      assert line["id"] == plain["id"]
      assert line["text"] == "look at ##{target}"
      refute Map.has_key?(line, "refs")

      thread = agent() |> get("/papi/workshop/agent/threads/#{here}") |> json_response(200)
      assert Enum.map(thread["messages"], & &1["text"]) == ["Here", "look at ##{target}"]
    end
  end

  describe "names" do
    test "the agent names a thread until a person does; a person's name stands" do
      owner = account("owner")

      agent_made =
        agent()
        |> post("/papi/workshop/agent/messages", %{"text" => "Can uploads go faster?"})
        |> json_response(200)

      id = agent_made["thread"]["id"]
      last = agent_made["thread"]["last_message_ms"]
      cursor = WStore.latest_id()

      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(id))
      Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())

      named = agent_rename(id, "upload-retry-button") |> json_response(200)
      assert named["thread"]["title"] == "upload-retry-button"

      assert_receive %Phoenix.Socket.Broadcast{
        event: "thread",
        payload: %{"title" => "upload-retry-button"}
      }

      assert_receive %Phoenix.Socket.Broadcast{
        event: "activity",
        payload: %{"kind" => "thread", "thread_id" => ^id, "title" => "upload-retry-button"}
      }

      # Not a message: nothing new to read anywhere, the activity unmoved.
      assert WStore.latest_id() == cursor
      page = read(owner, id)
      assert page["thread"]["title"] == "upload-retry-button"
      assert page["thread"]["last_message_ms"] == last
      assert length(page["messages"]) == 1

      # A second default is fine; then a person names it, and it stands.
      agent_rename(id, "upload-speed") |> json_response(200)
      rename(owner, id, "Uploads") |> json_response(200)

      refused = agent_rename(id, "something-else")
      assert refused.status == 409

      assert %{"code" => "named", "message" => "A person named this thread."} =
               Jason.decode!(refused.resp_body)["error"]

      assert read(owner, id)["thread"]["title"] == "Uploads"
    end

    test "a title a person typed when making a thread names it; one taken from the words does not" do
      owner = account("owner")
      typed = new_thread(owner, "words", %{"title" => "dark-mode"})["thread"]["id"]
      untyped = new_thread(owner, "The menu is slow today")["thread"]["id"]

      assert agent_rename(typed, "other") |> response(409)
      assert agent_rename(untyped, "slow-menu") |> json_response(200)
      assert read(owner, untyped)["thread"]["title"] == "slow-menu"
    end

    test "a title's rules; nothing there, or a thread of asides only, is 404" do
      owner = account("owner")
      member = account("member")
      id = new_thread(owner, "Plain")["thread"]["id"]

      assert agent_rename(id, "  ") |> response(422)
      assert agent() |> post("/papi/workshop/agent/threads/#{id}/title", %{}) |> response(422)
      long = agent_rename(id, String.duplicate("a", 200)) |> json_response(200)
      assert String.length(long["thread"]["title"]) <= Rules.max_title()
      assert agent_rename(999_999, "x") |> response(404)

      hidden = new_thread(owner, "@#{member.name} psst")["thread"]["id"]
      assert agent_rename(hidden, "x") |> response(404)
      assert read(owner, hidden)["thread"]["title"] == Rules.aside_title()
    end

    test "without the token the door is the unknown answer" do
      owner = account("owner")
      id = new_thread(owner, "Plain")["thread"]["id"]

      assert unknown_answer(fn ->
               guest() |> post("/papi/workshop/agent/threads/#{id}/title", %{"title" => "x"})
             end) == {:unknown, 404}

      assert unknown_answer(fn ->
               owner
               |> signed_in()
               |> post("/papi/workshop/agent/threads/#{id}/title", %{"title" => "x"})
             end) == {:unknown, 404}
    end
  end
end
