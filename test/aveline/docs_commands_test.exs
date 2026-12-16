defmodule Aveline.DocsCommandsTest do
  @moduledoc """
  The docs' doors' parse and decide steps (`Aveline.Docs.Commands`), pure:
  a request becomes a typed command or the refusal it always met, in the
  order the doors always checked; a write's decision on the current
  version, over every state it can be in. No database.
  """
  use ExUnit.Case, async: true

  alias Aveline.Docs.Commands

  alias Aveline.Docs.Commands.{
    ChangeQuestion,
    CreateDoc,
    DeleteDoc,
    EditDoc,
    ListQuery,
    NewTag,
    RestoreDoc,
    SaveDoc
  }

  alias Aveline.Docs.{Tag, Version, View}

  @known MapSet.new(~w(ops status:todo status:done))

  defp version(fields) do
    struct!(
      Version,
      Map.merge(
        %{
          id: 1,
          base_id: 1,
          version: 3,
          superseded: false,
          slug: "deploys",
          title: "Deploys",
          summary: nil,
          body: "Run the gate. x x",
          tags: ["ops"],
          orientation: false,
          why: "w",
          by: %{},
          deleted: false,
          at_ms: 0,
          latest: 3,
          questions: ["How?"]
        },
        fields
      )
    )
  end

  describe "parse" do
    test "a new doc: every field checked, in the doors' order; a thread is an agent's" do
      assert {:ok,
              %CreateDoc{
                title: "T",
                summary: nil,
                body: "b",
                tags: ["ops"],
                questions: [],
                why: "w",
                thread: nil
              }} =
               Commands.parse_create(
                 %{"title" => " T ", "body" => "b", "tags" => ["ops"], "why" => "w"},
                 :person,
                 @known
               )

      assert {:error, {:invalid, :title, :missing}} = Commands.parse_create(%{}, :agent, @known)
      # The title is refused before the why, the why before the thread.
      assert {:error, {:invalid, :title, :empty}} = Commands.parse_create(%{"title" => ""}, :agent, @known)

      assert {:error, {:invalid, :why, :missing}} =
               Commands.parse_create(%{"title" => "T", "thread" => "x"}, :agent, @known)

      body = %{"title" => "T", "why" => "w"}
      assert {:ok, %CreateDoc{thread: 7}} = Commands.parse_create(Map.put(body, "thread", "7"), :agent, @known)
      assert {:ok, %CreateDoc{thread: 7}} = Commands.parse_create(Map.put(body, "thread", 7), :agent, @known)
      assert {:error, {:invalid, :thread, :format}} = Commands.parse_create(Map.put(body, "thread", 0), :agent, @known)
      assert {:error, {:invalid, :thread, :people}} = Commands.parse_create(Map.put(body, "thread", 7), :person, @known)

      assert {:error, {:invalid, :tags, {:unknown, ["nope"]}}} =
               Commands.parse_create(Map.put(body, "tags", ["nope"]), :agent, @known)
    end

    test "a save names its base first, then its why, then the fields it changes" do
      assert {:error, {:invalid, :base, :missing}} = Commands.parse_save(%{}, :agent, @known)
      assert {:error, {:invalid, :base, :missing}} = Commands.parse_save(%{"base" => 2_147_483_648}, :agent, @known)
      assert {:error, {:invalid, :why, :missing}} = Commands.parse_save(%{"base" => "2"}, :agent, @known)

      assert {:ok, %SaveDoc{base: 2, why: "w", fields: %{body: "b", tags: []}, thread: nil}} =
               Commands.parse_save(%{"base" => 2, "why" => "w", "body" => "b", "tags" => []}, :agent, @known)

      assert {:error, {:invalid, :summary, :not_text}} =
               Commands.parse_save(%{"base" => 2, "why" => "w", "summary" => 5}, :agent, @known)
    end

    test "edits, a question's change, a restore and a delete" do
      assert {:error, {:invalid, :edits, :missing}} = Commands.parse_edit(%{"base" => 1, "why" => "w"}, :agent)

      assert {:error, {:invalid, :edits, :shape}} =
               Commands.parse_edit(%{"base" => 1, "why" => "w", "edits" => [1]}, :agent)

      assert {:ok, %EditDoc{edits: [{"a", "b"}]}} =
               Commands.parse_edit(
                 %{"base" => 1, "why" => "w", "edits" => [%{"replace" => "a", "with" => "b"}]},
                 :agent
               )

      assert {:ok, %ChangeQuestion{base: nil, change: {:add, "Why?"}}} =
               Commands.parse_question(%{"why" => "w", "add" => " Why? "}, :person)

      assert {:ok, %ChangeQuestion{change: {:remove, "Why?"}}} =
               Commands.parse_question(%{"why" => "w", "remove" => " Why? "}, :person)

      assert {:error, {:invalid, :question_change, :missing}} = Commands.parse_question(%{"why" => "w"}, :person)
      assert {:error, {:invalid, :version, :missing}} = Commands.parse_restore(%{"why" => "w", "version" => "0"})
      assert {:ok, %RestoreDoc{version: 2}} = Commands.parse_restore(%{"why" => "w", "version" => "2"})
      assert {:ok, %DeleteDoc{deleted: false}} = Commands.parse_delete(%{"why" => "w"}, false)
    end

    test "the list's query, tag filter and cursor" do
      assert {:ok, %ListQuery{q: nil, tags: [], cursor: nil, prefix: false}} = Commands.parse_list(%{})

      assert {:ok, %ListQuery{q: "gate", tags: ["ops"], cursor: {5, 6}, prefix: true}} =
               Commands.parse_list(%{"q" => " gate", "tag" => "ops", "before" => "5_6", "prefix" => "1"})

      assert {:error, {:invalid, :search, :not_text}} = Commands.parse_list(%{"q" => ["a"]})
      assert {:error, {:invalid, :search, :nul}} = Commands.parse_list(%{"q" => "a\0b"})
      assert {:ok, %ListQuery{tags: ["ops", "ci"]}} = Commands.parse_list(%{"tag" => "ops,ci, ops"})
      assert {:error, {:invalid, :tag_filter, :format}} = Commands.parse_list(%{"tag" => "Bad"})
      tags = fn n -> %{"tag" => Enum.map_join(1..n, ",", &"t#{&1}")} end
      assert {:ok, %ListQuery{tags: [_ | _]}} = Commands.parse_list(tags.(16))
      assert {:error, {:invalid, :tag_filter, :too_many}} = Commands.parse_list(tags.(17))
      assert {:error, {:invalid, :cursor, :format}} = Commands.parse_list(%{"before" => "5"})
      refute Commands.prefix?(%{"prefix" => "1", "q" => "gate "})
      assert {:ok, 0} = Commands.offset(nil)
      assert {:error, {:invalid, :offset, :format}} = Commands.offset("10001")
    end

    test "how far a board's columns are read" do
      assert {:ok, %{}} == Commands.board_rows(nil)
      assert {:ok, %{"ticket:todo" => 70, "none" => 40}} == Commands.board_rows("ticket:todo:70,none:40")

      for bad <- [
            "ticket:todo",
            "70",
            "none:0",
            "none:-1",
            "none:x",
            "none:70,",
            "None:70",
            "none:99999",
            "none:7\n",
            ["none:7"]
          ],
          do: assert({bad, Commands.board_rows(bad)} == {bad, {:error, {:invalid, :rows, :format}}})
    end

    test "a list is counted only when it asks" do
      for {params, asks?} <- [
            {%{}, false},
            {%{"counts" => "1"}, true},
            {%{"counts" => "true"}, true},
            {%{"counts" => "0"}, false},
            {%{"counts" => ["1"]}, false}
          ] do
        assert Commands.counts?(params) == asks?, inspect(params)
      end
    end

    test "a board's column is a tag of the view's scope, or none" do
      plain =
        struct!(View,
          slug: "p",
          name: "P",
          tags: [],
          edited_days: nil,
          group_by: nil,
          sort: "recent",
          layout: "list",
          by: "",
          who: %{},
          at_ms: 0
        )

      board = %{plain | group_by: "status"}

      assert {:ok, nil} = Commands.column(plain, nil)
      assert {:error, {:invalid, :column, :no_group}} = Commands.column(plain, "ops")
      assert {:ok, {:none, "status"}} = Commands.column(board, "none")
      assert {:ok, {:tag, "status:todo"}} = Commands.column(board, "status:todo")
      assert {:error, {:invalid, :column, {:not_of, "status"}}} = Commands.column(board, "ops")
    end

    test "a tag, new or changed (a field left out keeps its value)" do
      assert {:ok, %NewTag{slug: "ops", color: "grey", position: nil}} =
               Commands.parse_new_tag(%{"slug" => "ops", "description" => "d"})

      tag = struct!(Tag, slug: "ops", description: "d", color: "red", position: 3, count: 0, by: %{}, at_ms: 0)

      assert {:ok, %NewTag{slug: "ops", color: "red", position: 3}} = Commands.parse_tag_change(%{}, tag)
      assert {:ok, %NewTag{position: nil}} = Commands.parse_tag_change(%{"position" => nil}, tag)
      assert {:error, {:invalid, :color, :unknown}} = Commands.parse_tag_change(%{"color" => "orange"}, tag)
    end
  end

  describe "decide, on the locked current version" do
    test "a save, an edit and a question's change never touch a deleted doc" do
      gone = version(%{deleted: true})
      save = %SaveDoc{base: 3, why: "w", fields: %{body: "b"}, thread: nil}
      edit = %EditDoc{base: 3, why: "w", edits: [{"gate", "tests"}], thread: nil}
      ask = %ChangeQuestion{why: "w", base: nil, change: {:add, "Why?"}, thread: nil}

      for {decide, command} <- [
            {&Commands.decide_save/2, save},
            {&Commands.decide_edit/2, edit},
            {&Commands.decide_question/2, ask}
          ] do
        assert {:error, {:conflict, :deleted}} = decide.(command, gone)
      end

      assert {:ok, %{body: "b", why: "w"}} = Commands.decide_save(save, version(%{}))
      assert {:ok, %{body: "Run the tests. x x", why: "w"}} = Commands.decide_edit(edit, version(%{}))

      assert {:error, {:invalid, :edits, {:matches, 1, 2}}} =
               Commands.decide_edit(%{edit | edits: [{"x", "y"}]}, version(%{}))
    end

    test "a question is added at the end, once; removed only when listed" do
      add = %ChangeQuestion{why: "w", base: nil, change: {:add, "Why?"}, thread: nil}
      assert {:ok, %{questions: ["How?", "Why?"]}} = Commands.decide_question(add, version(%{}))

      assert {:error, {:invalid, :question, :listed}} =
               Commands.decide_question(%{add | change: {:add, "How?"}}, version(%{}))

      assert {:error, {:invalid, :question, :not_listed}} =
               Commands.decide_question(%{add | change: {:remove, "Why?"}}, version(%{}))

      assert {:ok, %{questions: []}} = Commands.decide_question(%{add | change: {:remove, "How?"}}, version(%{}))

      full = version(%{questions: for(i <- 1..20, do: "Q#{i}?")})
      assert {:error, {:invalid, :questions, :too_many}} = Commands.decide_question(add, full)
    end

    test "a restore brings back an old version's words, its tags those still there, never the current one" do
      old = version(%{version: 1, title: "Old", tags: ["ops", "gone"], questions: []})
      restore = %RestoreDoc{why: "w", version: 1}

      assert {:ok, %{title: "Old", tags: ["ops"], deleted: false, questions: [], why: "w"}} =
               Commands.decide_restore(restore, old, version(%{deleted: true}), @known)

      assert {:error, {:invalid, :version, :current}} =
               Commands.decide_restore(restore, version(%{}), version(%{}), @known)
    end

    test "delete and undelete: every state of the doc" do
      cases = [
        # {deleted?, orientation, currently deleted} => the decision
        {true, true, false, {:error, {:conflict, :orientation}}},
        {true, true, true, {:error, {:conflict, :orientation}}},
        {true, false, true, {:error, {:conflict, :already_deleted}}},
        {true, false, false, {:ok, %{deleted: true, why: "w"}}},
        {false, false, false, {:error, {:conflict, :not_deleted}}},
        {false, true, false, {:error, {:conflict, :not_deleted}}},
        {false, false, true, {:ok, %{deleted: false, why: "w"}}},
        {false, true, true, {:ok, %{deleted: false, why: "w"}}}
      ]

      for {deleted, orientation, now, expected} <- cases do
        current = version(%{orientation: orientation, deleted: now})
        assert Commands.decide_delete(%DeleteDoc{why: "w", deleted: deleted}, current) == expected
      end
    end

    test "what a save's line in a thread says" do
      assert Commands.change_of(%{deleted: true}) == :deleted
      assert Commands.change_of(%{tags: ["ops"]}) == :retagged
      assert Commands.change_of(%{tags: ["ops"], body: "b"}) == :updated
      assert Commands.change_of(%{}) == :updated
    end
  end
end
