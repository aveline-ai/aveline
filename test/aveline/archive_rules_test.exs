defmodule Aveline.ArchiveRulesTest do
  @moduledoc """
  The archive card's rules (`Aveline.Chat.Archive.Rules`), exhaustively:
  every state x every action x every caller x both sides of the ten
  minutes, against the product's rules written out here once more as a
  table. And the bodies it parses, and the words it writes.
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.Archive.Card
  alias Aveline.Chat.Archive.Card.{Edit, Fill}
  alias Aveline.Chat.Archive.Rules

  @states [:checking, :ready, :not_ready, :archived, :kept, :cancelled, :withdrawn]
  @live [:checking, :ready, :not_ready]
  @actions [{:fill, :ready}, {:fill, :not_ready}, :withdraw, :archive, :keep]
  @asker "11111111-1111-1111-1111-111111111111"
  @other "22222222-2222-2222-2222-222222222222"
  # Who acts: an agent; the asker and someone else, each able to archive or not.
  @callers [
    :agent,
    {:person, @asker, true},
    {:person, @asker, false},
    {:person, @other, true},
    {:person, @other, false}
  ]
  @asked_ms 1_000_000

  defp card(state, asked_by \\ @asker),
    do: %Card{id: 1, thread_id: 2, state: state, asked_by: asked_by, asked_ms: @asked_ms}

  # The product's rules, as a table (the brief: an agent never archives;
  # archive is for whoever may archive the thread; keeping open is theirs
  # and the asker's; a closed card takes nothing more).
  defp expected(state, {:fill, to}, :agent, _stale?), do: if(state in @live, do: {:ok, {:fill, to}}, else: closed())
  defp expected(state, :withdraw, :agent, _stale?), do: if(state in @live, do: {:ok, :withdraw}, else: closed())
  defp expected(_state, _tap, :agent, _stale?), do: {:error, :not_found}
  defp expected(_state, {:fill, _}, {:person, _, _}, _stale?), do: {:error, :not_found}
  defp expected(_state, :withdraw, {:person, _, _}, _stale?), do: {:error, :not_found}
  defp expected(_state, :archive, {:person, _, false}, _stale?), do: {:error, :not_found}
  defp expected(:ready, :archive, {:person, _, true}, _stale?), do: {:ok, {:archive, :record}}
  defp expected(:not_ready, :archive, {:person, _, true}, _stale?), do: {:ok, {:archive, :bare}}
  defp expected(:checking, :archive, {:person, _, true}, true), do: {:ok, {:archive, :bare}}
  defp expected(:checking, :archive, {:person, _, true}, false), do: {:error, :checking}
  defp expected(_closed, :archive, {:person, _, true}, _stale?), do: closed()
  defp expected(_state, :keep, {:person, @other, false}, _stale?), do: {:error, :not_found}
  defp expected(:checking, :keep, {:person, _, _}, _stale?), do: {:ok, {:close, :cancelled}}
  defp expected(state, :keep, {:person, _, _}, _stale?) when state in [:ready, :not_ready], do: {:ok, {:close, :kept}}
  defp expected(_closed, :keep, {:person, _, _}, _stale?), do: closed()

  defp closed, do: {:error, :closed}

  test "every state, action, caller and side of the ten minutes" do
    for state <- @states, action <- @actions, caller <- @callers, stale? <- [false, true] do
      now = if stale?, do: @asked_ms + Rules.stale_ms(), else: @asked_ms + Rules.stale_ms() - 1

      assert Rules.decide(card(state), action, caller, now) == expected(state, action, caller, stale?),
             "#{inspect({state, action, caller, stale?})}"
    end
  end

  test "no agent ever archives, keeps open or cancels, whatever the card" do
    for state <- @states, action <- [:archive, :keep], now <- [@asked_ms, @asked_ms + 10 * Rules.stale_ms()] do
      assert Rules.decide(card(state), action, :agent, now) == {:error, :not_found}
    end
  end

  test "no outcome of a decision is an approval's" do
    outcomes =
      for state <- @states, action <- @actions, caller <- @callers, stale? <- [false, true] do
        now = if stale?, do: @asked_ms + Rules.stale_ms(), else: @asked_ms
        Rules.decide(card(state), action, caller, now)
      end

    for {:ok, effect} <- outcomes do
      refute inspect(effect) =~ "approv"

      assert effect in [{:fill, :ready}, {:fill, :not_ready}, :withdraw, {:archive, :record}, {:archive, :bare}] or
               effect in [{:close, :kept}, {:close, :cancelled}]
    end
  end

  test "a card the agent offered has no asker: only those who may archive keep it open" do
    assert Rules.decide(card(:ready, nil), :keep, {:person, @other, false}, @asked_ms) == {:error, :not_found}
    assert Rules.decide(card(:ready, nil), :keep, {:person, @other, true}, @asked_ms) == {:ok, {:close, :kept}}
  end

  test "stale exactly at ten minutes" do
    refute Rules.stale?(0, 599_999)
    assert Rules.stale?(0, 600_000)
  end

  test "live?" do
    assert Enum.filter(@states, &Rules.live?/1) == @live
  end

  describe "parse_fill" do
    test "ready: a summary and up to eight questions" do
      assert Rules.parse_fill(%{"summary" => "  Did it.  ", "questions" => [" How? ", "Why?"]}) ==
               {:ok, %Fill{state: :ready, summary: "Did it.", questions: ["How?", "Why?"], open: []}}

      assert {:ok, %Fill{questions: []}} = Rules.parse_fill(%{"summary" => "Did it."})
      assert {:ok, %Fill{state: :ready}} = Rules.parse_fill(%{"summary" => "Did it.", "not_ready" => false})
      eight = for n <- 1..8, do: "Question #{n}?"
      assert {:ok, %Fill{questions: ^eight}} = Rules.parse_fill(%{"summary" => "s", "questions" => eight})
    end

    test "ready, refused" do
      nine = for n <- 1..9, do: "Question #{n}?"

      for {body, reason} <- [
            {%{"summary" => ""}, {:summary, :empty}},
            {%{"summary" => "a\nb"}, {:summary, :multiline}},
            {%{"summary" => 7}, {:summary, :not_words}},
            {%{"summary" => String.duplicate("a", 601)}, {:summary, {:too_long, 600}}},
            {%{"summary" => "a\u202Eb"}, {:summary, :controls}},
            {%{"summary" => "s", "questions" => nine}, :questions},
            {%{"summary" => "s", "questions" => "How?"}, :questions},
            {%{"summary" => "s", "questions" => ["How?", ""]}, {:question, 2, :empty}},
            {%{"summary" => "s", "questions" => ["How?", 3]}, {:question, 2, :not_words}},
            {%{"summary" => "s", "questions" => [String.duplicate("q", 161)]}, {:question, 1, {:too_long, 160}}},
            {%{"summary" => "s", "questions" => ["How?", "how?"]}, {:question, 1, :twice}},
            {%{"summary" => "s", "not_ready" => "no"}, :shape},
            {%{"questions" => ["How?"]}, :shape},
            {%{}, :shape},
            {nil, :shape},
            {"summary", :shape}
          ] do
        assert Rules.parse_fill(body) == {:error, {:invalid, :archive, reason}}, inspect(body)
      end
    end

    test "a summary of exactly 600 characters passes" do
      assert {:ok, %Fill{}} = Rules.parse_fill(%{"summary" => String.duplicate("é", 600)})
    end

    test "not ready: one to five open things" do
      assert Rules.parse_fill(%{"not_ready" => true, "open" => ["A card is pending."]}) ==
               {:ok, %Fill{state: :not_ready, summary: nil, questions: [], open: ["A card is pending."]}}

      # As the CLI sends it: the other side's fields empty are no fields.
      assert {:ok, %Fill{state: :not_ready}} =
               Rules.parse_fill(%{"not_ready" => true, "open" => ["A."], "summary" => nil, "questions" => []})

      assert {:ok, %Fill{state: :ready}} = Rules.parse_fill(%{"summary" => "Did it.", "questions" => [], "open" => []})
    end

    test "ready and not ready at once is refused, not half kept" do
      for body <- [
            %{"not_ready" => true, "open" => ["A card is pending."], "summary" => "Did it."},
            %{"not_ready" => true, "open" => ["A card is pending."], "summary" => ""},
            %{"not_ready" => true, "open" => ["A card is pending."], "questions" => ["How?"]},
            %{"summary" => "Did it.", "open" => ["A card is pending."]},
            %{"summary" => "Did it.", "not_ready" => false, "open" => ["A card is pending."]}
          ] do
        assert Rules.parse_fill(body) == {:error, {:invalid, :archive, :both}}, inspect(body)
      end
    end

    test "not ready, refused" do
      for {open, reason} <- [
            {[], :open},
            {nil, :open},
            {["1", "2", "3", "4", "5", "6"], :open},
            {["ok", " "], {:open, 2, :empty}},
            {[String.duplicate("o", 161)], {:open, 1, {:too_long, 160}}},
            {[%{}], {:open, 1, :not_words}}
          ] do
        assert Rules.parse_fill(%{"not_ready" => true, "open" => open}) == {:error, {:invalid, :archive, reason}}
      end
    end
  end

  describe "parse_edit" do
    test "a summary may be emptied; the questions are checked as an agent's" do
      assert Rules.parse_edit(%{"summary" => " ", "questions" => [], "at" => nil}) ==
               {:ok, %Edit{summary: nil, questions: [], at: nil}}

      assert Rules.parse_edit(%{"summary" => "What it did.", "questions" => ["How?"], "at" => 1_700_000_000_000}) ==
               {:ok, %Edit{summary: "What it did.", questions: ["How?"], at: 1_700_000_000_000}}

      # Its own refusal, not the agent's card's.
      for body <- [
            %{"summary" => "s", "at" => nil},
            %{"summary" => nil, "questions" => [], "at" => nil},
            %{"questions" => [], "at" => nil},
            # Which record it was made from is said, always: a save that
            # does not say could overwrite one it never saw.
            %{"summary" => "s", "questions" => []},
            %{"summary" => "s", "questions" => [], "at" => "1"},
            %{"summary" => "s", "questions" => [], "at" => -1},
            %{"summary" => "s", "questions" => [], "at" => 1.5},
            %{},
            nil,
            "s"
          ] do
        assert Rules.parse_edit(body) == {:error, {:invalid, :archive, :edit_shape}}, inspect(body)
      end

      assert Rules.parse_edit(%{"summary" => "s", "questions" => ["a", "A"], "at" => nil}) ==
               {:error, {:invalid, :archive, {:question, 1, :twice}}}
    end
  end

  test "what the agent is told became of a card: a tap's state, or archived from the bar when nobody tapped" do
    assert Rules.outcome("archived", true) == "archived"
    assert Rules.outcome("kept", true) == "kept"
    assert Rules.outcome("cancelled", true) == "cancelled"
    assert Rules.outcome("cancelled", false) == "archived_from_bar"
    refute Rules.bar_words() in ["Archive", "Archive anyway", "Archive without a summary", "Approve", "Ship it"]
  end

  test "parse_answer knows two answers, and neither is an approval's word" do
    assert Rules.parse_answer(%{"answer" => "archive"}) == {:ok, :archive}
    assert Rules.parse_answer(%{"answer" => "keep"}) == {:ok, :keep}

    for word <- ["approve", "decline", "approved", "ship", "", 1, nil] do
      assert Rules.parse_answer(%{"answer" => word}) == {:error, {:invalid, :archive, :answer}}
    end

    assert Rules.parse_answer(%{}) == {:error, :not_a_request}
    assert Rules.parse_answer(nil) == {:error, :not_a_request}
  end

  test "the plain copies" do
    assert Rules.request_words() == "Archive?"

    assert Rules.words(%Fill{state: :ready, summary: "Did it.", questions: [], open: []}) ==
             "Ready to archive.\n\nDid it."

    assert Rules.words(%Fill{state: :ready, summary: "Did it.", questions: ["How?", "Why?"], open: []}) ==
             "Ready to archive.\n\nDid it.\n\nQuestions this thread answers:\n- How?\n- Why?"

    assert Rules.words(%Fill{state: :not_ready, summary: nil, questions: [], open: ["A", "B"]}) ==
             "Not ready to archive yet. Still open:\n- A\n- B"
  end

  test "a tap's words are the button's, and never a card's (\"Ship it\")" do
    words = for state <- @live, tap <- [:archive, :keep], do: Rules.tap_words(state, tap)

    assert words == [
             "Archive without a summary",
             "Cancel",
             "Archive",
             "Not yet",
             "Archive anyway",
             "Keep open"
           ]

    refute "Ship it" in words
  end
end
