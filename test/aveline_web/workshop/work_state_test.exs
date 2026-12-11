defmodule AvelineWeb.Workshop.WorkStateTest do
  @moduledoc """
  The agent's work in hand on a thread (docs/workshop.md, "Work in hand"):
  `building` (being done now) expires as every status does; `queued`
  (taken on, held behind other work) does not, until the agent clears it
  or the thread is archived. Both are on people's list and the agent's.

  Ported from the Workshop's `Workshop.Web.WorkStateTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.{Rules, Wire}

  defp status(thread_id, state, text \\ "") do
    agent()
    |> put("/papi/workshop/agent/status", %{
      "thread_id" => thread_id,
      "state" => state,
      "text" => text
    })
  end

  defp row(user, id) do
    user
    |> signed_in()
    |> get("/papi/workshop")
    |> json_response(200)
    |> Map.fetch!("threads")
    |> Enum.find(&(&1["id"] == id))
  end

  defp agent_row(id) do
    agent()
    |> get("/papi/workshop/agent/threads")
    |> json_response(200)
    |> Map.fetch!("threads")
    |> Enum.find(&(&1["id"] == id))
  end

  defp new_thread do
    agent()
    |> post("/papi/workshop/agent/messages", %{"text" => "work"})
    |> json_response(200)
    |> get_in(["thread", "id"])
  end

  test "queued never expires; building does, after fifteen minutes" do
    {:ok, queued} = Rules.check_status("queued", "behind the login work", 1000)
    {:ok, building} = Rules.check_status("building", "the sheet", 1000)
    year = 1000 + 365 * 24 * 3_600_000

    assert Rules.live_status(queued, year) == queued
    assert Rules.live_status(building, 1000 + Rules.status_ttl_ms() - 1) == building
    assert Rules.live_status(building, 1000 + Rules.status_ttl_ms()) == nil

    assert %{"state" => "queued", "expires_at_ms" => nil} =
             queued |> Wire.status_json(year) |> Jason.encode!() |> Jason.decode!()
  end

  test "both on people's list and the agent's; idle clears; archiving clears a queued one" do
    owner = account("owner")
    a = new_thread()
    b = new_thread()

    assert status(a, "queued", "behind the login work") |> json_response(200)
    assert status(b, "building", "the sheet") |> json_response(200)

    assert %{"state" => "queued", "text" => "behind the login work"} = row(owner, a)["status"]
    assert %{"state" => "building", "text" => "the sheet"} = row(owner, b)["status"]
    assert %{"state" => "queued"} = agent_row(a)["status"]
    assert %{"state" => "building"} = agent_row(b)["status"]

    assert status(b, "idle") |> json_response(200)
    assert row(owner, b)["status"] == nil

    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
    owner |> signed_in() |> post("/papi/workshop/threads/#{a}/archive", %{}) |> json_response(200)

    assert_receive %Phoenix.Socket.Broadcast{
      event: "activity",
      payload: %{"kind" => "status", "thread_id" => ^a, "status" => nil}
    }

    line =
      owner
      |> signed_in()
      |> get("/papi/workshop?archived=1")
      |> json_response(200)
      |> Map.fetch!("threads")
      |> Enum.find(&(&1["id"] == a))

    assert line["status"] == nil
  end

  test "an unknown state is refused with the list of them" do
    id = new_thread()
    refused = status(id, "pondering")
    assert refused.status == 422
    assert Jason.decode!(refused.resp_body)["error"]["message"] =~ "queued"
  end
end
