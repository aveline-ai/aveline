defmodule AvelineWeb.Workshop.Sha256CommitsTest do
  @moduledoc """
  A host whose git uses SHA-256 has 64-hex commits (docs/workshop.md,
  "Approvals", "Releases"; docs/host.md, "SHA-256 commits (v11)"): its
  deploy and merge cards go through the agent's door with that ref, an
  owner's tap approves them, the facts say so for that ref, a spend uses
  them, a release records the commit and the deploy card reads live in it,
  and the running build's commit is reported. Over 64 characters only
  those two exact shapes are a ref; a release's sha is 40 or 64 hex.

  Ported from the Workshop's `Workshop.Web.Sha256CommitsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). `WORKSHOP_BUILD_SHA` is set as in the Workshop and has no effect here: the newest entry is live.
  """
  use AvelineWeb.WorkshopCase, async: false

  @sha256 String.duplicate("c3", 32)
  @sha String.duplicate("a1", 20)

  setup do
    previous = System.get_env("WORKSHOP_BUILD_SHA")
    System.delete_env("WORKSHOP_BUILD_SHA")

    on_exit(fn ->
      if previous,
        do: System.put_env("WORKSHOP_BUILD_SHA", previous),
        else: System.delete_env("WORKSHOP_BUILD_SHA")
    end)

    owner = account("owner")
    {:ok, owner: owner, thread: WStore.create_thread("Ship it", owner.id)}
  end

  defp post_card(thread_id, ref) do
    agent()
    |> post("/papi/workshop/agent/approvals", %{
      "thread_id" => thread_id,
      "title" => "Ship",
      "body" => "One change.",
      "ref" => ref
    })
  end

  defp facts(id),
    do:
      agent()
      |> get("/papi/workshop/agent/approvals/#{id}")
      |> json_response(200)
      |> Map.fetch!("approval")

  defp approve(owner, id) do
    owner
    |> signed_in()
    |> post("/papi/workshop/messages/#{id}/answer", %{"answer" => "approve"})
    |> json_response(200)
  end

  defp card_on_page(user, thread_id, card_id) do
    user
    |> signed_in()
    |> get("/papi/workshop/threads/#{thread_id}")
    |> json_response(200)
    |> Map.fetch!("messages")
    |> Enum.find(&(&1["id"] == card_id))
    |> Map.fetch!("card")
  end

  defp release(sha, version) do
    agent()
    |> post("/papi/workshop/agent/releases", %{
      "version" => version,
      "sha" => sha,
      "text" => "Shipped."
    })
  end

  test "a deploy card for a 64-hex commit: posted, approved, spent, released, live", c do
    ref = "deploy-" <> @sha256
    assert String.length(ref) == 71

    id = post_card(c.thread.id, ref) |> json_response(200) |> get_in(["message", "id"])
    assert %{"ref" => ^ref, "state" => "pending"} = facts(id)

    approve(c.owner, id)
    assert %{"ref" => ^ref, "state" => "approved", "spent" => false} = facts(id)
    assert card_on_page(c.owner, c.thread.id, id)["deploy"] == true
    assert card_on_page(c.owner, c.thread.id, id)["live_in"] == nil

    assert agent() |> post("/papi/workshop/agent/approvals/#{id}/spend", %{}) |> response(200)
    assert %{"spent" => true} = facts(id)

    # A ref names one card for good, the long ones too.
    assert post_card(c.thread.id, ref) |> response(409)

    released = release(@sha256, "v600") |> json_response(200)
    assert released["release"]["sha"] == @sha256
    assert card_on_page(c.owner, c.thread.id, id)["live_in"] == "v600"

    # The running build's commit, 64 hex, is what is live.
    System.put_env("WORKSHOP_BUILD_SHA", @sha256)
    live = c.owner |> signed_in() |> get("/papi/workshop/releases") |> json_response(200)
    assert live["live"]["build_sha"] == @sha256
    assert live["live"]["matches"] == true
  end

  test "a 64-hex release never marks live a card for its 40-hex prefix", c do
    short = String.slice(@sha256, 0, 40)

    id =
      post_card(c.thread.id, "deploy-" <> short)
      |> json_response(200)
      |> get_in(["message", "id"])

    approve(c.owner, id)

    release(@sha256, "v601") |> json_response(200)
    assert card_on_page(c.owner, c.thread.id, id)["live_in"] == nil

    # Its own commit, recorded, is what marks it.
    release(short, "v602") |> json_response(200)
    assert card_on_page(c.owner, c.thread.id, id)["live_in"] == "v602"
  end

  test "a merge card for a 64-hex head: posted, approved, its facts by that ref", c do
    ref = "merge-" <> @sha256
    id = post_card(c.thread.id, ref) |> json_response(200) |> get_in(["message", "id"])
    approve(c.owner, id)
    assert %{"ref" => ^ref, "state" => "approved", "approved_by_owner" => true} = facts(id)
    assert card_on_page(c.owner, c.thread.id, id)["deploy"] == false
  end

  test "over 64 characters, every other ref is refused at the door, and nothing is posted", c do
    refused = [
      "deploy-" <> @sha256 <> "c",
      "deploy-" <> String.slice(@sha256, 0, 63) <> "zz",
      "merge-" <> @sha256 <> "c",
      "deploy-" <> String.upcase(@sha256),
      "deploy-" <> String.duplicate("g", 64),
      "release-" <> @sha256,
      String.duplicate("a", 65)
    ]

    for ref <- refused do
      conn = post_card(c.thread.id, ref)
      assert %{"error" => %{"message" => message}} = json_response(conn, 422), ref
      assert message =~ "deploy- or merge-"
    end

    [[n]] =
      Repo.query!("SELECT count(*) FROM messages WHERE kind = 'approval'", []).rows

    assert n == 0
  end

  test "a release's sha is 40 or 64 hex, lowercased; anything else is a 422" do
    assert release(String.upcase(@sha256), "v700")
           |> json_response(200)
           |> get_in(["release", "sha"]) ==
             @sha256

    assert release(@sha, "v701") |> response(200)

    for bad <- [
          String.slice(@sha256, 0, 63),
          @sha256 <> "c",
          String.duplicate("g", 64),
          String.slice(@sha256, 0, 50)
        ] do
      assert release(bad, "v702") |> response(422), bad
    end
  end
end
