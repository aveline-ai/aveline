defmodule AvelineWeb.Chat.DocsSequenceTest do
  @moduledoc """
  Docs through the doors in one workspace: the orientation seeded on
  first read, a doc made and edited with a why (who and role recorded),
  its history, a tag, a view and its board, questions and a search with
  snippets, a reference from a message and the quiet line in its thread,
  and where the doc is mentioned.
  """
  use AvelineWeb.ChatCase, async: false

  test "a doc's life, with who wrote every version" do
    owner = account("ann")
    ws = workspace(owner)
    key = deployer(ws)

    %{"docs" => [orientation]} = person_get(ws, owner, "/docs") |> ok!()
    assert orientation["orientation"] and orientation["by"]["kind"] == "library"
    assert person_get(ws, owner, "/docs/orientation") |> ok!() |> get_in(["doc", "body"]) =~ "Chat"

    %{"tag" => _} =
      person_post(ws, owner, "/doc-tags", %{"slug" => "status:todo", "description" => "To do"}) |> ok!()

    %{"doc" => doc} =
      person_post(ws, owner, "/docs", %{
        "title" => "Deploy runbook",
        "body" => "## Steps\n\nRun the gate, then deploy the tip.",
        "tags" => ["status:todo"],
        "questions" => ["How do we deploy?"],
        "why" => "We keep forgetting the steps."
      })
      |> ok!()

    assert doc["slug"] == "deploy-runbook"
    assert doc["by"]["kind"] == "user" and doc["by"]["role_at_write"] == "owner" and doc["by"]["id"] == owner.id

    %{"doc" => v2} =
      agent_post(ws, key, "/docs/deploy-runbook/edit", %{
        "base" => 1,
        "why" => "The gate has a name.",
        "edits" => [%{"replace" => "the gate", "with" => "bin/gate"}]
      })
      |> ok!()

    assert v2["version"] == 2 and v2["by"]["kind"] == "deployer" and is_integer(v2["by"]["agent_key_id"])

    %{"versions" => versions} = person_get(ws, owner, "/docs/deploy-runbook/history") |> ok!()

    assert Enum.map(versions, &{&1["version"], &1["why"], &1["by"]["kind"]}) ==
             [{2, "The gate has a name.", "deployer"}, {1, "We keep forgetting the steps.", "user"}]

    %{"view" => view} =
      person_post(ws, owner, "/doc-views", %{"name" => "Work", "group_by" => "status", "layout" => "board"}) |> ok!()

    %{"columns" => columns} = person_get(ws, owner, "/docs-board?view=#{view["slug"]}") |> ok!()
    assert [%{"tag" => "status:todo", "count" => 1}, %{"tag" => "none"}] = columns

    %{"docs" => [found], "matched" => "all"} = person_get(ws, owner, "/docs?q=deploy+tip") |> ok!()
    assert found["slug"] == "deploy-runbook"
    assert [%{"heading" => "Steps"} | _] = found["snippets"]

    %{"questions" => [%{"question" => "How do we deploy?"}]} =
      person_get(ws, owner, "/doc-questions?q=deploy") |> ok!()

    tid = thread(ws, key)

    %{"message" => %{"id" => _}} =
      agent_post(ws, key, "/messages", %{"thread_id" => tid, "text" => "See #doc:deploy-runbook."}) |> ok!()

    agent_post(ws, key, "/docs/deploy-runbook/questions", %{
      "add" => "Who may deploy?",
      "why" => "Asked in the thread.",
      "thread" => tid
    })
    |> ok!()

    %{"messages" => messages, "doc_events" => [event]} = person_get(ws, owner, "/threads/#{tid}") |> ok!()
    assert List.last(messages)["links"] == [%{"kind" => "doc", "key" => "deploy-runbook", "title" => "Deploy runbook"}]
    assert event["doc"]["slug"] == "deploy-runbook" and event["by"]["kind"] == "deployer"

    %{"doc" => read} = person_get(ws, owner, "/docs/deploy-runbook") |> ok!()
    assert [%{"kind" => "thread", "id" => ^tid}] = read["mentions"]
  end
end
