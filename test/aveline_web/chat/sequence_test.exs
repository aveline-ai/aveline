defmodule AvelineWeb.Chat.SequenceTest do
  @moduledoc """
  The whole loop in one workspace, through the doors: a person writes, the
  deployer's inbox hears it, the deployer answers, posts a deploy card,
  the card is pending until an owner taps it, approved, spent once, and a
  release is recorded. Every step's actor is recorded and returned.
  """
  use AvelineWeb.ChatCase, async: false

  test "a person writes, the agent hears, a card is approved, spent once, and released" do
    owner = account("ann")
    ws = workspace(owner)
    key = deployer(ws)

    %{"thread" => %{"id" => tid}, "message" => said} =
      person_post(ws, owner, "/threads", %{"text" => "Please ship the fix"}) |> ok!()

    assert said["author"]["kind"] == "user"
    assert said["author"]["role"] == "owner"

    %{"messages" => [heard], "cursor" => cursor} = agent_get(ws, key, "/inbox?after=0") |> ok!()
    assert heard["text"] == "Please ship the fix"
    assert heard["author"] == "user" and heard["role"] == "owner" and heard["author_id"] == owner.id

    %{"message" => reply} = agent_post(ws, key, "/messages", %{"thread_id" => tid, "text" => "On it."}) |> ok!()
    assert reply["agent"]["kind"] == "deployer"
    assert reply["agent"]["agent_kind"] == "deployer"
    assert is_integer(reply["agent"]["agent_key_id"])

    ref = "deploy-" <> sha(7)
    card_id = card(ws, key, tid, ref)

    facts = fn -> agent_get(ws, key, "/approvals/#{card_id}") |> ok!() |> Map.fetch!("approval") end
    assert Aveline.Cards.Rules.verdict_of_facts(facts.(), card_id, ref) == :pending

    %{"card" => answered} = person_post(ws, owner, "/messages/#{card_id}/answer", %{"answer" => "approve"}) |> ok!()
    assert answered["card"]["state"] == "approved"
    assert answered["card"]["answered_role"] == "owner"
    assert answered["card"]["answered_by_id"] == owner.id

    approved = facts.()
    assert Aveline.Cards.Rules.verdict_of_facts(approved, card_id, ref) == :approved
    assert approved["answered_by"]["role_at_answer"] == "owner"
    assert approved["posted_by"]["kind"] == "deployer"

    %{"messages" => [answer]} = agent_get(ws, key, "/inbox?after=#{cursor}") |> ok!()
    assert answer["kind"] == "answer" and answer["approval"]["approved_by_owner"] == true

    assert %{"approval" => %{"spent" => true}} = agent_post(ws, key, "/approvals/#{card_id}/spend", %{}) |> ok!()
    assert Aveline.Cards.Rules.verdict_of_facts(facts.(), card_id, ref) == :spent

    %{"release" => release} =
      agent_post(ws, key, "/releases", %{
        "version" => "v1",
        "sha" => sha(7),
        "text" => "The fix.",
        "thread_ids" => [tid]
      })
      |> ok!()

    assert release["recorded_by"]["agent_kind"] == "deployer"
    assert release["threads"] == [%{"id" => tid, "title" => "Please ship the fix"}]

    %{"releases" => [listed]} = person_get(ws, owner, "/releases") |> ok!()
    assert listed["version"] == "v1"
  end
end
