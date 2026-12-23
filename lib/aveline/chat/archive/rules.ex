defmodule Aveline.Chat.Archive.Rules do
  @moduledoc """
  Pure: data in, data out. The archive card (docs/api.md, "The archive
  card"): a person asks whether a thread is ready to archive ("Archive?"),
  or the agent offers; the agent answers with a summary of what the
  thread did and the questions it answers (ready), or with what is still
  open (not ready); a person's tap archives the thread and keeps the
  summary and the questions as the thread's record, or leaves it open.

  The card rides on a text message (its words a plain copy, so a client
  that does not know the card still reads it). **It is never an approval**:
  no agent archives a thread, and a tap here approves nothing but the
  archiving of this one thread (`Aveline.Cards.Rules` is the only
  approval, and knows nothing of this card).

  The state machine (`decide/4`):

      checking  --agent: fill-->                ready | not_ready
      ready | not_ready  --agent: fill-->       ready | not_ready
      checking | ready | not_ready  --agent: withdraw-->  withdrawn
      ready      --tap archive-->   archived (the record kept)
      not_ready  --tap archive-->   archived (no summary: "Archive anyway")
      checking   --tap archive-->   archived, only once no agent has answered
                                    for `stale_ms/0` ("Archive without a summary")
      ready | not_ready  --tap keep-->  kept      ("Not yet", "Keep open")
      checking           --tap keep-->  cancelled ("Cancel")

  Archive is for whoever may archive the thread (its maker and every
  owner); keep is theirs too, and the asker's. Anyone else is told it is
  not there. A closed card (archived, kept, cancelled, withdrawn) takes
  nothing more.
  """

  alias Aveline.Chat.Archive.Card
  alias Aveline.Chat.Archive.Card.{Edit, Fill}
  alias Aveline.Line

  @typedoc "Who acts: an agent that may write in the thread, or a person (whether they may archive the thread)."
  @type caller :: :agent | {:person, String.t(), boolean()}
  @type action :: {:fill, :ready | :not_ready} | :withdraw | :archive | :keep
  @type effect ::
          {:fill, :ready | :not_ready}
          | :withdraw
          | {:archive, :record | :bare}
          | {:close, :kept | :cancelled}
  @type refusal :: :not_found | :closed | :checking

  @typedoc "A body refused, as data (`Aveline.Chat.Refusal` says it)."
  @type reason ::
          :shape
          | :both
          | :edit_shape
          | {:summary, Line.reason() | :not_words}
          | :questions
          | {:question, pos_integer(), Line.reason() | :not_words | :twice}
          | :open
          | {:open, pos_integer(), Line.reason() | :not_words}
          | :answer

  @doc "The most characters of a summary; questions a record holds; characters of one."
  @spec max_summary() :: pos_integer()
  def max_summary, do: 600
  @spec max_questions() :: pos_integer()
  def max_questions, do: 8
  @spec max_question() :: pos_integer()
  def max_question, do: 160

  @doc "The most open things a card that is not ready lists; characters of one."
  @spec max_open() :: pos_integer()
  def max_open, do: 5
  @spec max_open_item() :: pos_integer()
  def max_open_item, do: 160

  @doc "How long a card may wait for an agent before a person may archive without a summary."
  @spec stale_ms() :: pos_integer()
  def stale_ms, do: 600_000

  @doc "Cards an agent fills or offers an hour."
  @spec per_hour() :: pos_integer()
  def per_hour, do: 30

  @doc "Whether a card may still be filled, withdrawn or tapped."
  @spec live?(Card.state()) :: boolean()
  def live?(state) when state in [:checking, :ready, :not_ready], do: true
  def live?(state) when state in [:archived, :kept, :cancelled, :withdrawn], do: false

  # ---------- Decide ----------

  @doc """
  What `caller` doing `action` to `card` at `now_ms` comes to, or why not.
  """
  @spec decide(Card.t(), action(), caller(), integer()) :: {:ok, effect()} | {:error, refusal()}
  def decide(%Card{state: state}, {:fill, to}, :agent, _now_ms) when to in [:ready, :not_ready],
    do: if(live?(state), do: {:ok, {:fill, to}}, else: {:error, :closed})

  def decide(%Card{state: state}, :withdraw, :agent, _now_ms),
    do: if(live?(state), do: {:ok, :withdraw}, else: {:error, :closed})

  # No agent archives, keeps open or cancels: only a person's tap does.
  def decide(%Card{}, action, :agent, _now_ms) when action in [:archive, :keep], do: {:error, :not_found}

  def decide(%Card{}, :archive, {:person, _id, false}, _now_ms), do: {:error, :not_found}

  def decide(%Card{state: :ready}, :archive, {:person, _id, true}, _now_ms), do: {:ok, {:archive, :record}}
  def decide(%Card{state: :not_ready}, :archive, {:person, _id, true}, _now_ms), do: {:ok, {:archive, :bare}}

  def decide(%Card{state: :checking, asked_ms: asked_ms}, :archive, {:person, _id, true}, now_ms),
    do: if(stale?(asked_ms, now_ms), do: {:ok, {:archive, :bare}}, else: {:error, :checking})

  def decide(%Card{state: state, asked_by: asked_by}, :keep, {:person, id, manage?}, _now_ms) do
    cond do
      not (manage? or (asked_by != nil and asked_by == id)) -> {:error, :not_found}
      state == :checking -> {:ok, {:close, :cancelled}}
      state in [:ready, :not_ready] -> {:ok, {:close, :kept}}
      true -> {:error, :closed}
    end
  end

  def decide(%Card{state: state}, :archive, {:person, _id, true}, _now_ms)
      when state in [:archived, :kept, :cancelled, :withdrawn],
      do: {:error, :closed}

  # A person fills or withdraws nothing: those are the agent's.
  def decide(%Card{}, action, {:person, _id, _manage?}, _now_ms) when action == :withdraw or is_tuple(action),
    do: {:error, :not_found}

  @doc "Whether a card made at `asked_ms` has waited `stale_ms/0` for an agent by `now_ms`."
  @spec stale?(integer(), integer()) :: boolean()
  def stale?(asked_ms, now_ms), do: now_ms - asked_ms >= stale_ms()

  # ---------- Parse ----------

  @doc """
  An agent's answer: `%{"summary" => text, "questions" => [text]}` (ready)
  or `%{"not_ready" => true, "open" => [text]}` (1 to `max_open/0` open
  things). A summary is one line of 1 to `max_summary/0` characters; up
  to `max_questions/0` questions, each one line of 1 to `max_question/0`,
  no two the same.
  """
  @spec parse_fill(term()) :: {:ok, Fill.t()} | {:error, {:invalid, :archive, reason()}}
  def parse_fill(%{"not_ready" => true} = body) do
    with :ok <- only(body, ["summary", "questions"]),
         {:ok, open} <- lines(body["open"], 1, max_open(), max_open_item(), :open),
         do: {:ok, %Fill{state: :not_ready, summary: nil, questions: [], open: open}}
  end

  def parse_fill(%{"summary" => summary} = body) do
    with :ok <- ready_flag(Map.get(body, "not_ready")),
         :ok <- only(body, ["open"]),
         {:ok, summary} <- summary(summary),
         {:ok, questions} <- questions(Map.get(body, "questions", [])),
         do: {:ok, %Fill{state: :ready, summary: summary, questions: questions, open: []}}
  end

  def parse_fill(_body), do: refuse(:shape)

  @doc """
  A person's change of a record: `%{"summary" => text | "", "questions" =>
  [text], "at" => ms | nil}`. An empty summary is none. `at` is when the
  record they are rewriting was written (its `written.at_ms` as their
  page drew it; nil: nobody had written one): the store refuses a save
  over a record written since.
  """
  @spec parse_edit(term()) :: {:ok, Edit.t()} | {:error, {:invalid, :archive, reason()}}
  def parse_edit(%{"summary" => summary, "questions" => questions, "at" => at})
      when is_binary(summary) and (is_nil(at) or (is_integer(at) and at >= 0)) do
    with {:ok, summary} <- if(blank?(summary), do: {:ok, nil}, else: summary(summary)),
         {:ok, questions} <- questions(questions),
         do: {:ok, %Edit{summary: summary, questions: questions, at: at}}
  end

  def parse_edit(_body), do: refuse(:edit_shape)

  @doc "A person's tap: `%{\"answer\" => \"archive\" | \"keep\"}`."
  @spec parse_answer(term()) :: {:ok, :archive | :keep} | {:error, {:invalid, :archive, :answer} | :not_a_request}
  def parse_answer(%{"answer" => "archive"}), do: {:ok, :archive}
  def parse_answer(%{"answer" => "keep"}), do: {:ok, :keep}
  def parse_answer(%{"answer" => _}), do: refuse(:answer)
  def parse_answer(_body), do: {:error, :not_a_request}

  defp refuse(reason), do: {:error, {:invalid, :archive, reason}}

  # A ready answer says nothing of `not_ready`, or says false.
  defp ready_flag(flag) when flag in [nil, false], do: :ok
  defp ready_flag(_flag), do: refuse(:shape)

  # A card says one thing: ready (a summary, questions) or not ready
  # (what is open). The other's fields with it would be dropped unsaid,
  # so they are refused; nothing and an empty list are no field.
  defp only(body, others) do
    if Enum.all?(others, &(Map.get(body, &1) in [nil, []])), do: :ok, else: refuse(:both)
  end

  defp blank?(text), do: String.trim(text) == ""

  defp summary(raw) when is_binary(raw) do
    with {:error, reason} <- Line.check(raw, max_summary()), do: refuse({:summary, reason})
  end

  defp summary(_raw), do: refuse({:summary, :not_words})

  defp questions(list) do
    with {:ok, questions} <- lines(list, 0, max_questions(), max_question(), :question) do
      folded = Enum.map(questions, &String.downcase/1)

      case Enum.find_index(folded, fn q -> Enum.count(folded, &(&1 == q)) > 1 end) do
        nil -> {:ok, questions}
        at -> refuse({:question, at + 1, :twice})
      end
    end
  end

  # `least` to `most` one-line texts of at most `max` characters each.
  defp lines(list, least, most, max, what) when is_list(list) and length(list) >= least and length(list) <= most do
    list
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {raw, n}, {:ok, acc} ->
      case line(raw, max) do
        {:ok, words} -> {:cont, {:ok, [words | acc]}}
        {:error, reason} -> {:halt, refuse({what, n, reason})}
      end
    end)
    |> case do
      {:ok, found} -> {:ok, Enum.reverse(found)}
      error -> error
    end
  end

  defp lines(_list, _least, _most, _max, :question), do: refuse(:questions)
  defp lines(_list, _least, _most, _max, :open), do: refuse(:open)

  defp line(raw, max) when is_binary(raw), do: Line.check(raw, max)
  defp line(_raw, _max), do: {:error, :not_words}

  # ---------- Words ----------

  @doc "What the asking person's message says (the chip's own words)."
  @spec request_words() :: String.t()
  def request_words, do: "Archive?"

  @doc """
  The plain copy an agent's card's message carries, for a client that does
  not know the card (and the list's preview).
  """
  @spec words(Fill.t()) :: String.t()
  def words(%Fill{state: :ready, summary: summary, questions: []}), do: "Ready to archive.\n\n" <> summary

  def words(%Fill{state: :ready, summary: summary, questions: questions}),
    do: "Ready to archive.\n\n" <> summary <> "\n\nQuestions this thread answers:\n" <> bullets(questions)

  def words(%Fill{state: :not_ready, open: open}), do: "Not ready to archive yet. Still open:\n" <> bullets(open)

  defp bullets(lines), do: Enum.map_join(lines, "\n", &("- " <> &1))

  @doc """
  What the archiver's message says when the bar's plain button archives a
  thread whose card was live: the line the agent hears (`archive_answer`,
  outcome `archived_from_bar`).
  """
  @spec bar_words() :: String.t()
  def bar_words, do: "Archived this thread"

  @doc """
  What the agent is told became of a card a person closed: `archived`,
  `kept` or `cancelled` (their tap), or `archived_from_bar`: nobody
  tapped it, the thread was archived with its bar's button.
  """
  @spec outcome(String.t(), boolean()) :: String.t()
  def outcome("cancelled", false), do: "archived_from_bar"
  def outcome(state, _tapped?), do: state

  @doc "What a person's tap says, as its message: the button's own words in the state it was pressed in."
  @spec tap_words(:checking | :ready | :not_ready, :archive | :keep) :: String.t()
  def tap_words(:ready, :archive), do: "Archive"
  def tap_words(:not_ready, :archive), do: "Archive anyway"
  def tap_words(:checking, :archive), do: "Archive without a summary"
  def tap_words(:ready, :keep), do: "Not yet"
  def tap_words(:not_ready, :keep), do: "Keep open"
  def tap_words(:checking, :keep), do: "Cancel"
end
