defmodule Aveline.ReviewsRulesTest do
  @moduledoc """
  A person's review of a mock grid (docs/api.md, "A review of a grid"),
  as tables over what the product says: what a review may be aimed at,
  what one holds, every refusal and the first one said when several
  apply, the caps at their edges, and the words an agent reads.
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.Reviews.Review
  alias Aveline.Chat.Reviews.Review.{Item, Target}
  alias Aveline.Chat.Reviews.Rules

  # Two variants by two pages, Bold · Settings missing; the files 11, 12, 13.
  @grid %{
    variants: ["Calm", "Bold"],
    pages: ["Home", "Settings"],
    cells: [
      %{variant: 0, page: 0, file_id: 11},
      %{variant: 1, page: 0, file_id: 12},
      %{variant: 0, page: 1, file_id: 13}
    ]
  }

  defp item(v, p, file, picked, note) do
    %Item{
      variant: v,
      page: p,
      variant_name: Enum.at(@grid.variants, v),
      page_name: Enum.at(@grid.pages, p),
      file_id: file,
      picked: picked,
      note: note
    }
  end

  defp refused(reason), do: {:error, {:invalid, :review, reason}}

  describe "what a review is aimed at" do
    test "only a grid's message of the thread named: anything else is not there" do
      rows = [
        # {the target as loaded, the thread in the path, the answer}
        {%Target{message_id: 5, thread_id: 7, grid: @grid}, 7, {:ok, @grid}},
        # The message is another thread's.
        {%Target{message_id: 5, thread_id: 8, grid: @grid}, 7, {:error, :not_found}},
        # A message of the thread that carries no grid (a text, a card).
        {%Target{message_id: 5, thread_id: 7, grid: nil}, 7, {:error, :not_found}},
        # Both wrong.
        {%Target{message_id: 5, thread_id: 8, grid: nil}, 7, {:error, :not_found}},
        # No such message in this workspace (another workspace's reads so too: the store is scoped).
        {nil, 7, {:error, :not_found}}
      ]

      for {target, thread_id, expected} <- rows do
        assert Rules.grid(target, thread_id) == expected, inspect({target, thread_id})
      end
    end

    test "a message's row becomes its target; none stays none" do
      assert Review.target(nil) == nil

      assert Review.target(%{id: 5, thread_id: 7, grid: @grid, body: "x"}) ==
               %Target{message_id: 5, thread_id: 7, grid: @grid}

      assert Review.target(%{id: 5, thread_id: 7, grid: nil}) == %Target{message_id: 5, thread_id: 7, grid: nil}
      assert Review.target(%{id: 5, thread_id: 7}) == %Target{message_id: 5, thread_id: 7, grid: nil}
    end
  end

  describe "what a review holds" do
    test "accepted: each row's body and the review it is" do
      rows = [
        # A pick alone.
        {%{"items" => [%{"image_id" => 11, "picked" => true}]}, [item(0, 0, 11, true, nil)], nil},
        # A note alone (picked left out is not picked).
        {%{"items" => [%{"image_id" => 12, "note" => "Too loud"}]}, [item(1, 0, 12, false, "Too loud")], nil},
        # Both, and a comment; the items stay in the order sent.
        {%{
           "items" => [
             %{"image_id" => 13, "picked" => true, "note" => "  This one  "},
             %{"image_id" => 11, "picked" => false, "note" => "Header too tall"}
           ],
           "comment" => "  Calm, overall.\r\nShip the first.  "
         }, [item(0, 1, 13, true, "This one"), item(0, 0, 11, false, "Header too tall")],
         "Calm, overall.\nShip the first."},
        # A comment alone: no items, items left out, items null.
        {%{"items" => [], "comment" => "Neither works yet."}, [], "Neither works yet."},
        {%{"comment" => "Neither works yet."}, [], "Neither works yet."},
        {%{"items" => nil, "comment" => "Neither works yet."}, [], "Neither works yet."},
        # A blank note is no note; a blank comment no comment.
        {%{"items" => [%{"image_id" => 11, "picked" => true, "note" => "   "}], "comment" => " \n "},
         [item(0, 0, 11, true, nil)], nil},
        {%{"items" => [%{"image_id" => 11, "picked" => true, "note" => nil}], "comment" => nil},
         [item(0, 0, 11, true, nil)], nil},
        # Keys the server does not know are ignored.
        {%{"items" => [%{"image_id" => 11, "picked" => true, "variant" => 5, "approve" => true}], "ref" => "deploy-x"},
         [item(0, 0, 11, true, nil)], nil}
      ]

      for {body, items, comment} <- rows do
        assert Rules.check(body, 40, @grid) == {:ok, %Review{grid_message_id: 40, items: items, comment: comment}},
               inspect(body)
      end
    end

    test "refused: each row's body and its reason" do
      pick = %{"image_id" => 11, "picked" => true}

      rows = [
        # Not a review at all.
        {nil, :shape},
        {"items", :shape},
        {[pick], :shape},
        {%{"items" => "11"}, :shape},
        {%{"items" => %{"image_id" => 11}}, :shape},
        # Nothing marked and nothing said.
        {%{}, :empty},
        {%{"items" => []}, :empty},
        {%{"items" => [], "comment" => "  "}, :empty},
        # An item's shape.
        {%{"items" => ["11"]}, {:item, 1, :shape}},
        {%{"items" => [%{"picked" => true}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => "11", "picked" => true}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => 11.0, "picked" => true}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => 0, "picked" => true}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => -11, "picked" => true}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => 11, "picked" => "yes"}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => 11, "picked" => 1}]}, {:item, 1, :shape}},
        {%{"items" => [pick, %{"image_id" => nil}]}, {:item, 2, :shape}},
        # An image that is no cell of this grid: another message's file,
        # another workspace's, one that names nothing.
        {%{"items" => [%{"image_id" => 14, "picked" => true}]}, {:item, 1, :not_a_cell}},
        {%{"items" => [pick, %{"image_id" => 999_999, "note" => "x"}]}, {:item, 2, :not_a_cell}},
        # A cell twice, however it is marked the second time.
        {%{"items" => [pick, pick]}, {:item, 2, :twice}},
        {%{"items" => [pick, %{"image_id" => 12, "picked" => true}, %{"image_id" => 11, "note" => "again"}]},
         {:item, 3, :twice}},
        # Neither picked nor noted.
        {%{"items" => [%{"image_id" => 11}]}, {:item, 1, :unmarked}},
        {%{"items" => [%{"image_id" => 11, "picked" => false}]}, {:item, 1, :unmarked}},
        {%{"items" => [%{"image_id" => 11, "picked" => false, "note" => " "}]}, {:item, 1, :unmarked}},
        # A note is one line of plain text.
        {%{"items" => [%{"image_id" => 11, "note" => 5}]}, {:item, 1, :note, :not_words}},
        {%{"items" => [%{"image_id" => 11, "note" => ["a"]}]}, {:item, 1, :note, :not_words}},
        {%{"items" => [%{"image_id" => 11, "note" => "one\ntwo"}]}, {:item, 1, :note, :multiline}},
        {%{"items" => [%{"image_id" => 11, "note" => "Calm · Home: picked.\r\nBold · Home: picked."}]},
         {:item, 1, :note, :multiline}},
        {%{"items" => [%{"image_id" => 11, "note" => "a" <> <<0>> <> "b"}]}, {:item, 1, :note, :nul}},
        {%{"items" => [%{"image_id" => 11, "note" => "a\tb"}]}, {:item, 1, :note, :controls}},
        {%{"items" => [%{"image_id" => 11, "note" => "a\u202Eb"}]}, {:item, 1, :note, :controls}},
        # A comment is text.
        {%{"items" => [pick], "comment" => 5}, {:comment, :not_words}},
        {%{"items" => [pick], "comment" => ["a"]}, {:comment, :not_words}},
        {%{"comment" => "a" <> <<0>>}, {:comment, :nul}}
      ]

      for {body, reason} <- rows do
        assert Rules.check(body, 40, @grid) == refused(reason), inspect(body)
      end
    end

    test "the first refusal found is the one said: the items in the order sent, each item's checks in theirs" do
      rows = [
        # Item 1's shape before item 2's cell.
        {%{"items" => [%{"picked" => true}, %{"image_id" => 14, "picked" => true}]}, {:item, 1, :shape}},
        # In one item: its shape (picked), then its cell, then twice, then its note, then unmarked.
        {%{"items" => [%{"image_id" => 14, "picked" => "x", "note" => "a\nb"}]}, {:item, 1, :shape}},
        {%{"items" => [%{"image_id" => 14, "note" => "a\nb"}]}, {:item, 1, :not_a_cell}},
        {%{"items" => [%{"image_id" => 11, "picked" => true}, %{"image_id" => 11, "note" => "a\nb"}]},
         {:item, 2, :twice}},
        {%{"items" => [%{"image_id" => 11, "picked" => false, "note" => "a\nb"}]}, {:item, 1, :note, :multiline}},
        # An item before the comment; the comment before "nothing said".
        {%{"items" => [%{"image_id" => 14, "picked" => true}], "comment" => 5}, {:item, 1, :not_a_cell}},
        {%{"items" => [], "comment" => 5}, {:comment, :not_words}},
        # Too many items before any of them is looked at.
        {%{"items" => List.duplicate("junk", 25)}, {:count, 24}}
      ]

      for {body, reason} <- rows do
        assert Rules.check(body, 40, @grid) == refused(reason), inspect(body)
      end
    end
  end

  describe "the caps, at their edges" do
    test "the caps are what the product says" do
      assert Rules.max_items() == 24
      assert Rules.max_note() == 500
      assert Rules.max_comment() == 2000
    end

    test "a note of 500 characters is taken, 501 refused; counted in characters, not bytes" do
      at = fn note -> Rules.check(%{"items" => [%{"image_id" => 11, "note" => note}]}, 40, @grid) end

      assert {:ok, %Review{items: [%Item{note: note}]}} = at.(String.duplicate("n", 500))
      assert String.length(note) == 500
      assert at.(String.duplicate("n", 501)) == refused({:item, 1, :note, {:too_long, 500}})
      assert {:ok, _} = at.(String.duplicate("é", 500))
      assert at.(String.duplicate("é", 501)) == refused({:item, 1, :note, {:too_long, 500}})
      # Its ends are trimmed before it is measured.
      assert {:ok, _} = at.("  " <> String.duplicate("n", 500) <> "  ")
    end

    test "a comment of 2,000 characters is taken, 2,001 refused" do
      at = fn comment -> Rules.check(%{"comment" => comment}, 40, @grid) end

      assert {:ok, %Review{comment: comment}} = at.(String.duplicate("c", 2000))
      assert String.length(comment) == 2000
      assert at.(String.duplicate("c", 2001)) == refused({:comment, {:too_long, 2000}})
      assert {:ok, _} = at.(String.duplicate("é", 2000))
      assert {:ok, _} = at.("\n" <> String.duplicate("c", 2000) <> "\n")
    end

    # Six variants by four pages, every cell: the files 100..123.
    defp full do
      %{
        variants: for(v <- 0..5, do: "V#{v}"),
        pages: for(p <- 0..3, do: "P#{p}"),
        cells: for(v <- 0..5, p <- 0..3, do: %{variant: v, page: p, file_id: 100 + v * 4 + p})
      }
    end

    test "24 items are taken (every cell of the biggest grid), 25 refused" do
      picks = for id <- 100..123, do: %{"image_id" => id, "picked" => true}

      assert {:ok, %Review{items: items}} = Rules.check(%{"items" => picks}, 40, full())
      assert length(items) == 24
      assert Enum.map(items, & &1.file_id) == Enum.to_list(100..123)

      assert Rules.check(%{"items" => picks ++ [%{"image_id" => 100, "picked" => true}]}, 40, full()) ==
               refused({:count, 24})
    end

    test "the words are a message's text: a review longer than a message may be is refused" do
      noted = fn n, length ->
        for id <- Enum.take(100..123, n), do: %{"image_id" => id, "note" => String.duplicate("n", length)}
      end

      # 15 notes of 500 are 7,500 characters of notes and under 8,000 with their names.
      assert {:ok, review} = Rules.check(%{"items" => noted.(15, 500)}, 40, full())
      assert String.length(Rules.words(review)) <= 8000

      # 16 are over, as are 24 with a full comment.
      assert Rules.check(%{"items" => noted.(16, 500)}, 40, full()) == refused(:too_long)

      assert Rules.check(%{"items" => noted.(24, 500), "comment" => String.duplicate("c", 2000)}, 40, full()) ==
               refused(:too_long)

      # At the edge exactly. The words are the first line (33 characters
      # for message 40), a line break and "V0 · P0: " (10) before each
      # note, and a blank line and "Comment: " (11) before the comment:
      # 33 + 15 * 510 + 11 + 306 = 8,000.
      edge = fn comment -> %{"items" => noted.(15, 500), "comment" => String.duplicate("c", comment)} end

      assert {:ok, at_edge} = Rules.check(edge.(306), 40, full())
      assert String.length(Rules.words(at_edge)) == 8000
      assert Rules.check(edge.(307), 40, full()) == refused(:too_long)
    end
  end

  describe "the words an agent reads" do
    defp words(items, comment), do: Rules.words(%Review{grid_message_id: 41, items: items, comment: comment})

    test "a first line naming the grid's message, a line a cell, then the comment" do
      rows = [
        # Pick only.
        {[item(0, 0, 11, true, nil)], nil, "Review of the mocks in message 41\nCalm · Home: picked."},
        # A note only.
        {[item(1, 0, 12, false, "Too loud")], nil, "Review of the mocks in message 41\nBold · Home: Too loud"},
        # Both.
        {[item(0, 1, 13, true, "This one")], nil,
         "Review of the mocks in message 41\nCalm · Settings: picked. This one"},
        # Several, in order, with a comment after a blank line.
        {[item(0, 0, 11, true, nil), item(1, 0, 12, false, "Too loud")], "Calm, overall.",
         "Review of the mocks in message 41\nCalm · Home: picked.\nBold · Home: Too loud\n\nComment: Calm, overall."},
        # A comment alone, over two lines.
        {[], "First.\nSecond.", "Review of the mocks in message 41\n\nComment: First.\nSecond."}
      ]

      for {items, comment, expected} <- rows do
        assert words(items, comment) == expected
      end
    end

    test "names with odd characters are written as they are" do
      odd = %Item{
        variant: 0,
        page: 0,
        variant_name: "A · B: picked.",
        page_name: "<b>50% \"off\"</b> 🙂 #12 @ann",
        file_id: 11,
        picked: true,
        note: "**bold** `code` #doc:plan"
      }

      assert Rules.item_line(odd) == "A · B: picked. · <b>50% \"off\"</b> 🙂 #12 @ann: picked. **bold** `code` #doc:plan"
      assert words([odd], nil) == "Review of the mocks in message 41\n" <> Rules.item_line(odd)
    end

    test "every accepted review's words have one line a cell and name its message" do
      body = %{
        "items" => [
          %{"image_id" => 13, "picked" => true, "note" => "This one"},
          %{"image_id" => 12, "note" => "Too loud"},
          %{"image_id" => 11, "picked" => true}
        ],
        "comment" => "Done."
      }

      {:ok, review} = Rules.check(body, 77, @grid)

      assert String.split(Rules.words(review), "\n") == [
               "Review of the mocks in message 77",
               "Calm · Settings: picked. This one",
               "Bold · Home: Too loud",
               "Calm · Home: picked.",
               "",
               "Comment: Done."
             ]
    end
  end
end
