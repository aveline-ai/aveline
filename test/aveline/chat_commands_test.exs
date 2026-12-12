defmodule Aveline.ChatCommandsTest do
  @moduledoc """
  The chat's pure door steps, without a database: the typed facts
  (`Aveline.Chat.Facts`), the people's and agents' commands, the card
  doors' commands, the images' checks and the release's parse. Each
  rule comes from what the door must do (docs/api.md, docs/agents.md).
  """
  use ExUnit.Case, async: true

  alias Aveline.Agents.Agent
  alias Aveline.Cards.Commands, as: CardCommands
  alias Aveline.Cards.Rules, as: Cards
  alias Aveline.Chat.{AgentCommands, Commands, Facts, Uploads}
  alias Aveline.Chat.Facts.{Actor, Message, Thread}
  alias Aveline.Releases.Commands, as: ReleaseCommands

  @png <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, 0, 0, 0, 13, "IHDR", 0, 0, 0, 2, 0, 0, 0, 3, 8, 6, 0, 0, 0>>

  defp thread_row(fields),
    do:
      Map.merge(
        %{id: 7, created_by: "u1", agent: nil, archived: false, last_message_id: 40, status: nil, title: "T"},
        fields
      )

  defp thread(fields \\ %{}), do: Facts.thread(thread_row(fields))

  defp card_row(state, spent_ms \\ nil, role \\ nil),
    do: %{state: state, spent_ms: spent_ms, answered_role: role}

  defp message(kind, fields \\ %{}),
    do: Facts.message(Map.merge(%{id: 3, thread_id: 7, kind: kind, author: :agent, card: nil}, fields))

  describe "facts" do
    test "an agent is its kind and id" do
      agent = %Agent{id: 4, workspace_id: "w", kind: "builder", user_id: "u", minted_by: nil, name: "x"}
      assert Facts.agent(agent) == %Actor{kind: :builder, id: 4}
      assert Facts.agent_kind("deployer") == :deployer
    end

    test "a thread's owner is the deployer, or the builder holding it" do
      assert %Thread{owner: :deployer, status?: false, created_by: "u1"} = thread()
      assert %Thread{owner: {:builder, 9}, status?: true} = thread(%{agent: %{id: 9}, status: %{state: "building"}})
    end

    test "a message's kind and author are closed sets; a card is the machine's card" do
      for kind <- ~w(text answer move status approval handover), do: assert(%Message{} = message(kind))
      assert %Message{author: {:person, "u2"}} = message("text", %{author: %{user_id: "u2"}})

      assert %Message{kind: :approval, card: %Cards{state: :approved, spent: true, answered_role: :owner}} =
               message("approval", %{card: card_row("approved", 1, "owner")})

      assert %Message{card: nil} = message("text", %{card: card_row("pending")})
      assert_raise FunctionClauseError, fn -> message("telegram") end
    end

    test "a status state is one of seven words" do
      for s <- Facts.status_states(), do: assert(Facts.status_state(Atom.to_string(s)) == {:ok, s})
      assert Facts.status_state("napping") == :error
      assert Facts.status_state(nil) == :error
    end
  end

  describe "people's commands" do
    test "an id is a whole number above zero" do
      assert Commands.parse_id("12") == {:ok, 12}

      for bad <- ["0", "-1", "x", nil, "99999999999999999999"],
          do: assert(Commands.parse_id(bad) == {:error, :not_found})
    end

    test "a field is there and of its type, else not a request" do
      assert Commands.field(%{"a" => 1}, "a", &is_integer/1) == {:ok, 1}
      assert Commands.field(%{"a" => "1"}, "a", &is_integer/1) == {:error, :not_a_request}
      assert Commands.field(%{}, "a", &is_integer/1) == {:error, :not_a_request}
      assert Commands.field("x", "a", &is_integer/1) == {:error, :not_a_request}
    end

    test "cursors round-trip; anything else is the first page" do
      for c <- [{12, 3}, {0, 5, 9}, {1, 5, 9}],
          do: assert(c |> Commands.cursor_to_string() |> Commands.parse_cursor() == c)

      for bad <- ["2_5_9", "x_1", "1_0", nil, 4], do: assert(Commands.parse_cursor(bad) == nil)
      assert Commands.parse_before("12") == 12
      assert Commands.parse_before("x") == 0
      assert Commands.parse_before(nil) == 0
    end

    test "the maker or an owner manages a thread; anyone else is told it is not there" do
      assert Commands.may_manage("u1", :member, thread()) == :ok
      assert Commands.may_manage("u2", :owner, thread()) == :ok
      assert Commands.may_manage("u2", :member, thread()) == {:error, :not_found}
      assert Commands.may_manage("u2", :member, thread(%{created_by: nil})) == {:error, :not_found}
    end

    test "a post: tags make an aside; a typed title names the thread" do
      people = [{"u2", "Ann"}]
      plain = Commands.decide_post("Hello there", [], nil, people)
      assert %Commands.NewMessage{aside?: false, tags: [], title: "Hello there", named?: false} = plain
      aside = Commands.decide_post("@ann look", [], nil, people)
      assert %Commands.NewMessage{aside?: true, tags: [{"u2", "@ann"}], title: "Aside", named?: false} = aside
      named = Commands.decide_post("@ann look", [], "Plans", people)
      assert %Commands.NewMessage{title: "Plans", named?: true} = named
      assert %Commands.NewMessage{title: "Hello", named?: false} = Commands.decide_post("Hello", [], "wrong-3", people)
    end

    test "a client ref is a short ref, else nil" do
      assert Commands.clean_client_ref("c-1") == "c-1"
      assert Commands.clean_client_ref(String.duplicate("a", 41)) == nil
      assert Commands.clean_client_ref("a b") == nil
      assert Commands.clean_client_ref(3) == nil
    end

    test "a rename's title" do
      assert Commands.parse_title(%{"title" => " Plans "}) == {:ok, "Plans"}
      assert Commands.parse_title(%{"title" => " "}) == {:error, {:invalid, :title, :empty}}
      assert Commands.parse_title(%{"title" => "wrong-12"}) == {:error, {:invalid, :title, :reserved}}
      assert Commands.parse_title(%{"title" => 3}) == {:error, :not_a_request}
    end

    test "a read mark moves only to a message of the thread" do
      assert Commands.parse_read(%{"message_id" => 3}) == {:ok, 3}
      assert Commands.parse_read(%{"message_id" => "3"}) == {:error, :not_a_request}
      assert Commands.decide_read(thread(), 40) == :mark
      assert Commands.decide_read(thread(), 41) == :skip
      assert Commands.decide_read(thread(), 0) == :skip
    end

    test "a reaction: on a text or a card, one of the set; asked in that order" do
      assert Commands.parse_reaction(message("text"), %{"reaction" => "up"}) == {:ok, "up"}
      assert Commands.parse_reaction(message("approval"), %{"reaction" => "fire"}) == {:ok, "fire"}
      assert Commands.parse_reaction(message("status"), "garbage") == {:error, :not_found}
      assert Commands.parse_reaction(message("text"), %{}) == {:error, :not_a_request}
      assert Commands.parse_reaction(message("text"), %{"reaction" => "x"}) == {:error, {:invalid, :reaction, :unknown}}
    end

    test "a reaction rings a person's text's author, never their own and never the agent's" do
      text = message("text", %{author: %{user_id: "u2"}})
      assert Commands.reaction_note(text, "u1") == {:note, "u2"}
      assert Commands.reaction_note(text, "u2") == :none
      assert Commands.reaction_note(message("text"), "u1") == :none
      assert Commands.reaction_note(message("answer", %{author: %{user_id: "u2"}}), "u1") == :none
    end

    test "a mark on the bell" do
      body = %{
        "items" => [
          %{"subject" => "12", "at_ms" => 5},
          %{"subject" => "agent:3", "at_ms" => 1},
          %{"subject" => "agent:9", "at_ms" => 1}
        ]
      }

      assert Commands.parse_bell_read(body) == {:ok, %Commands.BellRead{threads: [{12, 5}], agent_event: 9}}
      assert Commands.parse_bell_read(%{"items" => []}) == {:ok, %Commands.BellRead{threads: [], agent_event: nil}}
      assert Commands.parse_bell_read(%{"items" => [%{"subject" => 1, "at_ms" => 1}]}) == {:error, :not_a_request}
      too_many = List.duplicate(%{"subject" => "1", "at_ms" => 1}, 51)
      assert Commands.parse_bell_read(%{"items" => too_many}) == {:error, :not_a_request}
      assert Commands.bell_before(nil) == {:ok, 0}
      assert Commands.bell_before("x") == :error
    end

    test "a form's answers' field" do
      assert Commands.answers_field(%{"answers" => [1]}) == [1]
      assert Commands.answers_field(nil) == nil
    end
  end

  describe "agents' commands" do
    @deployer %Actor{kind: :deployer, id: 1}
    @builder %Actor{kind: :builder, id: 2}

    test "deployer-only and builder-only doors, by kind" do
      assert AgentCommands.deployer_only(@deployer) == :ok
      assert AgentCommands.deployer_only(@builder) == {:error, :deployer_only}
      assert AgentCommands.builder_only(@builder) == :ok
      assert AgentCommands.builder_only(@deployer) == {:error, :builder_only}
    end

    test "the deployer writes in any thread; a builder in the threads it holds" do
      for t <- [thread(), thread(%{agent: %{id: 2}}), thread(%{agent: %{id: 3}})],
          do: assert(AgentCommands.owns(@deployer, t) == :ok)

      assert AgentCommands.owns(@builder, thread(%{agent: %{id: 2}})) == :ok
      assert AgentCommands.owns(@builder, thread(%{agent: %{id: 3}})) == {:error, :not_your_thread}
      assert AgentCommands.owns(@builder, thread()) == {:error, :not_your_thread}
      assert AgentCommands.builder_id(@builder) == 2
      assert AgentCommands.builder_id(@deployer) == nil
    end

    test "an inbox read waits 0 to 25 seconds" do
      assert AgentCommands.parse_inbox("5", "60") == %AgentCommands.InboxRead{after: 5, wait_s: 25}
      assert AgentCommands.parse_inbox(nil, "x") == %AgentCommands.InboxRead{after: 0, wait_s: 0}
    end

    test "a post's fields" do
      assert {:ok, %AgentCommands.Post{thread_id: nil, text: "", replies: [], kind: "text"}} =
               AgentCommands.parse_post(%{})

      assert {:ok, %AgentCommands.Post{thread_id: 4}} = AgentCommands.parse_post(%{"thread_id" => "4"})
      assert {:ok, %AgentCommands.Post{thread_id: 0}} = AgentCommands.parse_post(%{"thread_id" => "four"})

      for bad <- [%{"thread_id" => 1.5}, %{"text" => 3}, %{"replies" => [1]}, %{"kind" => 1}, %{"title" => 3}, "x"],
          do: assert(AgentCommands.parse_post(bad) == {:error, :not_a_request})

      assert AgentCommands.post_kind("status") == {:ok, "status"}
      assert AgentCommands.post_kind("card") == {:error, {:invalid, :kind, :unknown}}
      assert AgentCommands.grid?(%{"grid" => "{}"})
      refute AgentCommands.grid?(%{"grid" => ""})
      assert AgentCommands.new_thread_title(nil, "Deploy notes") == "Deploy notes"
      assert AgentCommands.new_thread_title("Named", "words") == "Named"
    end

    test "a status, a rename and a handover, parsed" do
      assert {:ok, %AgentCommands.SetStatus{thread_id: 1, state: "gate", text: ""}} =
               AgentCommands.parse_status(%{"thread_id" => 1, "state" => "gate"})

      assert AgentCommands.parse_status(%{"thread_id" => "1", "state" => "gate"}) == {:error, :not_a_request}
      assert AgentCommands.parse_status(%{"thread_id" => 1, "state" => "gate", "text" => 1}) == {:error, :not_a_request}
      assert AgentCommands.parse_title(%{"title" => "x"}) == {:ok, "x"}
      assert AgentCommands.parse_title(%{}) == {:error, :not_a_request}
      assert {:ok, h} = AgentCommands.parse_handover(%{"thread_id" => 1, "ref" => "pr-4", "text" => " done "})
      assert {:ok, %AgentCommands.Handover{ref: "pr-4", text: "done"}} = AgentCommands.check_handover(h)
      assert AgentCommands.check_handover(%{h | ref: "a b"}) == {:error, {:invalid, :handover_ref, :shape}}
      assert AgentCommands.check_handover(%{h | text: " "}) == {:error, {:invalid, :text, :empty}}
      assert AgentCommands.parse_handover(%{"thread_id" => 1}) == {:error, {:invalid, :handover, :shape}}
    end

    test "an agent's images meet the store alone, never a day's budget" do
      usage = %{day_messages: 1_000_000, day_bytes: 1_000_000_000_000, total_bytes: 0}
      assert AgentCommands.store_budget(usage, []) == :ok
      full = %{usage | total_bytes: 2_000_000_000}
      assert AgentCommands.store_budget(full, [%{bytes: "x"}]) == {:error, {:over_budget, :store}}
      assert AgentCommands.form_thread_id("3") == 3
      assert AgentCommands.form_thread_id(nil) == 0
    end
  end

  describe "card commands" do
    test "only a card's message is a card" do
      assert {:ok, %Cards{state: :pending}} = CardCommands.card(message("approval", %{card: card_row("pending")}))
      assert CardCommands.card(message("text")) == {:error, :not_found}
      assert CardCommands.card(message("approval")) == {:error, :not_found}
      assert CardCommands.card(nil) == {:error, :not_found}
    end

    test "a tap's body" do
      assert {:ok, %CardCommands.Answer{action: :approve, words: "Ship it"}} =
               CardCommands.parse_answer(%{"answer" => "approve"})

      assert {:ok, %CardCommands.Answer{action: :decline, words: "Not yet"}} =
               CardCommands.parse_answer(%{"answer" => "decline"})

      assert CardCommands.parse_answer(%{"answer" => "yes"}) == {:error, {:invalid, :answer, :unknown}}
      assert CardCommands.parse_answer(%{"answer" => true}) == {:error, :not_a_request}
      assert CardCommands.parse_answer(nil) == {:error, :not_a_request}
    end

    test "every machine refusal is a chat reason, and every decision passes through" do
      for state <- Cards.states(), action <- Cards.actions(), caller <- Cards.callers() do
        card = %Cards{state: state, spent: false, answered_role: if(state == :approved, do: :owner)}

        case Cards.decide(card, action, caller) do
          {:ok, effect} -> assert CardCommands.decide(card, action, caller) == {:ok, effect}
          {:error, r} -> assert CardCommands.decide(card, action, caller) == {:error, CardCommands.reason(r)}
        end
      end

      assert CardCommands.decide_post({:agent, :deployer}, true) == {:error, {:card, :ref_taken}}
      assert CardCommands.decide_post({:agent, :builder}, false) == {:error, :deployer_only}
      assert CardCommands.owner_only(:member) == {:error, :not_found}
      assert CardCommands.caller(%Actor{kind: :builder, id: 1}) == {:agent, :builder}
    end

    test "a lost race reads as the card is now" do
      now = fn state -> message("approval", %{card: card_row(state)}) end
      assert CardCommands.lost_answer(now.("withdrawn")) == {:card, :withdrawn}
      assert CardCommands.lost_answer(now.("pending")) == :not_found
      assert CardCommands.lost_answer(now.("approved")) == {:card, :answered}
      assert CardCommands.lost_answer(nil) == {:card, :answered}
      assert CardCommands.lost_withdraw(now.("withdrawn")) == {:ok, false}
      assert CardCommands.lost_withdraw(now.("declined")) == {:error, {:card, :not_pending}}
    end

    test "a card's fields, checked in order" do
      assert {:ok, %CardCommands.PostCard{title: "Ship v2", body: "", ref: "deploy-x"}} =
               CardCommands.parse_card(" Ship v2 ", nil, "deploy-x")

      assert CardCommands.parse_card(nil, "x", "y") == {:error, {:invalid, :card_title, :missing}}
      assert CardCommands.parse_card("\n", "x", "y") == {:error, {:invalid, :card_title, :missing}}
      assert CardCommands.parse_card("t", String.duplicate("x", 8001), "a b") == {:error, {:invalid, :text, :too_long}}
      assert CardCommands.parse_card("t", "x", nil) == {:error, {:invalid, :ref, :shape}}
    end
  end

  describe "uploads" do
    test "sizes before bytes: the count by who sends, each 6 MB, 24 MB together" do
      assert Uploads.check_sizes([1, 1, 1, 1], :person) == :ok
      assert Uploads.check_sizes([1, 1, 1, 1, 1], :person) == {:error, {:invalid, :images, {:too_many, 4}}}
      assert Uploads.check_sizes(List.duplicate(1, 11), :agent) == {:error, {:invalid, :images, {:too_many, 10}}}
      assert Uploads.check_sizes(List.duplicate(1, 25), :grid) == {:error, {:invalid, :images, {:too_many_in_grid, 24}}}
      assert Uploads.check_sizes([6_000_001], :person) == {:error, {:invalid, :images, :too_big}}
      assert Uploads.check_sizes(List.duplicate(5_000_000, 5), :agent) == {:error, {:invalid, :images, :too_heavy}}
    end

    test "each file an image by its bytes" do
      assert {:ok, [%{content_type: "image/png", width: 2, height: 3, bytes: @png}]} =
               Uploads.check_images([@png], :person)

      assert Uploads.check_images([@png, "nope"], :person) == {:error, {:invalid, :images, :not_an_image}}
      assert Uploads.bytes([%{bytes: "ab"}, %{bytes: "c"}]) == 3
    end
  end

  describe "a release's post" do
    @now 1_800_000_000_000
    @sha String.duplicate("a", 40)

    test "parsed in the door's order, then the threads it names" do
      body = %{"version" => "v12", "sha" => @sha, "text" => "Shipped.", "thread_ids" => [3, 3]}

      assert {:ok, %ReleaseCommands.PostRelease{number: 12, thread_ids: [3], shipped_ms: @now} = r} =
               ReleaseCommands.parse_post(body, @now)

      assert ReleaseCommands.decide_post(r, [true]) == {:ok, r}
      assert ReleaseCommands.decide_post(r, [false]) == {:error, {:invalid, :release, :no_thread}}
      assert ReleaseCommands.parse_post(%{body | "thread_ids" => ["3"]}, @now) == {:error, {:invalid, :release, :shape}}

      assert ReleaseCommands.parse_post(%{body | "version" => "12", "sha" => "x"}, @now) ==
               {:error, {:invalid, :release, :version}}

      assert ReleaseCommands.parse_post(nil, @now) == {:error, {:invalid, :release, :shape}}
    end
  end

  describe "the live channel's decisions" do
    alias Aveline.Chat.LiveRules

    @w "6f1c9a4e-2b1d-4c3e-9f00-1234567890ab"

    test "a topic names a workspace's lobby or one of its threads" do
      assert LiveRules.parse_topic(@w <> ":lobby") == {:ok, @w, :lobby}
      assert LiveRules.parse_topic(@w <> ":t:12") == {:ok, @w, {:thread, 12}}

      for bad <- [@w <> ":t:0", @w <> ":t:x", "nope:lobby", @w, @w <> ":x:1"],
          do: assert(LiveRules.parse_topic(bad) == :error)
    end

    test "typing is relayed on a thread, at most every 400 ms" do
      assert LiveRules.typing(:lobby, nil, 0) == :quiet
      assert LiveRules.typing(nil, nil, 0) == :quiet
      assert LiveRules.typing({:thread, 1}, nil, 0) == :relay
      assert LiveRules.typing({:thread, 1}, 1000, 1399) == :quiet
      assert LiveRules.typing({:thread, 1}, 1000, 1400) == :relay
    end

    test "one's own typing is never pushed back; a leaver typing in the last six seconds is heard to stop" do
      assert LiveRules.own_typing?(%{"user_id" => "u1"}, "u1")
      refute LiveRules.own_typing?(%{"user_id" => "u2"}, "u1")
      refute LiveRules.still_typing?(nil, 10)
      assert LiveRules.still_typing?(1000, 6999)
      refute LiveRules.still_typing?(1000, 7000)
      assert LiveRules.typing_payload("u1", nil, true) == %{"user_id" => "u1", "name" => "Someone", "typing" => true}
    end
  end
end
