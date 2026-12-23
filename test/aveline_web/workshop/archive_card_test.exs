defmodule AvelineWeb.Workshop.ArchiveCardTest do
  @moduledoc """
  The archive card and a thread's record (docs/api.md, "The archive
  card"), at the doors: a person asks ("Archive?"), the agent answers
  ready or not ready (or offers the card unasked), and only a person's
  tap archives the thread and keeps its record. Who may tap what; one
  live card a thread; double taps; a tap on a card the agent changed; ids
  from another thread; what an agent key may and may not do; what an old
  page and an old CLI read; and that nothing of it is ever an approval.
  """
  use AvelineWeb.WorkshopCase, async: false

  alias Aveline.Chat.Archive.Store, as: Archive

  @summary "Moved the bell to the top bar and fixed its stuck badge. Live in v25 and v26."
  @questions ["Where is the bell now?", "Why did the badge stick?"]

  defp read(user, t), do: person_get(user, "/threads/#{t}") |> ok!()
  defp press(user, t), do: person_post(user, "/threads/#{t}/archive-card", %{})

  defp ready(t, token \\ token(), extra \\ %{}),
    do:
      agent_post(
        "/archive-cards",
        Map.merge(%{"thread_id" => t, "summary" => @summary, "questions" => @questions}, extra),
        token
      )

  defp not_ready(t, open \\ ["A card is still pending.", "PR 12 is merged but not live."]),
    do: agent_post("/archive-cards", %{"thread_id" => t, "not_ready" => true, "open" => open})

  defp tap(user, t, card, answer),
    do: person_post(user, "/threads/#{t}/archive-cards/#{card["id"]}/answer", %{"answer" => answer, "at" => card["at"]})

  # The thread's card as people read it now (nil: none drawn).
  defp shown(user, t),
    do: read(user, t)["messages"] |> Enum.map(& &1["archive"]) |> Enum.reject(&is_nil/1) |> List.last()

  defp open_ids(user), do: (person_get(user, "") |> ok!())["threads"] |> Enum.map(& &1["id"])

  defp inbox(cursor, token \\ token()), do: (agent_get("/inbox?after=#{cursor}&wait=0", token) |> ok!())["messages"]

  # A thread a person made (they are its maker).
  defp made_by(user),
    do: person_post(user, "/threads", %{"text" => "Please move the bell."}) |> ok!() |> get_in(["thread", "id"])

  test "the chip is the second for owners and members, and its own action" do
    for role <- ["owner", "member"] do
      user = account(role)
      assert Enum.at(read(user, thread())["shortcuts"], 1) == %{"label" => "Archive?", "action" => "archive"}
    end
  end

  test "a press: the person's message with a checking card; the agent hears its own kind of line; one live card" do
    member = account("member")
    t = thread()
    cursor = WStore.latest_id()

    %{"message" => said} = press(member, t) |> ok!()
    assert said["kind"] == "text"
    assert said["body"] == "Archive?"
    assert said["card"] == nil

    assert %{"state" => "checking", "asked_by" => %{"id" => asker, "name" => name}, "summary" => nil, "open" => []} =
             said["archive"]

    assert asker == member.id
    assert name == member.name
    assert said["archive"]["at"] == said["id"]

    assert [line] = inbox(cursor)
    assert line["kind"] == "archive_request"
    assert line["text"] == "Archive?"
    assert line["author_id"] == member.id
    assert line["role"] == "member"
    assert line["approval"] == nil
    assert line["archive"] == %{"card_id" => said["archive"]["id"], "state" => "checking"}

    # A second "Archive?" points at the one there, and writes nothing.
    count = length(read(member, t)["messages"])
    conn = press(account("owner"), t)
    assert refused(conn) == {409, "archive_open"}
    error = Jason.decode!(conn.resp_body)["error"]
    assert error["card_id"] == said["archive"]["id"]
    assert error["message_id"] == said["id"]
    assert length(read(member, t)["messages"]) == count
  end

  test "the agent answers ready: the card moves onto its message, with the summary, questions and releases" do
    owner = account("owner")
    t = thread()
    %{"message" => asked} = press(owner, t) |> ok!()

    for {version, sha} <- [{"v25", "a"}, {"v26", "b"}] do
      agent_post("/releases", %{
        "version" => version,
        "sha" => String.duplicate(sha, 40),
        "text" => "The bell.",
        "thread_ids" => [t]
      })
      |> ok!()
    end

    answered = ready(t) |> ok!()
    assert answered["card_id"] == asked["archive"]["id"]
    assert answered["state"] == "ready"
    assert answered["message"]["kind"] == "archive_card"
    assert answered["message"]["approval"] == nil
    assert answered["message"]["archive"]["summary"] == @summary

    messages = read(owner, t)["messages"]
    assert Enum.find(messages, &(&1["id"] == asked["id"]))["archive"] == nil
    on = List.last(messages)
    assert on["kind"] == "text"
    assert on["card"] == nil
    assert on["author"]["kind"] == "agent"
    # Its words are a plain copy, for a page or a CLI that knows no card.
    assert on["body"] ==
             "Ready to archive.\n\n#{@summary}\n\nQuestions this thread answers:\n- Where is the bell now?\n- Why did the badge stick?"

    assert %{"state" => "ready", "summary" => @summary, "questions" => @questions, "releases" => ["v25", "v26"]} =
             on["archive"]

    assert on["archive"]["at"] == on["id"]
    # The thread is as open as it was: no agent's words archive.
    assert read(owner, t)["thread"]["archived"] == false
    assert t in open_ids(owner)
  end

  test "an owner's tap archives the thread and keeps the record, once; the agent hears it; unarchiving keeps the record" do
    owner = account("owner")
    other = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    card = shown(owner, t)
    cursor = WStore.latest_id()

    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
    Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(t))

    %{"message" => on, "answer" => said} = tap(owner, t, card, "archive") |> ok!()
    assert said["body"] == "Archive"
    assert said["kind"] == "text"
    assert said["archive_tap"] == card["id"]

    assert %{"state" => "archived", "answered_by" => %{"name" => by, "role" => "owner"}, "thread_archived" => true} =
             on["archive"]

    assert by == owner.name

    assert_receive %Phoenix.Socket.Broadcast{event: "activity", payload: %{"kind" => "archived", "thread_id" => ^t}}
    assert_receive %Phoenix.Socket.Broadcast{event: "card", payload: %{"archive" => %{"state" => "archived"}}}

    assert_receive %Phoenix.Socket.Broadcast{
      event: "record",
      payload: %{"thread_id" => ^t, "record" => %{"summary" => @summary}}
    }

    page = read(other, t)
    assert page["thread"]["archived"] == true
    refute t in open_ids(other)

    assert %{
             "summary" => @summary,
             "questions" => @questions,
             "archived_by" => %{"name" => ^by, "role" => "owner"},
             "written" => %{"by" => "agent", "name" => "Agent"},
             "releases" => [],
             "messages" => messages
           } = page["record"]

    assert is_integer(page["record"]["archived_ms"])
    # Starting, Archive?, the agent's card, Archive.
    assert messages == 4

    # The agent hears the tap as its own kind of line, never an approval.
    assert [line] = inbox(cursor)
    assert line["kind"] == "archive_answer"
    assert line["text"] == "Archive"
    assert line["approval"] == nil
    assert line["archive"] == %{"card_id" => card["id"], "outcome" => "archived"}

    # A second tap, the same person's or another's: closed.
    assert refused(tap(owner, t, card, "archive")) == {409, "closed"}
    assert refused(tap(other, t, card, "keep")) == {409, "closed"}
    assert length(read(owner, t)["messages"]) == 4

    # Unarchived: back in the list, the summary kept, nobody archived it.
    person_post(other, "/threads/#{t}/unarchive", %{}) |> ok!()
    assert_receive %Phoenix.Socket.Broadcast{event: "record", payload: %{"record" => %{"archived_by" => nil}}}
    page = read(owner, t)
    assert page["thread"]["archived"] == false
    assert t in open_ids(owner)

    assert %{"summary" => @summary, "questions" => @questions, "archived_by" => nil, "archived_ms" => nil} =
             page["record"]
  end

  test "who may tap: archive is the maker's and every owner's; keeping open is theirs and the asker's" do
    owner = account("owner")
    maker = account("member")
    asker = account("member")
    bystander = account("member")
    t = made_by(maker)
    press(asker, t) |> ok!()
    ready(t) |> ok!()
    card = shown(owner, t)

    # The same answer as a card that is not there, and nothing moves.
    for answer <- ["archive", "keep"], do: assert(refused(tap(bystander, t, card, answer)) == {404, "not_found"})
    assert refused(tap(asker, t, card, "archive")) == {404, "not_found"}
    assert shown(owner, t)["state"] == "ready"
    assert read(owner, t)["thread"]["archived"] == false

    # The asker keeps it open ("Not yet").
    %{"answer" => said, "message" => on} = tap(asker, t, card, "keep") |> ok!()
    assert said["body"] == "Not yet"
    assert %{"state" => "kept", "answered_by" => %{"role" => "member"}} = on["archive"]
    assert read(owner, t)["thread"]["archived"] == false
    assert read(owner, t)["record"] == nil

    # Asked again, and its maker (a member) archives.
    press(asker, t) |> ok!()
    ready(t) |> ok!()
    %{"message" => on} = tap(maker, t, shown(maker, t), "archive") |> ok!()
    assert on["archive"]["state"] == "archived"
    assert %{"archived_by" => %{"role" => "member"}} = read(owner, t)["record"]
  end

  test "not ready: what is open; Keep open leaves it; Archive anyway archives with no summary" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    answered = not_ready(t) |> ok!()
    assert answered["state"] == "not_ready"
    assert answered["message"]["archive"]["open"] == ["A card is still pending.", "PR 12 is merged but not live."]

    card = shown(owner, t)
    assert %{"state" => "not_ready", "summary" => nil, "questions" => []} = card
    on = List.last(read(owner, t)["messages"])

    assert on["body"] ==
             "Not ready to archive yet. Still open:\n- A card is still pending.\n- PR 12 is merged but not live."

    cursor = WStore.latest_id()
    %{"answer" => said} = tap(owner, t, card, "keep") |> ok!()
    assert said["body"] == "Keep open"
    assert [%{"kind" => "archive_answer", "archive" => %{"outcome" => "kept"}}] = inbox(cursor)
    assert read(owner, t)["thread"]["archived"] == false

    # The agent offers again, unasked; "Archive anyway" archives, no summary.
    not_ready(t, ["One question is unanswered."]) |> ok!()
    card = shown(owner, t)
    assert card["asked_by"] == nil
    %{"answer" => said} = tap(owner, t, card, "archive") |> ok!()
    assert said["body"] == "Archive anyway"
    page = read(owner, t)
    assert page["thread"]["archived"] == true

    assert %{"summary" => nil, "questions" => [], "written" => nil, "archived_by" => %{"role" => "owner"}} =
             page["record"]
  end

  test "no agent answered: Cancel at once; Archive without a summary only after ten minutes" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    card = shown(owner, t)

    assert refused(tap(owner, t, card, "archive")) == {409, "checking"}
    assert read(owner, t)["thread"]["archived"] == false

    Repo.query!("UPDATE archive_cards SET inserted_at = inserted_at - interval '9 minutes 58 seconds' WHERE id = $1", [
      card["id"]
    ])

    assert refused(tap(owner, t, card, "archive")) == {409, "checking"}
    Repo.query!("UPDATE archive_cards SET inserted_at = inserted_at - interval '3 seconds' WHERE id = $1", [card["id"]])

    %{"answer" => said, "message" => on} = tap(owner, t, card, "archive") |> ok!()
    assert said["body"] == "Archive without a summary"
    assert on["archive"]["state"] == "archived"
    assert %{"summary" => nil, "archived_by" => %{"role" => "owner"}} = read(owner, t)["record"]

    # And Cancel, on another thread, by the member who asked.
    asker = account("member")
    t2 = thread()
    press(asker, t2) |> ok!()
    cursor = WStore.latest_id()
    %{"answer" => said, "message" => on} = tap(asker, t2, shown(asker, t2), "keep") |> ok!()
    assert said["body"] == "Cancel"
    assert on["archive"]["state"] == "cancelled"
    assert [%{"kind" => "archive_answer", "archive" => %{"outcome" => "cancelled"}}] = inbox(cursor)
    # Cancelled, the thread may be asked about again.
    assert %{"message" => %{"archive" => %{"state" => "checking"}}} = press(owner, t2) |> ok!()
  end

  test "no agent key archives: there is no agent's door to a tap, and the people's door knows no key" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    card = shown(owner, t)
    {:ok, %{token: builder}} = mint_builder(named("member", "Bo").name)

    for key <- [token(), builder] do
      # The people's door, with an agent's key and no session: the unknown answer.
      conn =
        post(as_agent(key), "/papi/workshop/threads/#{t}/archive-cards/#{card["id"]}/answer", %{
          "answer" => "archive",
          "at" => card["at"]
        })

      assert conn.status == 404

      # No such door among the agents', under any likely name.
      for path <- [
            "/archive-cards/#{card["id"]}/answer",
            "/archive-cards/#{card["id"]}/archive",
            "/threads/#{t}/archive"
          ] do
        assert agent_post(path, %{"answer" => "archive", "at" => card["at"]}, key).status == 404
      end

      # And the fill door takes no word that archives.
      for extra <- [%{"answer" => "archive"}, %{"state" => "archived"}, %{"archive" => true}] do
        ready(t, token(), extra)
        assert read(owner, t)["thread"]["archived"] == false
      end
    end

    assert shown(owner, t)["state"] == "ready"
    assert read(owner, t)["record"] == nil
  end

  test "an archive card is never an approval: no card facts, no owner's approve, nothing a deploy reads" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    %{"message" => %{"id" => id}} = ready(t) |> ok!()

    # The approval doors do not know it.
    assert agent_get("/approvals/#{id}").status == 404
    assert agent_post("/approvals/#{id}/spend", %{}).status == 404
    assert person_post(owner, "/messages/#{id}/answer", %{"answer" => "approve"}).status == 404

    tap(owner, t, shown(owner, t), "archive") |> ok!()

    # No row of the thread ever held an approval state, and none is of kind approval or answer.
    assert Repo.query!(
             "SELECT count(*) FROM messages WHERE thread_id = $1 AND (approval_state IS NOT NULL OR kind IN ('approval', 'answer'))",
             [t]
           ).rows == [[0]]

    # The deployer's lines say nothing an approval check reads.
    %{"messages" => lines} = agent_get("/threads/#{t}") |> ok!()
    assert Enum.all?(lines, &(&1["approval"] == nil))
    refute Enum.any?(lines, &(&1["kind"] in ["approval", "answer"]))
    assert agent_get("/approvals/#{id}").status == 404
  end

  test "a card's id from another thread is not there, and moves nothing" do
    owner = account("owner")
    t = thread()
    other = thread()
    press(owner, other) |> ok!()
    ready(other) |> ok!()
    theirs = shown(owner, other)

    for answer <- ["archive", "keep"] do
      assert refused(
               person_post(owner, "/threads/#{t}/archive-cards/#{theirs["id"]}/answer", %{
                 "answer" => answer,
                 "at" => theirs["at"]
               })
             ) ==
               {404, "not_found"}
    end

    for bad <- ["0", "-1", "abc", "999999999", "#{theirs["id"]}x"] do
      assert person_post(owner, "/threads/#{other}/archive-cards/#{bad}/answer", %{
               "answer" => "archive",
               "at" => theirs["at"]
             }).status == 404
    end

    assert shown(owner, other)["state"] == "ready"
    assert read(owner, other)["thread"]["archived"] == false
    assert read(owner, t)["thread"]["archived"] == false
  end

  test "a tap on a card the agent changed since the page drew it is refused: nobody archives on words they did not see" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    seen = shown(owner, t)

    # The agent changes its mind while the page shows "Archive".
    not_ready(t) |> ok!()
    assert refused(tap(owner, t, seen, "archive")) == {409, "changed"}
    assert refused(tap(owner, t, seen, "keep")) == {409, "changed"}

    assert refused(person_post(owner, "/threads/#{t}/archive-cards/#{seen["id"]}/answer", %{"answer" => "archive"})) ==
             {409, "changed"}

    assert read(owner, t)["thread"]["archived"] == false
    assert shown(owner, t)["state"] == "not_ready"

    # The same card, read again, takes the tap.
    assert %{"message" => %{"archive" => %{"state" => "kept"}}} = tap(owner, t, shown(owner, t), "keep") |> ok!()
  end

  test "bodies that are not a tap" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    card = shown(owner, t)

    for answer <- ["approve", "decline", "ship", "archived", ""] do
      assert refused(
               person_post(owner, "/threads/#{t}/archive-cards/#{card["id"]}/answer", %{
                 "answer" => answer,
                 "at" => card["at"]
               })
             ) ==
               {422, "validation_failed"}
    end

    assert refused(person_post(owner, "/threads/#{t}/archive-cards/#{card["id"]}/answer", %{})) ==
             {422, "validation_failed"}

    assert shown(owner, t)["state"] == "ready"
  end

  test "the agent's checks; an archived thread takes no card; a withdrawn card takes no tap" do
    owner = account("owner")
    t = thread()

    for bad <- [
          %{},
          %{"summary" => ""},
          %{"summary" => String.duplicate("x", 601)},
          %{"summary" => "Two\nlines"},
          %{"summary" => "ok", "questions" => List.duplicate("Q?", 2)},
          %{"summary" => "ok", "questions" => for(n <- 1..9, do: "Q#{n}?")},
          %{"summary" => "ok", "questions" => [String.duplicate("q", 161)]},
          %{"not_ready" => true},
          %{"not_ready" => true, "open" => []},
          %{"not_ready" => true, "open" => for(n <- 1..6, do: "Open #{n}")},
          # Ready and not ready at once: refused whole, never half kept.
          %{"not_ready" => true, "open" => ["A card."], "summary" => "Did it."},
          %{"summary" => "Did it.", "open" => ["A card."]}
        ] do
      assert refused(agent_post("/archive-cards", Map.put(bad, "thread_id", t))) == {422, "validation_failed"},
             inspect(bad)
    end

    both = agent_post("/archive-cards", %{"thread_id" => t, "not_ready" => true, "open" => ["A."], "summary" => "s"})
    assert json_response(both, 422)["error"]["message"] =~ "ready or not ready, never both"

    assert agent_post("/archive-cards", %{"thread_id" => 999_999_999, "summary" => "s"}).status == 404
    assert shown(owner, t) == nil

    # Withdrawn: it reads so for everyone, and takes no tap.
    assert agent_post("/archive-cards/withdraw", %{"thread_id" => t}).status == 404
    ready(t) |> ok!()
    card = shown(owner, t)
    assert %{"state" => "withdrawn"} = agent_post("/archive-cards/withdraw", %{"thread_id" => t}) |> ok!()
    assert shown(owner, t)["state"] == "withdrawn"
    assert refused(tap(owner, t, card, "archive")) == {409, "closed"}
    assert agent_post("/archive-cards/withdraw", %{"thread_id" => t}).status == 404
    assert read(owner, t)["thread"]["archived"] == false

    # Archived by the bar's button: no card is offered, asked for or answered.
    person_post(owner, "/threads/#{t}/archive", %{}) |> ok!()
    assert refused(ready(t)) == {409, "archived"}
    assert refused(press(owner, t)) == {409, "archived"}
  end

  test "a builder answers in its own threads only, and hears the press and the tap there" do
    owner = account("owner")
    bo = named("member", "Bo")
    {:ok, %{token: builder}} = mint_builder("Bo")
    mine = thread(builder, "Mine")
    deployers = thread()

    assert refused(ready(deployers, builder)) == {403, "not_your_thread"}

    assert refused(agent_post("/archive-cards/withdraw", %{"thread_id" => deployers}, builder)) ==
             {403, "not_your_thread"}

    cursor = WStore.latest_id()
    press(bo, mine) |> ok!()
    assert [%{"kind" => "archive_request"}] = inbox(cursor, builder)
    assert %{"state" => "ready", "message" => %{"kind" => "archive_card"}} = ready(mine, builder) |> ok!()

    cursor = WStore.latest_id()
    tap(owner, mine, shown(owner, mine), "archive") |> ok!()
    assert [%{"kind" => "archive_answer", "archive" => %{"outcome" => "archived"}}] = inbox(cursor, builder)
    assert %{"written" => %{"by" => "agent"}} = read(owner, mine)["record"]
  end

  test "the bar's plain archive works as before: no record written, and a waiting card closes with it" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(t))

    assert person_post(owner, "/threads/#{t}/archive", %{}).status == 200

    assert_receive %Phoenix.Socket.Broadcast{
      event: "card",
      payload: %{"archive" => %{"state" => "cancelled", "answered_by" => nil}}
    }

    page = read(owner, t)
    assert page["thread"]["archived"] == true
    assert %{"summary" => nil, "questions" => [], "archived_by" => nil, "written" => nil} = page["record"]
    assert is_integer(page["record"]["archived_ms"])
    assert Repo.query!("SELECT count(*) FROM thread_records WHERE thread_id = $1", [t]).rows == [[0]]
  end

  test "the bar's archive over a waiting card: the agent hears it, by whom; over no card it hears nothing" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    card = shown(owner, t)
    cursor = inbox(0) |> List.last() |> Map.fetch!("id")

    person_post(owner, "/threads/#{t}/archive", %{}) |> ok!()

    assert [line] = inbox(cursor)

    assert %{
             "kind" => "archive_answer",
             "thread_id" => ^t,
             "role" => "owner",
             "text" => "Archived this thread",
             "archive" => %{"card_id" => card_id, "outcome" => "archived_from_bar"}
           } = line

    assert card_id == card["id"]
    assert line["author_id"] == owner.id

    # For people it is the card's close, not a line of its own, and still nobody's tap.
    page = read(owner, t)
    assert %{"state" => "cancelled", "answered_by" => nil} = shown(owner, t)

    assert [%{"archive_tap" => ^card_id, "body" => "Archived this thread"}] =
             Enum.filter(page["messages"], & &1["archive_tap"])

    # A Cancel tap is still told as cancelled.
    t2 = thread()
    press(owner, t2) |> ok!()
    tap(owner, t2, shown(owner, t2), "keep") |> ok!()
    assert %{"archive" => %{"outcome" => "cancelled"}} = inbox(cursor) |> List.last()

    # No card: the bar's button says nothing to the agent, archiving or back.
    after_those = inbox(cursor) |> List.last() |> Map.fetch!("id")
    t3 = thread()
    person_post(owner, "/threads/#{t3}/archive", %{}) |> ok!()
    person_post(owner, "/threads/#{t3}/unarchive", %{}) |> ok!()
    assert inbox(after_those) == []

    # The archiver's line could not be written (their day's budget): the
    # thread is archived and the card closed all the same.
    t4 = thread()
    press(owner, t4) |> ok!()
    assert {%{state: "cancelled"}, nil} = Archive.close_live(scope(), t4, fn -> {:error, {:over_budget, :day}} end)
    assert shown(owner, t4)["state"] == "cancelled"
    assert Archive.close_live(scope(), t4, fn -> flunk("nothing is posted with no live card") end) == nil
  end

  test "the record is edited by whoever may archive, live to the open pages; only an archived thread's" do
    owner = account("owner")
    member = account("member")
    t = thread()
    edit = %{"summary" => "  What it did, said better.  ", "questions" => ["Where is the bell?"], "at" => nil}

    assert refused(person_post(owner, "/threads/#{t}/record", edit)) == {409, "not_archived"}

    press(owner, t) |> ok!()
    ready(t) |> ok!()
    tap(owner, t, shown(owner, t), "archive") |> ok!()
    at = read(owner, t)["record"]["written"]["at_ms"]
    edit = %{edit | "at" => at}

    assert person_post(member, "/threads/#{t}/record", edit).status == 404
    assert read(owner, t)["record"]["summary"] == @summary

    for bad <- [
          %{"summary" => "s", "at" => at},
          %{"summary" => "a\nb", "questions" => [], "at" => at},
          %{"summary" => "s", "questions" => ["Q?", "q?"], "at" => at}
        ] do
      assert refused(person_post(owner, "/threads/#{t}/record", bad)) == {422, "validation_failed"}
    end

    # A body that is no edit is told what an edit is, not what an agent's card is.
    for bad <- [%{"summary" => nil, "questions" => [], "at" => at}, %{"summary" => "s"}, %{}] do
      said = json_response(person_post(owner, "/threads/#{t}/record", bad), 422)["error"]["message"]
      assert said =~ "A thread's record is {summary, questions, at}"
      refute said =~ "archive card"
    end

    Phoenix.PubSub.subscribe(Aveline.PubSub, thread_topic(t))
    %{"record" => record} = person_post(owner, "/threads/#{t}/record", edit) |> ok!()

    assert %{
             "summary" => "What it did, said better.",
             "questions" => ["Where is the bell?"],
             "written" => %{"by" => "person", "name" => name, "role" => "owner", "at_ms" => at2},
             "archived_by" => %{"role" => "owner"}
           } = record

    assert name == owner.name

    assert_receive %Phoenix.Socket.Broadcast{
      event: "record",
      payload: %{"record" => %{"summary" => "What it did, said better."}}
    }

    # Emptied: no summary, no questions; the thread stays archived.
    %{"record" => record} =
      person_post(owner, "/threads/#{t}/record", %{"summary" => "", "questions" => [], "at" => at2}) |> ok!()

    assert %{"summary" => nil, "questions" => []} = record
  end

  test "two people editing: the second save is refused, not the first overwritten unseen" do
    owner = account("owner")
    other = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    tap(owner, t, shown(owner, t), "archive") |> ok!()

    # Both open Edit on the agent's record.
    at = read(owner, t)["record"]["written"]["at_ms"]
    assert at == read(other, t)["record"]["written"]["at_ms"]

    %{"record" => first} =
      person_post(owner, "/threads/#{t}/record", %{"summary" => "The first.", "questions" => ["One?"], "at" => at})
      |> ok!()

    late = person_post(other, "/threads/#{t}/record", %{"summary" => "The second.", "questions" => [], "at" => at})
    assert refused(late) == {409, "record_changed"}
    assert %{"summary" => "The first.", "questions" => ["One?"]} = read(other, t)["record"]

    # The same save from the record now shown is theirs to make.
    assert first["written"]["at_ms"] != at

    %{"record" => second} =
      person_post(other, "/threads/#{t}/record", %{
        "summary" => "The second.",
        "questions" => [],
        "at" => first["written"]["at_ms"]
      })
      |> ok!()

    assert %{"summary" => "The second.", "written" => %{"name" => name}} = second
    assert name == other.name

    # No record written yet (archived without a summary): `at` is null, and a stale number is refused.
    bare = thread()
    press(owner, bare) |> ok!()
    not_ready(bare) |> ok!()
    tap(owner, bare, shown(owner, bare), "archive") |> ok!()
    assert read(owner, bare)["record"]["written"] == nil

    assert refused(person_post(owner, "/threads/#{bare}/record", %{"summary" => "s", "questions" => [], "at" => 5})) ==
             {409, "record_changed"}

    person_post(owner, "/threads/#{bare}/record", %{"summary" => "s", "questions" => [], "at" => nil}) |> ok!()

    assert refused(person_post(other, "/threads/#{bare}/record", %{"summary" => "t", "questions" => [], "at" => nil})) ==
             {409, "record_changed"}

    # A thread archived by the bar's button has no row at all: null.
    plain = thread()
    person_post(owner, "/threads/#{plain}/archive", %{}) |> ok!()

    person_post(owner, "/threads/#{plain}/record", %{"summary" => "Kept after all.", "questions" => [], "at" => nil})
    |> ok!()

    assert read(owner, plain)["record"]["summary"] == "Kept after all."
  end

  test "the agent reads the record on thread and threads; an aside is in neither count nor line" do
    owner = account("owner")
    other = account("member")
    t = thread()
    person_post(owner, "/threads/#{t}/messages", %{"text" => "@#{other.name} between us: not for the agent"}) |> ok!()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    tap(owner, t, shown(owner, t), "archive") |> ok!()

    page = agent_get("/threads/#{t}") |> ok!()
    assert %{"summary" => @summary, "questions" => @questions, "messages" => 4} = page["record"]
    refute Jason.encode!(page) =~ "between us"

    person_post(owner, "/threads/#{t}/unarchive", %{}) |> ok!()
    %{"threads" => threads} = agent_get("/threads") |> ok!()
    assert %{"summary" => @summary} = Enum.find(threads, &(&1["id"] == t))["record"]
    assert Enum.find(threads, &(&1["id"] != t))["record"] == nil
  end

  test "an old page: the chip's words sent as a message are a plain message, and a card's message reads as words" do
    owner = account("owner")
    t = thread()
    # An old page knows no `archive` action: it sends the label.
    %{"message" => said} = person_post(owner, "/threads/#{t}/messages", %{"text" => "Archive?"}) |> ok!()
    assert said["archive"] == nil
    assert shown(owner, t) == nil

    # And every message a card rides on is a text message with words, as
    # an old page (and an old CLI, which prints the line) reads it.
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    tap(owner, t, shown(owner, t), "archive") |> ok!()

    for m <- read(owner, t)["messages"] do
      assert m["kind"] == "text"
      assert m["body"] != ""
      assert m["card"] == nil
    end
  end

  test "the tap is one transaction: a post that fails leaves the card, the thread and the record as they were" do
    owner = account("owner")
    t = thread()
    press(owner, t) |> ok!()
    ready(t) |> ok!()
    card = shown(owner, t)

    assert {:error, {:over_budget, :day}} =
             Archive.answer(
               scope(),
               card["id"],
               {owner.id, "owner"},
               fn _ -> {:ok, {:archive, :record}, "Archive"} end,
               fn _ ->
                 {:error, {:over_budget, :day}}
               end
             )

    assert shown(owner, t)["state"] == "ready"
    assert read(owner, t)["thread"]["archived"] == false
    assert read(owner, t)["record"] == nil
  end

  test "thirty cards an hour an agent" do
    t = thread()
    for _ <- 1..30, do: assert(ready(t).status == 200)
    assert refused(ready(t)) == {429, "archive_limited"}
  end
end
