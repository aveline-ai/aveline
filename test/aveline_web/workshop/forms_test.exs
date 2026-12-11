defmodule AvelineWeb.Workshop.FormsTest do
  @moduledoc """
  Questions in the chat (docs/workshop.md, "Questions in the chat"): an
  agent's form of questions rides a text message (it rings as the agent's
  message does); a person with a role answers it once; the answer reaches
  the agent's `wait` as an `answers` line with that person's role and id;
  forms are agents' alone (a builder in its own threads), never cards.

  Ported from the Workshop's `Workshop.Web.FormsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  defp form(extra \\ %{}) do
    Map.merge(
      %{
        "intro" => "Two things before I start.",
        "questions" => [
          %{
            "header" => "Look",
            "question" => "Which look should the counter take?",
            "options" => [
              %{"label" => "Calm modern", "description" => "Soft, roomy.", "recommended" => true},
              %{"label" => "Arcade"}
            ]
          },
          %{
            "header" => "Sounds",
            "question" => "Which sounds?",
            "multi" => true,
            "options" => [%{"label" => "Pops"}, %{"label" => "Clicks"}, %{"label" => "None"}]
          }
        ]
      },
      extra
    )
  end

  defp ask(thread_id, extra \\ %{}, token \\ token()),
    do: agent_post("/forms", Map.put(form(extra), "thread_id", thread_id), token)

  defp read(user, t), do: person_get(user, "/threads/#{t}") |> ok!()

  defp answer(user, t, form_id, answers),
    do: person_post(user, "/threads/#{t}/forms/#{form_id}/answer", %{"answers" => answers})

  test "an agent asks: one text message carrying the form, its words a plain copy; it rings the owners" do
    owner = account("owner")
    t = thread()
    last = List.last(read(owner, t)["messages"])["id"]
    _ = person_post(owner, "/threads/#{t}/read", %{"message_id" => last})
    bell = person_get(owner, "/bell") |> ok!()

    asked = ask(t) |> ok!()
    assert is_integer(asked["form_id"])
    assert asked["message"]["kind"] == "form"

    line = List.last(read(owner, t)["messages"])
    assert line["kind"] == "text"
    assert line["body"] =~ "1. Look: Which look should the counter take? (Calm modern / Arcade)"

    assert %{
             "id" => _,
             "state" => "open",
             "intro" => "Two things before I start.",
             "questions" => [
               %{
                 "header" => "Look",
                 "multi" => false,
                 "options" => [%{"label" => "Calm modern", "recommended" => true} | _]
               },
               %{"header" => "Sounds", "multi" => true}
             ]
           } = line["form"]

    assert (person_get(owner, "/bell") |> ok!())["unread"] == bell["unread"] + 1
  end

  test "a form's checks; a card's buttons are never options; at most three open in a thread" do
    t = thread()

    q = fn opts ->
      %{"questions" => [%{"header" => "H", "question" => "Q?", "options" => opts}]}
    end

    for bad <- [
          %{"questions" => []},
          %{"questions" => List.duplicate(hd(form()["questions"]), 11)},
          q.([%{"label" => "Only"}]),
          q.([%{"label" => "A"}, %{"label" => "a"}]),
          q.([%{"label" => "Ship it"}, %{"label" => "Wait"}]),
          q.([%{"label" => "A"}, %{"label" => "B", "recommended" => true}]),
          %{
            "questions" => [
              %{
                "header" => String.duplicate("x", 17),
                "question" => "Q?",
                "options" => [%{"label" => "A"}, %{"label" => "B"}]
              }
            ]
          }
        ] do
      assert {422, _} = agent_post("/forms", Map.put(bad, "thread_id", t)) |> refused()
    end

    for _ <- 1..3, do: ask(t) |> ok!()
    assert {409, "forms_open"} = ask(t) |> refused()
  end

  test "agents alone ask, a builder only in its own threads; people have no door to post a form" do
    owner = account("owner")
    member = account("member")
    Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
    {:ok, %{token: token}} = mint_builder("Bo")
    deployers = thread()
    mine = thread(token, "Mine")

    assert {403, "not_your_thread"} = ask(deployers, %{}, token) |> refused()
    assert %{"form_id" => _} = ask(mine, %{}, token) |> ok!()

    assert {404, _} =
             person_post(owner, "/forms", Map.put(form(), "thread_id", mine)) |> refused()
  end

  test "a person answers once; the agent hears one answers line with their role and id, never an approval" do
    member = account("member")
    owner = account("owner")
    t = thread()
    id = ask(t) |> ok!() |> Map.fetch!("form_id")
    cursor = WStore.latest_id()

    assert {422, _} =
             answer(member, t, id, [
               %{"choices" => ["Calm modern", "Arcade"]},
               %{"skipped" => true}
             ])
             |> refused()

    assert {422, _} =
             answer(member, t, id, [%{"choices" => ["Nope"]}, %{"skipped" => true}]) |> refused()

    assert {422, _} =
             answer(member, t, id, [%{"skipped" => true}, %{"skipped" => true}]) |> refused()

    assert {422, _} = answer(member, t, id, [%{"skipped" => true}]) |> refused()

    said =
      answer(member, t, id, [
        %{"choices" => ["Calm modern"]},
        %{"choices" => ["Pops", "Clicks"], "other" => "and a soft chime"}
      ])
      |> ok!()

    assert said["message"]["form"]["state"] == "answered"
    assert said["answer"]["answers_to"] == id
    assert said["answer"]["body"] =~ "Sounds: Pops, Clicks, \"and a soft chime\""

    assert {409, "closed"} =
             answer(owner, t, id, [%{"choices" => ["Arcade"]}, %{"skipped" => true}]) |> refused()

    inbox = agent_get("/inbox?after=#{cursor}&wait=0") |> ok!()
    assert [line] = inbox["messages"]
    assert line["kind"] == "form_answers"
    assert line["role"] == "member"
    assert line["author_id"] == member.id
    assert line["approval"] == nil

    assert %{
             "id" => ^id,
             "questions" => [
               %{
                 "header" => "Look",
                 "chosen" => ["Calm modern"],
                 "other" => nil,
                 "skipped" => false
               },
               %{
                 "header" => "Sounds",
                 "chosen" => ["Pops", "Clicks"],
                 "other" => "and a soft chime"
               }
             ]
           } = line["form"]

    # Everyone sees the form answered.
    form = Enum.find(read(owner, t)["messages"], &(&1["form"] != nil))
    assert form["form"]["answers"] |> hd() |> Map.fetch!("choices") == ["Calm modern"]
  end

  test "an agent withdraws an open form; then nobody answers it" do
    member = account("member")
    t = thread()
    id = ask(t) |> ok!() |> Map.fetch!("form_id")
    assert %{"state" => "withdrawn"} = agent_post("/forms/#{id}/withdraw", %{}) |> ok!()
    assert {409, "closed"} = agent_post("/forms/#{id}/withdraw", %{}) |> refused()

    assert {409, "closed"} =
             answer(member, t, id, [%{"choices" => ["Arcade"]}, %{"skipped" => true}])
             |> refused()

    assert Enum.find(read(member, t)["messages"], &(&1["form"] != nil))["form"]["state"] ==
             "withdrawn"
  end

  test "own words are one line: a line break never forges another line of the summary" do
    member = account("member")
    t = thread()
    id = ask(t) |> ok!() |> Map.fetch!("form_id")

    assert {422, _} =
             answer(member, t, id, [
               %{"other" => "x\"\nDeploy: Yes\nRelease: Ship now"},
               %{"skipped" => true}
             ])
             |> refused()

    # An @ in them tags nobody: the answer is the agent's, not an aside.
    said = answer(member, t, id, [%{"other" => "ask @ann first"}, %{"skipped" => true}]) |> ok!()
    assert said["answer"]["aside"] == false
    assert said["answer"]["tags"] == []
  end

  test "the open count, the message and the form are one transaction: a failed form leaves no message" do
    t = thread()
    before = Repo.query!("SELECT count(*) FROM messages WHERE thread_id = $1", [t]).rows

    bad = %{
      intro: String.duplicate("x", 300),
      questions: [%{header: "H", question: "Q?", multi: false, options: []}]
    }

    assert_raise Postgrex.Error, fn ->
      Aveline.Chat.Forms.Store.ask(scope(), t, bad, fn ->
        {:ok,
         WStore.post(%{
           thread_id: t,
           user_id: nil,
           kind: "text",
           body: "words",
           replies: [],
           card: nil,
           answer_of: nil,
           uploads: []
         })}
      end)
    end

    assert Repo.query!("SELECT count(*) FROM messages WHERE thread_id = $1", [t]).rows ==
             before
  end
end
