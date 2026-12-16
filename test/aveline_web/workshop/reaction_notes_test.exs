defmodule AvelineWeb.Workshop.ReactionNotesTest do
  @moduledoc """
  Reaction notes (docs/workshop.md, "The bell"): a person who reacts to
  another person's text rings the author's bell, live, one entry per
  thread (the newest of the agent's news, a tag note and a reaction note);
  never for your own message, the agent's or a card; read like any entry;
  a reaction taken back takes its note with it. Never an unread count,
  never the list's order, never the agent's.

  Ported from the Workshop's `Workshop.Web.ReactionNotesTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  import Phoenix.ChannelTest, except: [push: 3]

  defp l_thread(user, text) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads", %{"text" => text})
    |> json_response(200)
  end

  defp say(user, thread_id, text) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads/#{thread_id}/messages", %{"text" => text})
    |> json_response(200)
    |> Map.fetch!("message")
  end

  defp react(user, message_id, reaction \\ "up") do
    user
    |> signed_in()
    |> post("/papi/workshop/messages/#{message_id}/react", %{"reaction" => reaction})
    |> json_response(200)
  end

  # The tests' rows share one transaction, so `now()` is one moment: a
  # message that should be newer than a reaction is given the clock's.
  defp later(message_id) do
    Repo.query!(
      "UPDATE messages SET inserted_at = (clock_timestamp() AT TIME ZONE 'UTC') WHERE id = $1",
      [message_id]
    )
  end

  defp bell(user), do: user |> signed_in() |> get("/papi/workshop/bell") |> json_response(200)

  defp entry(user, thread_id),
    do: Enum.find(bell(user)["items"], &(&1["subject"] == Integer.to_string(thread_id)))

  # The reader opens the thread: their mark at its newest message.
  defp read(user, thread_id) do
    [[newest]] =
      Repo.query!("SELECT max(id) FROM messages WHERE thread_id = $1", [thread_id]).rows

    user
    |> signed_in()
    |> post("/papi/workshop/threads/#{thread_id}/read", %{"message_id" => newest})
    |> json_response(200)
  end

  test "a reaction to your text rings your bell, naming who, and opens the thread" do
    owner = account("owner")
    member = account("member")
    made = l_thread(owner, "My words")
    id = made["thread"]["id"]
    read(owner, id)
    before = bell(owner)["unread"]

    react(member, made["message"]["id"], "fire")

    item = entry(owner, id)
    assert item["line"] == "#{member.name} reacted \u{1F525} to your message"
    assert item["excerpt"] == "\u{1F525} My words"
    assert item["note"] == true
    assert item["by"] == %{"id" => member.id, "name" => member.name}
    assert item["unread"] == true
    assert item["path"] == "#{page_base()}/t/#{id}"
    assert bell(owner)["unread"] == before + 1

    # Not a message: no unread count in the list, the order unmoved, and
    # nothing for the reactor's own bell.
    line = owner |> signed_in() |> get("/papi/workshop") |> json_response(200)
    row = Enum.find(line["threads"], &(&1["id"] == id))
    assert row["unread"] == 0
    assert row["last_message_ms"] == made["thread"]["last_message_ms"]
    assert entry(member, id) == nil
  end

  test "two people since you looked: one entry, the newest name and the others counted" do
    owner = account("owner")
    a = account("member")
    b = account("member")
    made = l_thread(owner, "One")
    id = made["thread"]["id"]
    second = say(owner, id, "Two")
    read(owner, id)

    react(a, made["message"]["id"])
    react(b, second["id"], "heart")

    assert entry(owner, id)["line"] == "#{b.name} and 1 other reacted to your messages"
    assert Enum.count(bell(owner)["items"], &(&1["subject"] == Integer.to_string(id))) == 1

    # Read: the entry stays as history, quiet; a later reaction rings anew.
    read(owner, id)
    assert entry(owner, id)["unread"] == false
    react(a, second["id"], "eyes")
    assert entry(owner, id)["unread"] == true
    assert entry(owner, id)["line"] == "#{a.name} reacted \u{1F440} to your message"
  end

  test "nobody is told: your own reaction, the agent's words, a card" do
    owner = account("owner")
    member = account("member")
    made = l_thread(owner, "Mine")
    id = made["thread"]["id"]
    read(owner, id)
    react(owner, made["message"]["id"])
    assert entry(owner, id) == nil

    agent_said =
      agent()
      |> post("/papi/workshop/agent/messages", %{"title" => "Agent's", "text" => "hello"})
      |> json_response(200)

    react(member, agent_said["message"]["id"])

    card =
      agent()
      |> post("/papi/workshop/agent/approvals", %{
        "thread_id" => agent_said["thread"]["id"],
        "title" => "Ship",
        "body" => "b",
        "ref" => "rn-#{System.unique_integer([:positive])}"
      })
      |> json_response(200)

    react(member, card["message"]["id"])
    item = entry(owner, agent_said["thread"]["id"])
    refute item["line"] =~ "reacted"
  end

  test "the newest of the agent's news, a tag note and a reaction note is the entry" do
    owner = account("owner")
    member = account("member")
    made = l_thread(owner, "Mixed")
    id = made["thread"]["id"]
    read(owner, id)

    react(member, made["message"]["id"])
    assert entry(owner, id)["line"] =~ "reacted"

    note = say(member, id, "@#{owner.name} look\nat this")
    later(note["id"])
    assert entry(owner, id)["line"] == "#{member.name} left you a note"
    assert entry(owner, id)["excerpt"] == "#{member.name}: @#{owner.name} look"

    news =
      agent()
      |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => "news"})
      |> json_response(200)

    later(news["message"]["id"])
    assert entry(owner, id)["line"] == "The agent wrote"
    assert entry(owner, id)["excerpt"] == "news"

    react(member, made["message"]["id"], "heart")
    assert entry(owner, id)["line"] =~ "reacted"
  end

  test "taken back while unread: the note goes with it; the bell's mark reads it" do
    owner = account("owner")
    member = account("member")
    made = l_thread(owner, "Undo")
    id = made["thread"]["id"]
    read(owner, id)
    react(member, made["message"]["id"])
    assert entry(owner, id)["unread"]
    react(member, made["message"]["id"])
    assert entry(owner, id) == nil

    react(member, made["message"]["id"], "laugh")
    item = entry(owner, id)

    owner
    |> signed_in()
    |> post("/papi/workshop/bell/read", %{
      "items" => [%{"subject" => item["subject"], "at_ms" => item["latest_ms"]}]
    })
    |> json_response(200)

    assert entry(owner, id)["unread"] == false
  end

  test "live: the author's lobby hears it wherever they are; the reactor's does not" do
    owner = account("owner")
    member = account("member")
    made = l_thread(owner, "Live")
    id = made["thread"]["id"]

    {:ok, _, _} =
      user_socket(owner.id)
      |> subscribe_and_join(AvelineWeb.WorkspaceChannel, lobby_topic())

    react(member, made["message"]["id"])
    assert_push "note", %{"thread_ids" => [^id]}, 1000

    react(owner, made["message"]["id"], "eyes")
    refute_push "note", _, 200
  end

  test "the agent never reads any of it" do
    owner = account("owner")
    member = account("member")
    cursor = WStore.latest_id()
    made = l_thread(owner, "For the agent")
    react(member, made["message"]["id"])

    inbox =
      agent() |> get("/papi/workshop/agent/inbox?after=#{cursor}&wait=0") |> json_response(200)

    refute Jason.encode!(inbox) =~ "react"
    assert Enum.map(inbox["messages"], & &1["text"]) == ["For the agent"]
  end

  test "a card's entry carries its title; an agent's text its first line, at most the preview's length" do
    owner = account("owner")

    made =
      agent()
      |> post("/papi/workshop/agent/messages", %{
        "title" => "Excerpts",
        "text" => "\n  First line here.  \nSecond line."
      })
      |> json_response(200)

    id = made["thread"]["id"]
    assert entry(owner, id)["excerpt"] == "First line here."

    agent()
    |> post("/papi/workshop/agent/approvals", %{
      "thread_id" => id,
      "title" => "Ship the rows",
      "body" => "b",
      "ref" => "ex-#{System.unique_integer([:positive])}"
    })
    |> json_response(200)

    assert entry(owner, id)["excerpt"] == "Ship the rows"

    long = String.duplicate("x", 500)
    agent() |> post("/papi/workshop/agent/messages", %{"thread_id" => id, "text" => long})
    assert String.length(entry(owner, id)["excerpt"]) == Aveline.Chat.Wire.preview_chars()
  end
end
