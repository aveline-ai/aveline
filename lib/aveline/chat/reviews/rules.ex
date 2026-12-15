defmodule Aveline.Chat.Reviews.Rules do
  @moduledoc """
  Pure: data in, data out. A person's review of a mock grid (docs/api.md,
  "A review of a grid"): the cells they picked, a note on any of them,
  and one comment on the whole, sent once as a message of theirs in the
  grid's thread.

  A review rides on a person's text message (its words a plain copy,
  `words/1`, so an agent that knows nothing of reviews can act on it, and
  the bell, unread counts and the list treat it as the message it is).
  It has the authority of a message from that person and no more: it is
  never an approval, whatever was picked (only a card is).

  What is refused, in this order (the first found is the one said): a
  target that is not a grid's message of the thread (not there); a body
  that is not a review; more items than a grid has images; then each
  item in the order sent (its shape, an image that is no cell of this
  grid, a cell named twice, its note, an item neither picked nor noted);
  the comment; a review that marks nothing and says nothing; words
  longer than a message may be.
  """

  alias Aveline.Chat.Reviews.Review
  alias Aveline.Chat.Reviews.Review.{Item, Target}
  alias Aveline.Chat.{Rules, Text}

  @doc "The most cells a review marks: the most images a grid has."
  @spec max_items() :: pos_integer()
  def max_items, do: Aveline.Chat.Grids.Rules.max_images()

  @doc "The longest note on a cell, in characters (one line of plain text)."
  @spec max_note() :: pos_integer()
  def max_note, do: 500

  @doc "The longest comment on the whole, in characters."
  @spec max_comment() :: pos_integer()
  def max_comment, do: 2000

  @typedoc "A review refused, as data (`Aveline.Chat.Refusal` says it)."
  @type refusal :: {:invalid, :review, Aveline.Chat.Refusal.review_reason()}

  @doc """
  The grid a review of message `target` in thread `thread_id` is of:
  `{:ok, grid}` only for a message that is there, in that thread, and
  carries a grid. Anything else is not there (the door's unknown answer:
  a message of another thread or one that is no grid reads as an id that
  names nothing, as another workspace's does).
  """
  @spec grid(Target.t() | nil, pos_integer()) :: {:ok, Target.grid()} | {:error, :not_found}
  def grid(%Target{thread_id: thread_id, grid: %{} = grid}, thread_id), do: {:ok, grid}
  def grid(%Target{}, _thread_id), do: {:error, :not_found}
  def grid(nil, _thread_id), do: {:error, :not_found}

  @doc """
  A review as a person sends it, of the grid on message `grid_message_id`:
  `%{"items" => [%{"image_id" => id, "picked" => bool?, "note" => text?}],
  "comment" => text?}`. Each item names a cell of this grid by its image,
  once; it is picked, noted (one line of plain text, `max_note/0`
  characters at most) or both. The comment (`max_comment/0`) may run over
  several lines. At least one item or a comment. `{:ok, %Review{}}`, its
  items in the order sent, each with its cell's indexes and names.
  """
  @spec check(term(), pos_integer(), Target.grid()) :: {:ok, Review.t()} | {:error, refusal()}
  def check(%{} = body, grid_message_id, grid) do
    with {:ok, raw} <- list(Map.get(body, "items")),
         {:ok, items} <- items(raw, grid),
         {:ok, comment} <- comment(Map.get(body, "comment")),
         review = %Review{grid_message_id: grid_message_id, items: items, comment: comment},
         :ok <- said(review),
         :ok <- fits(review) do
      {:ok, review}
    end
  end

  def check(_body, _grid_message_id, _grid), do: review(:shape)

  defp review(reason), do: {:error, {:invalid, :review, reason}}

  defp list(nil), do: {:ok, []}

  defp list(list) when is_list(list) do
    if length(list) > max_items(), do: review({:count, max_items()}), else: {:ok, list}
  end

  defp list(_), do: review(:shape)

  defp items(raw, grid) do
    raw
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {one, n}, {:ok, acc} ->
      case item(one, n, grid, acc) do
        {:ok, item} -> {:cont, {:ok, [item | acc]}}
        error -> {:halt, error}
      end
    end)
    |> case do
      {:ok, items} -> {:ok, Enum.reverse(items)}
      error -> error
    end
  end

  defp item(%{"image_id" => id} = raw, n, grid, earlier) when is_integer(id) and id > 0 do
    with {:ok, picked} <- picked(Map.get(raw, "picked"), n),
         {:ok, {variant, page, variant_name, page_name}} <- cell(grid, id, n),
         :ok <- once(earlier, id, n),
         {:ok, note} <- note(Map.get(raw, "note"), n),
         :ok <- marked(picked, note, n) do
      {:ok,
       %Item{
         variant: variant,
         page: page,
         variant_name: variant_name,
         page_name: page_name,
         file_id: id,
         picked: picked,
         note: note
       }}
    end
  end

  defp item(_raw, n, _grid, _earlier), do: review({:item, n, :shape})

  defp picked(nil, _n), do: {:ok, false}
  defp picked(flag, _n) when is_boolean(flag), do: {:ok, flag}
  defp picked(_, n), do: review({:item, n, :shape})

  # The cell this image stands in: only an image of THIS grid is one
  # (another message's, another workspace's, or none: not a cell).
  defp cell(grid, id, n) do
    with %{variant: v, page: p} <- Enum.find(grid.cells, &(&1.file_id == id)),
         variant when is_binary(variant) <- name_at(grid.variants, v),
         page when is_binary(page) <- name_at(grid.pages, p) do
      {:ok, {v, p, variant, page}}
    else
      _ -> review({:item, n, :not_a_cell})
    end
  end

  defp once(earlier, id, n) do
    if Enum.any?(earlier, &(&1.file_id == id)), do: review({:item, n, :twice}), else: :ok
  end

  defp note(nil, _n), do: {:ok, nil}

  # One line, so a note can never pass for another line of the words.
  defp note(raw, n) when is_binary(raw) do
    if Text.trim(Rules.newlines(raw)) == "" do
      {:ok, nil}
    else
      case Aveline.Line.check(raw, max_note()) do
        {:ok, words} -> {:ok, words}
        {:error, reason} -> review({:item, n, :note, reason})
      end
    end
  end

  defp note(_, n), do: review({:item, n, :note, :not_words})

  defp marked(false, nil, n), do: review({:item, n, :unmarked})
  defp marked(_picked, _note, _n), do: :ok

  defp comment(nil), do: {:ok, nil}

  defp comment(raw) when is_binary(raw) do
    words = raw |> Rules.newlines() |> Text.trim()

    cond do
      words == "" -> {:ok, nil}
      not String.valid?(words) or Text.contains?(words, <<0>>) -> review({:comment, :nul})
      Text.length(words) > max_comment() -> review({:comment, {:too_long, max_comment()}})
      true -> {:ok, words}
    end
  end

  defp comment(_), do: review({:comment, :not_words})

  defp said(%Review{items: [], comment: nil}), do: review(:empty)
  defp said(%Review{}), do: :ok

  # The words are a message's text: no longer than one may be.
  defp fits(%Review{} = review) do
    words = words(review)

    if Text.length(words) > Rules.max_text() or byte_size(words) > Rules.max_text_bytes(),
      do: review(:too_long),
      else: :ok
  end

  # ---------- Words for a reader that does not know reviews ----------

  @doc """
  A review as plain words, the message's own text: a first line naming
  the grid's message, then a line a cell marked ("Variant · Page:
  picked. the note"), then the comment after a blank line.
  """
  @spec words(Review.t()) :: String.t()
  def words(%Review{grid_message_id: id, items: items, comment: comment}) do
    head = "Review of the mocks in message #{id}"
    lines = Enum.map(items, &item_line/1)

    tail =
      case comment do
        nil -> []
        words -> ["", "Comment: " <> words]
      end

    Enum.join([head | lines] ++ tail, "\n")
  end

  @doc "One cell marked, in words: its names, then picked, the note, or both."
  @spec item_line(Item.t()) :: String.t()
  def item_line(%Item{variant_name: v, page_name: p} = item), do: v <> " · " <> p <> ": " <> mark(item)

  defp mark(%Item{picked: true, note: nil}), do: "picked."
  defp mark(%Item{picked: true, note: note}), do: "picked. " <> note
  defp mark(%Item{picked: false, note: note}) when is_binary(note), do: note

  defp name_at(names, i) when is_integer(i) and i >= 0, do: Enum.at(names, i)
  defp name_at(_names, _i), do: nil
end
