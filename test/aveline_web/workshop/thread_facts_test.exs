defmodule AvelineWeb.Workshop.ThreadFactsTest do
  @moduledoc """
  A list row's facts (docs/workshop.md, "The list"): on people's list each
  thread carries how many texts and cards it holds (asides included; never
  a status line, an answer or a reaction), how many releases name it, and
  the people who have written in it, first to write first, with their
  names now. The agent's list carries none of it.

  Ported from the Workshop's `Workshop.Web.ThreadFactsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  defp say(user, thread_id, text) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads/#{thread_id}/messages", %{"text" => text})
    |> json_response(200)
    |> Map.fetch!("message")
  end

  defp row(user, thread_id, query \\ "") do
    user
    |> signed_in()
    |> get("/papi/workshop" <> query)
    |> json_response(200)
    |> Map.fetch!("threads")
    |> Enum.find(&(&1["id"] == thread_id))
  end

  defp release(version, thread_ids) do
    agent()
    |> post("/papi/workshop/agent/releases", %{
      "version" => version,
      "sha" => String.duplicate("ab", 20),
      "text" => "Shipped.",
      "thread_ids" => thread_ids
    })
    |> json_response(200)
  end

  test "counts texts and cards, people in the order they first wrote, releases naming it" do
    owner = account("owner")
    member = account("member")

    started =
      agent()
      |> post("/papi/workshop/agent/messages", %{"title" => "Facts", "text" => "Hello"})
      |> json_response(200)

    id = started["thread"]["id"]
    say(member, id, "first from the member")
    say(owner, id, "then the owner")
    say(member, id, "the member again")
    # An aside is people's: it counts, and its author takes part.
    say(owner, id, "@#{member.name} between us")

    agent()
    |> put("/papi/workshop/agent/status", %{
      "thread_id" => id,
      "state" => "building",
      "text" => "x"
    })
    |> json_response(200)

    card =
      agent()
      |> post("/papi/workshop/agent/approvals", %{
        "thread_id" => id,
        "title" => "Ship",
        "body" => "b",
        "ref" => "facts-#{System.unique_integer([:positive])}"
      })
      |> json_response(200)

    owner
    |> signed_in()
    |> post("/papi/workshop/messages/#{card["message"]["id"]}/answer", %{"answer" => "approve"})
    |> json_response(200)

    # A reaction is no message.
    owner
    |> signed_in()
    |> post("/papi/workshop/messages/#{started["message"]["id"]}/react", %{"reaction" => "up"})
    |> json_response(200)

    other = agent() |> post("/papi/workshop/agent/messages", %{"title" => "Other", "text" => "x"})
    other = json_response(other, 200)["thread"]["id"]

    n = System.unique_integer([:positive])
    release("v#{n}", [id, other])
    release("v#{n + 1}", [id])

    line = row(owner, id)

    # The agent's hello, three texts, the aside and the card: six.
    assert line["messages"] == 6
    assert line["releases"] == 2

    assert line["participants"] == [
             %{"id" => member.id, "name" => member.name},
             %{"id" => owner.id, "name" => owner.name}
           ]

    assert row(member, other)["releases"] == 1
    assert row(member, other)["participants"] == []
    assert row(member, other)["messages"] == 1

    # A rename shows on the next read.
    Repo.query!("UPDATE users SET username = $2 WHERE id = $1::text::uuid", [
      member.id,
      "renamed#{n}"
    ])

    assert hd(row(owner, id)["participants"])["name"] == "renamed#{n}"
  end

  test "an archived thread carries its facts where archived threads are listed" do
    owner = account("owner")

    made =
      owner
      |> signed_in()
      |> post("/papi/workshop/threads", %{"text" => "To archive"})
      |> json_response(200)

    id = made["thread"]["id"]
    say(owner, id, "and more")
    owner |> signed_in() |> post("/papi/workshop/threads/#{id}/archive", %{})

    for query <- ["?archived=all", "?archived=1"] do
      line = row(owner, id, query)
      assert line["messages"] == 2
      assert line["releases"] == 0
      assert line["participants"] == [%{"id" => owner.id, "name" => owner.name}]
    end
  end

  test "the agent's list carries none of it" do
    owner = account("owner")

    made =
      owner
      |> signed_in()
      |> post("/papi/workshop/threads", %{"text" => "For the agent"})
      |> json_response(200)

    threads = agent() |> get("/papi/workshop/agent/threads") |> json_response(200)
    line = Enum.find(threads["threads"], &(&1["id"] == made["thread"]["id"]))
    refute Map.has_key?(line, "messages")
    refute Map.has_key?(line, "releases")
    refute Map.has_key?(line, "participants")
  end
end
