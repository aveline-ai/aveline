defmodule Aveline.Chat.RulesTest do
  @moduledoc """
  The chat's pure rules (`Aveline.Chat.Rules`, `Aveline.Chat.Wire`,
  `Aveline.Chat.Image`), ported from the Workshop's `Workshop.RulesTest`:
  line breaks, titles, statuses, refs, budgets, the approval fact, image
  sizes and the agent's wire. (The Workshop's tests of its handlers on a
  stubbed store are the door tests here, on the real database.)
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.{Image, Rules, Wire}

  defp card(state) do
    %{
      id: 41,
      thread_id: 7,
      author: :agent,
      kind: "approval",
      body: "Ship v538",
      replies: [],
      card: %{
        title: "Ship v538",
        ref: "deploy-v538",
        state: state,
        answered_by_name: nil,
        answered_ms: nil,
        answered_by_id: nil,
        answered_role: nil,
        spent_ms: nil,
        withdrawn_ms: nil
      },
      answer_of: nil,
      images: [],
      inserted_ms: 1000
    }
  end

  test "line breaks are one character whatever the door sent" do
    assert Rules.check_text("One\r\ntwo\r\n\r\nthree\r\n", false) == {:ok, "One\ntwo\n\nthree"}
    assert Rules.check_text("old\rmac", false) == {:ok, "old\nmac"}
    assert Rules.check_text("plain\nlf", false) == {:ok, "plain\nlf"}
  end

  test "a new thread is titled from its first message" do
    assert Rules.title_from("Fix the dice\nthey stick") == "Fix the dice"
    assert Rules.title_from("") == "New thread"
    long = "The level sheet should open from the home and show every level clearly"
    title = Rules.title_from(long)
    assert String.ends_with?(title, "…")
    assert String.length(title) <= Rules.auto_title() + 1
    assert title == "The level sheet should open from the home and…"
    assert Rules.check_title("   ") == nil
    assert Rules.check_title(" a\tb\nc ") == "a b c"
    assert Rules.check_title(String.duplicate("x", 100)) == String.duplicate("x", 80)
  end

  test "a status is a known state and goes stale" do
    assert {:ok, nil} = Rules.check_status("idle", "x", 0)
    assert {:error, _} = Rules.check_status("napping", "x", 0)
    {:ok, status} = Rules.check_status("building", "the sheet", 1000)
    assert Rules.live_status(status, 1000 + Rules.status_ttl_ms() - 1) == status
    assert Rules.live_status(status, 1000 + Rules.status_ttl_ms()) == nil
    assert Rules.live_status(%{state: "idle", text: "", at_ms: 0}, 0) == nil
    assert Rules.live_status(nil, 0) == nil
  end

  test "a ref is short and plain" do
    assert {:ok, "deploy-v538"} = Rules.check_ref("deploy-v538")
    assert {:ok, _} = Rules.check_ref("merge-a/b:c#d@e_f.g")
    assert {:error, _} = Rules.check_ref("")
    assert {:error, _} = Rules.check_ref("a b")
    assert {:error, _} = Rules.check_ref("<script>")
    assert {:error, _} = Rules.check_ref(String.duplicate("a", 65))
    assert {:ok, _} = Rules.check_ref(String.duplicate("a", 64))
  end

  test "budgets are one rule" do
    fresh = %{day_messages: 0, day_bytes: 0, total_bytes: 0}
    assert :ok = Rules.budget(fresh, 6_000_000)
    day = {:over_budget, :day}
    store = {:over_budget, :store}
    assert {:error, ^day} = Rules.budget(%{fresh | day_messages: Rules.day_messages()}, 0)
    assert {:error, ^day} = Rules.budget(%{fresh | day_bytes: Rules.day_bytes() - 10}, 11)
    assert {:error, ^store} = Rules.budget(%{fresh | total_bytes: Rules.total_bytes()}, 1)
    # A message with no images never meets the store's cap.
    assert :ok = Rules.budget(%{fresh | total_bytes: Rules.total_bytes()}, 0)
  end

  test "approved_by_owner reads the role at answer" do
    card = fn state, role -> %{state: state, answered_role: role} end
    assert Wire.approved_by_owner?(card.("approved", "owner"))
    refute Wire.approved_by_owner?(card.("approved", "member"))
    refute Wire.approved_by_owner?(card.("approved", nil))
    refute Wire.approved_by_owner?(card.("declined", "owner"))
    refute Wire.approved_by_owner?(card.("pending", "owner"))
  end

  test "huge images are refused" do
    # A tiny PNG header naming 12,001 x 10 and one naming 7,000 x 7,000.
    png = fn w, h ->
      <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0::32, "IHDR", w::32, h::32, 0::32>>
    end

    assert {:ok, _} = Image.sniff(png.(12_000, 10))
    assert :error = Image.sniff(png.(12_001, 10))
    assert :error = Image.sniff(png.(7000, 7000))
    assert {:ok, _} = Image.sniff(png.(6000, 6000))
    assert :error = Image.sniff(png.(0, 10))
  end

  test "the agent's message on the wire names no words but its own" do
    message = %{
      id: 9,
      thread_id: 7,
      author: %{user_id: "u", name: "Bea", role: "member"},
      kind: "answer",
      body: "Ship it",
      replies: [],
      card: nil,
      answer_of: card("approved") |> put_in([:card, :answered_role], "owner"),
      images: [%{id: 3, content_type: "image/png", size: 1, width: 1, height: 1}],
      inserted_ms: 5
    }

    json = Jason.encode!(Wire.agent_message_json(message, "T"))

    assert json ==
             ~s({"id":9,"thread_id":7,"thread_title":"T","kind":"answer","author":"user",) <>
               ~s("author_id":"u","name":"Bea","role":"member","text":"Ship it","replies":[],) <>
               ~s("file_ids":[3],"approval":{"message_id":41,"ref":"deploy-v538","title":"Ship v538",) <>
               ~s("state":"approved","approved_by_owner":true,"answered_by":null,"answered_at_ms":null},) <>
               ~s("at_ms":5,"ref":null,"agent":null})
  end

  test "tags, refs and links are read from the words" do
    people = [{"u1", "Ann"}, {"u2", "Ann Lee"}, {"u3", "Bo"}]
    assert Rules.tags("hi @ann lee and @bo", people) == [{"u2", "@ann lee"}, {"u3", "@bo"}]
    assert Rules.tags("mail a@bo.c", people) == []
    assert Rules.tags("@Annie", people) == []
    assert Rules.refs("see #12 and #12, not #0 or a#3 or #04") == [12]
    assert Rules.links("#doc:the-plan and #query:signups") == [{"doc", "the-plan"}, {"query", "signups"}]
  end

  test "who may rename or archive: the maker, or an owner" do
    assert Rules.may_manage?("a", :member, "a")
    assert Rules.may_manage?("x", :owner, "a")
    refute Rules.may_manage?("b", :member, "a")
    refute Rules.may_manage?("b", :member, nil)
  end

  test "shortcuts depend on the role" do
    assert length(Rules.shortcuts(:owner)) == 6

    assert Rules.shortcuts(:member) ==
             [{:send, "Status?"}, {:archive, "Archive?"}, {:send, "Show me stills"}, {:attach, "New nit"}]

    # "Archive?" is the second chip for both, and its own kind of chip.
    for role <- [:owner, :member], do: assert(Enum.at(Rules.shortcuts(role), 1) == {:archive, "Archive?"})
  end

  test "an agent is online for a minute after it checked in" do
    refute Rules.online?(nil, 0)
    assert Rules.online?(1000, 1000 + Rules.online_window_ms() - 1)
    refute Rules.online?(1000, 1000 + Rules.online_window_ms())
  end

  test "a line of plain text" do
    assert Aveline.Line.check(" Yes ", 10) == {:ok, "Yes"}
    assert {:error, :empty} = Aveline.Line.check(" ", 10)
    assert {:error, :multiline} = Aveline.Line.check("a\nb", 10)
    assert {:error, :controls} = Aveline.Line.check("a\u202Eb", 10)
    assert {:error, {:too_long, 3}} = Aveline.Line.check("abcd", 3)
  end
end
