defmodule Aveline.Chat.Reviews.Rules do
  @moduledoc """
  Pure: data in, data out. A person's review of a mock grid (docs/api.md,
  "A review of a grid"): the cells they picked, a note on any of them,
  and one comment on the whole, sent once as a message of theirs in the
  grid's thread.

  A review rides on a person's text message (its words a plain copy,
  `words/1`, so an agent that knows nothing of reviews can act on it, and
  the bell, unread counts and the list treat it as the message it is).
  A grid that asks only for a look (`ask: :look`) takes notes and a
  comment and no pick: an item sent picked is refused, never dropped in
  silence, and its words say nothing of picking (`words/1`).

  It has the authority of a message from that person and no more: it is
  never an approval, whatever was picked (only a card is). In its words
  the variant and page names are the grid author's, not the reviewer's:
  only the mark, the note and the comment are the reviewer's.

  What is refused, in this order (the first found is the one said): a
  target that is not a grid's message of the thread (not there); a body
  that is not a review; more items than a grid has images; then each
  item in the order sent (its shape, an image that is no cell of this
  grid, a cell named twice, its note, an item neither picked nor noted);
  of a grid that asks only for a look, the first item picked;
  the comment; the draft's id; a review that marks nothing and says
  nothing; words longer than a message may be (`Rules.max_text/0`
  characters, `Rules.max_text_bytes/0` bytes: the bound that also holds
  every name, note and comment to what the database stores).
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
  several lines. At least one item or a comment. `"draft_id"` (8 to 64
  of `A-Za-z0-9_-`) is the sender's client's id for the draft. `{:ok, %Review{}}`, its
  items in the order sent, each with its cell's indexes and names.
  """
  @spec check(term(), pos_integer(), Target.grid()) :: {:ok, Review.t()} | {:error, refusal()}
  def check(%{} = body, grid_message_id, grid) do
    ask = Map.get(grid, :ask, :pick)

    with {:ok, raw} <- list(Map.get(body, "items")),
         {:ok, items} <- items(raw, grid),
         :ok <- asked(ask, items),
         {:ok, comment} <- comment(Map.get(body, "comment")),
         {:ok, draft_id} <- draft_id(Map.get(body, "draft_id")),
         review = %Review{
           grid_message_id: grid_message_id,
           items: items,
           comment: comment,
           draft_id: draft_id,
           whole: whole(grid, items),
           ask: ask
         },
         :ok <- said(review),
         :ok <- fits(review) do
      {:ok, review}
    end
  end

  def check(_body, _grid_message_id, _grid), do: review(:shape)

  @doc """
  The variants picked whole, by index, in the grid's order: every page
  the variant has (a missing cell is no page of it) is among `items` and
  picked. One of a single page is not one of them: its cell's own line
  says as much, and which page.
  """
  @spec whole(Target.grid(), [Item.t()]) :: [non_neg_integer()]
  def whole(grid, items) do
    picked = for %Item{picked: true, file_id: id} <- items, into: MapSet.new(), do: id

    for {v, [_, _ | _] = ids} <- grid.cells |> Enum.group_by(& &1.variant, & &1.file_id) |> Enum.sort(),
        Enum.all?(ids, &MapSet.member?(picked, &1)),
        do: v
  end

  defp review(reason), do: {:error, {:invalid, :review, reason}}

  # A grid that asks only for a look: no item is picked.
  defp asked(:look, items) do
    items
    |> Enum.with_index(1)
    |> Enum.find_value(:ok, fn
      {%Item{picked: true}, n} -> review({:item, n, :no_pick})
      _ -> nil
    end)
  end

  defp asked(_pick, _items), do: :ok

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
         :ok <- marked(picked, note, n, Map.get(grid, :ask, :pick)) do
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

  # An item says something: a pick or a note; of a grid that asks only
  # for a look, a note (told as such: nothing there is to be picked).
  defp marked(false, nil, n, :look), do: review({:item, n, :unnoted})
  defp marked(false, nil, n, _pick), do: review({:item, n, :unmarked})
  defp marked(_picked, _note, _n, _ask), do: :ok

  # What a comment may not hold: what `Aveline.Line` refuses in a name or
  # a note (the controls, a tab among them, the line and paragraph
  # separators, the bidirectional marks and overrides), less the line
  # feed. So LF alone ends a comment's line (CRLF and a lone CR are made
  # LF first, as in any message), and nothing inside a line can break it
  # or reorder it for a reader: the count `words/1` announces is the
  # count anyone sees.
  @comment_controls ~r/[\x{0000}-\x{0009}\x{000B}-\x{001F}\x{007F}-\x{009F}\x{2028}\x{2029}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}]/u

  defp comment(nil), do: {:ok, nil}

  defp comment(raw) when is_binary(raw) do
    words = raw |> Rules.newlines() |> Text.trim()

    cond do
      words == "" -> {:ok, nil}
      not String.valid?(words) or Text.contains?(words, <<0>>) -> review({:comment, :nul})
      Regex.match?(@comment_controls, words) -> review({:comment, :controls})
      Text.length(words) > max_comment() -> review({:comment, {:too_long, max_comment()}})
      true -> {:ok, words}
    end
  end

  defp comment(_), do: review({:comment, :not_words})

  # The sender's client's own id for the draft: what makes a retry the
  # same review and not a second one.
  defp draft_id(nil), do: {:ok, nil}

  defp draft_id(id) when is_binary(id) do
    if Regex.match?(~r/\A[A-Za-z0-9_-]{8,64}\z/, id), do: {:ok, id}, else: review(:draft_id)
  end

  defp draft_id(_), do: review(:draft_id)

  defp said(%Review{items: [], comment: nil, ask: :look}), do: review(:nothing_said)
  defp said(%Review{items: [], comment: nil}), do: review(:empty)
  defp said(%Review{}), do: :ok

  # The words are a message's text: no longer than one may be.
  defp fits(%Review{} = review) do
    words = words(review)

    if Text.length(words) > Rules.max_text() or byte_size(words) > Rules.max_text_bytes(),
      do: review(:too_long),
      else: :ok
  end

  # ---------- A draft sent again ----------

  @doc """
  Whether a request is the review that already stands for its draft:
  `standing` is the message this sender's `draft_id` already posted (its
  `thread_id`, and its `review` as stored: `grid_message_id`, `comment`,
  `items`), or nil. It is the same review only if it is in this thread,
  of this grid's message, with the same comment and the same items in
  the same order (each cell's variant and page, its pick, its note):
  the structure as stored, compared field by field, so nothing that
  differs can pass for the same. Then `:ok`: the door answers with the
  standing message. Anything else is a draft already sent, and refused.
  """
  @spec repeat(Review.t(), pos_integer(), map() | nil) :: :ok | {:error, {:conflict, :draft_sent}}
  def repeat(%Review{} = review, thread_id, %{thread_id: thread_id, review: %{} = stood}) do
    cell = &{&1.variant, &1.page, &1.picked, &1.note}

    if stood.grid_message_id == review.grid_message_id and stood.comment == review.comment and
         Enum.map(stood.items, cell) == Enum.map(review.items, cell),
       do: :ok,
       else: {:error, {:conflict, :draft_sent}}
  end

  def repeat(%Review{}, _thread_id, _standing), do: {:error, {:conflict, :draft_sent}}

  # ---------- Words for a reader that does not know reviews ----------

  @doc """
  A review as plain words, the message's own text, in a grammar no name,
  note or comment can bend (three hands write into it: the grid's author
  its names, the reviewer the marks, the notes and the comment):

      Review of the mocks in message 41
      1. picked | variant: "Calm modern" | all 10 pages
      2. picked | cell: "Calm modern" / "Home" | note: "Love the header"
      3. not picked | cell: "Arcade" / "Home" | note: "Too loud"
      4. picked | cell: "Paper" / "Settings" | no note
      Comment (the reviewer's words, 2 lines):
      > Calm, and this one page of Paper.
      > Nothing of Arcade.

    * the first line names the grid's message;
    * then the numbered lines, from 1, **the mark first** (`picked` or
      `not picked`), each of one of two kinds:
        * `variant:`, a variant picked whole (`whole/2`): its name, then
          `all N pages`, N being how many pages it has. These come first,
          in the grid's order. Its pages have no line of their own, but
          for those with a note;
        * `cell:`, one cell: the variant's name, then the page's, then the
          reviewer's note or `no note`. In the order sent. One of a variant
          picked whole is there for its note (and says `picked`, as it is);
    * the names are **the grid author's words**; every name and note is
      quoted (`quoted/1`): inside the quotes a backslash is `\\\\` and a
      quote is `\\"`, nothing else is changed, and a name or a note is one
      line; so a quoted string ends at its first unescaped quote, and
      nothing inside one can end the line's field, pass for the other
      kind of line, or start another line;
    * the comment, if any, comes last: a line saying how many lines it
      has, then exactly that many, each after `> `. Whatever a comment's
      line says, it is a comment's line: it cannot be a numbered line
      (they come before the comment's head, and each starts with its
      number) or a second head (the count has been said).

  Read by that grammar beside the grid, the words give back exactly the
  picks, the notes and the comment. Alone they do not name the pages of
  a variant picked whole: the `review` field lists every cell.

  Of a grid that asked only for a look (`ask: :look`) nothing was picked
  or left unpicked, so the words say neither: another first line, and
  each numbered line a `cell:` with its note and no mark. The comment is
  as above.

      Notes on the pictures in message 41
      1. cell: "After" / "Phone" | note: "The x is hard to hit"
  """
  @spec words(Review.t()) :: String.t()
  def words(%Review{grid_message_id: id, items: items, comment: comment, ask: :look}) do
    head = "Notes on the pictures in message #{id}"
    lines = items |> Enum.with_index(1) |> Enum.map(fn {item, n} -> note_line(n, item) end)
    Enum.join([head | lines] ++ comment_lines(comment), "\n")
  end

  def words(%Review{grid_message_id: id, items: items, comment: comment, whole: whole}) do
    head = "Review of the mocks in message #{id}"
    said = Enum.reject(items, &(&1.variant in whole and &1.note == nil))
    wholes = Enum.map(whole, fn v -> Enum.filter(items, &(&1.variant == v)) end)

    lines =
      Enum.with_index(wholes ++ said, 1)
      |> Enum.map(fn
        {%Item{} = item, n} -> item_line(n, item)
        {[_ | _] = cells, n} -> whole_line(n, cells)
      end)

    Enum.join([head | lines] ++ comment_lines(comment), "\n")
  end

  @doc "A variant picked whole, in words, from its cells: the number, the mark, its name quoted, how many pages."
  @spec whole_line(pos_integer(), [Item.t()]) :: String.t()
  def whole_line(n, [%Item{variant_name: v} | _] = cells),
    do: "#{n}. picked | variant: #{quoted(v)} | all #{length(cells)} pages"

  @doc "Item `n` in words: its number, the mark, the cell's names quoted, the note quoted or `no note`."
  @spec item_line(pos_integer(), Item.t()) :: String.t()
  def item_line(n, %Item{variant_name: v, page_name: p, picked: picked, note: note}) do
    mark = if picked, do: "picked", else: "not picked"
    said = if note, do: "note: " <> quoted(note), else: "no note"
    "#{n}. #{mark} | cell: #{quoted(v)} / #{quoted(p)} | #{said}"
  end

  @doc "Item `n` of a grid that asked for a look: its number, the cell's names quoted, the note quoted."
  @spec note_line(pos_integer(), Item.t()) :: String.t()
  def note_line(n, %Item{variant_name: v, page_name: p, note: note}),
    do: "#{n}. cell: #{quoted(v)} / #{quoted(p)} | note: #{quoted(note)}"

  @doc """
  Words between double quotes: a backslash doubled, a double quote after
  a backslash, everything else as it is. One line in, one line out.
  """
  @spec quoted(String.t()) :: String.t()
  def quoted(words) do
    inner = words |> String.replace("\\", "\\\\") |> String.replace("\"", "\\\"")
    "\"" <> inner <> "\""
  end

  defp comment_lines(nil), do: []

  defp comment_lines(comment) do
    lines = String.split(comment, "\n")
    count = length(lines)
    head = "Comment (the reviewer's words, #{count} #{if count == 1, do: "line", else: "lines"}):"
    [head | Enum.map(lines, &("> " <> &1))]
  end

  defp name_at(names, i) when is_integer(i) and i >= 0, do: Enum.at(names, i)
  defp name_at(_names, _i), do: nil
end
