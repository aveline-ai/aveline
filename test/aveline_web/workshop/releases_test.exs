defmodule AvelineWeb.Workshop.ReleasesTest do
  @moduledoc """
  The Workshop's releases over HTTP (docs/workshop.md, "Releases"): only
  the agent writes one, its token asked before the body is read; a
  role-holder's session cannot write one; for anyone without a role the
  page's door is the unknown answer; the list is newest first with its
  thread chips; a second write of a version replaces the words; what is
  live is the newest entry beside this node's build.

  Ported from the Workshop's `Workshop.Web.ReleasesTest` onto one workspace
  (`AvelineWeb.WorkshopCase`). Changed: what is live is the newest entry (v2 runs no workspace's build, so no `WORKSHOP_BUILD_SHA`).
  """
  use AvelineWeb.WorkshopCase, async: false

  @sha String.duplicate("a1", 20)
  @other String.duplicate("b2", 20)

  setup do
    previous = System.get_env("WORKSHOP_BUILD_SHA")
    System.delete_env("WORKSHOP_BUILD_SHA")

    on_exit(fn ->
      if previous,
        do: System.put_env("WORKSHOP_BUILD_SHA", previous),
        else: System.delete_env("WORKSHOP_BUILD_SHA")
    end)

    :ok
  end

  defp release(fields) do
    agent()
    |> post(
      "/papi/workshop/agent/releases",
      Map.merge(%{"version" => "v553", "sha" => @sha, "text" => "Point numbers."}, fields)
    )
  end

  defp count do
    [[n]] = Repo.query!("SELECT count(*) FROM releases", []).rows
    n
  end

  test "the agent writes one; a second write of the version replaces its words" do
    user = account("owner")
    thread = WStore.create_thread("Point numbers", user.id)

    first =
      release(%{"thread_ids" => [thread.id], "shipped_at" => "2026-11-28T07:40:00-05:00"})
      |> json_response(200)

    assert first["release"]["version"] == "v553"
    assert first["release"]["threads"] == [%{"id" => thread.id, "title" => "Point numbers"}]
    assert first["release"]["shipped_at_ms"] == 1_795_869_600_000

    again = release(%{"text" => "Point numbers, corrected."}) |> json_response(200)
    assert again["release"]["id"] == first["release"]["id"]
    assert again["release"]["body"] == "Point numbers, corrected."
    assert again["release"]["threads"] == []
    assert count() == 1
  end

  test "a bad version, sha, empty or long text, or a thread that is not there is a 422" do
    for fields <- [
          %{"version" => "553"},
          %{"version" => "v55a"},
          %{"sha" => "abc123"},
          %{"sha" => String.duplicate("g", 40)},
          %{"text" => "   "},
          %{"text" => String.duplicate("x", 2001)},
          %{"thread_ids" => [999_999_999]},
          %{"thread_ids" => [4_611_686_018_427_387_905]},
          %{"thread_ids" => [99_999_999_999_999_999_999_999]},
          %{"text" => String.duplicate("👨‍👩‍👧‍👦", 400)},
          %{"shipped_at" => "yesterday"}
        ] do
      assert release(fields) |> response(422), inspect(fields)
    end

    assert count() == 0
  end

  test "no token, a wrong one, or a role-holder's session is the unknown answer, before the body is read" do
    owner = signed_in(account("owner"))
    path = "/papi/workshop/agent/releases"

    garbage = fn conn ->
      conn |> put_req_header("content-type", "application/json") |> post(path, "{not json")
    end

    assert {:unknown, 404} == unknown_answer(fn -> garbage.(guest()) end)
    assert {:unknown, 404} == unknown_answer(fn -> garbage.(agent(guest(), "x" <> token())) end)
    assert garbage.(agent()) |> response(400)

    good = %{"version" => "v9", "sha" => @sha, "text" => "x"}
    assert {:unknown, 404} == unknown_answer(fn -> owner |> post(path, good) end)
    assert {:unknown, 404} == unknown_answer(fn -> owner |> recycle() |> get(path) end)
    # No people's door writes one either.
    assert {:unknown, 404} ==
             unknown_answer(fn -> owner |> recycle() |> post("/papi/workshop/releases", good) end)

    assert count() == 0
  end

  test "a role-holder reads them newest first with what is live; anyone else gets the unknown answer" do
    member = signed_in(account("member"))
    nobody = signed_in(account(nil))

    for v <- 548..553 do
      sha = if v == 553, do: @sha, else: @other

      assert release(%{"version" => "v#{v}", "sha" => sha, "text" => "Entry #{v}."})
             |> response(200)
    end

    page = member |> get("/papi/workshop/releases") |> json_response(200)
    assert Enum.map(page["releases"], & &1["version"]) == ~w(v553 v552 v551 v550 v549 v548)
    assert page["more"] == nil
    assert page["live"]["version"] == "v553"
    # v2: the instance runs no workspace's build, so the newest entry is
    # what is live (the Workshop compared the host's WORKSHOP_BUILD_SHA).
    assert page["live"]["build_sha"] == @sha
    assert page["live"]["matches"] == true
    assert page["live"]["unrecorded"] == false
    assert [%{"live" => true} | rest] = page["releases"]
    refute Enum.any?(rest, & &1["live"])

    assert agent()
           |> get("/papi/workshop/agent/releases")
           |> json_response(200)
           |> Map.get("live")

    assert {:unknown, 404} == unknown_answer(fn -> nobody |> get("/papi/workshop/releases") end)
    assert {:unknown, 404} == unknown_answer(fn -> guest() |> get("/papi/workshop/releases") end)

    assert {:unknown, 404} ==
             unknown_answer(fn -> nobody |> recycle() |> get("/workshop/releases") end)

    assert member |> recycle() |> get("/workshop/releases") |> response(200)
  end

  test "a page is fifty, and older ones are a cursor away" do
    owner = signed_in(account("owner"))

    for v <- 1..52 do
      WStore.put_release(%{
        version: "v#{v}",
        number: v,
        sha: @sha,
        body: "x",
        thread_ids: [],
        shipped_ms: 1_767_225_600_000 + v
      })
    end

    first = owner |> get("/papi/workshop/releases") |> json_response(200)
    assert length(first["releases"]) == 50
    assert first["more"] == 3
    older = owner |> recycle() |> get("/papi/workshop/releases?before=3") |> json_response(200)
    assert Enum.map(older["releases"], & &1["version"]) == ~w(v2 v1)
    assert older["more"] == nil
    assert older["live"]["version"] == "v52"
  end

  test "a new entry is said on the lobby, so open pages update" do
    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
    assert release(%{}) |> response(200)

    assert_receive %Phoenix.Socket.Broadcast{
      event: "activity",
      payload: %{"kind" => "release", "version" => "v553"}
    }
  end

  describe "a deploy card" do
    defp answer(user, card_id, answer) do
      user
      |> signed_in()
      |> post("/papi/workshop/messages/#{card_id}/answer", %{"answer" => answer})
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

    test "approved it is shipping; a release of its commit makes it live, pushed to its thread" do
      owner = account("owner")
      member = account("member")
      thread = WStore.create_thread("Ship it", owner.id)
      deploy = card(thread.id, "deploy-" <> @sha)
      merge = card(thread.id, "merge-" <> @sha)

      pending = card_on_page(member, thread.id, deploy.id)
      assert pending["deploy"] == true
      assert pending["live_in"] == nil

      approved = answer(owner, deploy.id, "approve")["card"]["card"]
      assert approved["state"] == "approved"
      assert approved["deploy"] == true
      assert approved["live_in"] == nil

      assert answer(owner, merge.id, "approve")["card"]["card"]["deploy"] == false

      # Another commit's release changes nothing.
      assert release(%{"version" => "v552", "sha" => @other}) |> response(200)
      assert card_on_page(member, thread.id, deploy.id)["live_in"] == nil

      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(thread.id))
      assert release(%{"version" => "v553"}) |> response(200)

      assert_receive %Phoenix.Socket.Broadcast{
        event: "card",
        payload: %{"id" => id, "card" => %{"live_in" => "v553", "deploy" => true}}
      }

      assert id == deploy.id
      assert card_on_page(member, thread.id, deploy.id)["live_in"] == "v553"

      # A later release of the same commit (a redeploy) keeps the first.
      assert release(%{"version" => "v554"}) |> response(200)
      assert card_on_page(member, thread.id, deploy.id)["live_in"] == "v553"

      # A card that is not a deploy's is never live, whatever its ref holds.
      merged = card_on_page(member, thread.id, merge.id)
      assert merged["deploy"] == false
      assert merged["live_in"] == nil
    end

    test "only an approved card goes live: a held or waiting one stays as it is" do
      owner = account("owner")
      thread = WStore.create_thread("Held", owner.id)
      held = card(thread.id, "deploy-" <> @sha)
      waiting = card(thread.id, "deploy-" <> @other)
      answer(owner, held.id, "decline")

      Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(thread.id))
      assert release(%{}) |> response(200)
      assert release(%{"version" => "v554", "sha" => @other}) |> response(200)
      refute_received %Phoenix.Socket.Broadcast{event: "card"}

      assert card_on_page(owner, thread.id, held.id)["live_in"] == nil
      assert card_on_page(owner, thread.id, waiting.id)["live_in"] == nil
    end

    test "a deploy ref is deploy- and the full commit id, 40 or 64 lowercase hex" do
      sha256 = String.duplicate("c3", 32)
      assert Aveline.Releases.Rules.deploy_sha("deploy-" <> @sha) == @sha
      assert Aveline.Releases.Rules.deploy_sha("deploy-" <> sha256) == sha256

      for n <- [39, 41, 63, 65, 12, 0] do
        ref = "deploy-" <> String.slice(String.duplicate("ab", 40), 0, n)
        assert Aveline.Releases.Rules.deploy_sha(ref) == nil, "#{n} characters"
      end

      assert Aveline.Releases.Rules.deploy_sha("deploy-" <> String.upcase(@sha)) == nil
      assert Aveline.Releases.Rules.deploy_sha("deploy-" <> String.upcase(sha256)) == nil

      assert Aveline.Releases.Rules.deploy_sha("deploy-" <> String.replace(@sha, "a", "g", global: false)) == nil

      assert Aveline.Releases.Rules.deploy_sha("deploy-v538") == nil
      assert Aveline.Releases.Rules.deploy_sha("merge-" <> @sha) == nil
    end
  end
end
