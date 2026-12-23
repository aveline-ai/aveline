defmodule Aveline.Chat.ThreadSearch.Rules do
  @moduledoc """
  Pure: data in, data out. Searching the threads (docs/api.md, "Searching
  the threads"): what a door's parameters ask, what a found thread says
  it matched, and how the questions threads answer sit among the docs'.

  The words of a search, its marks and its bounds are the docs search's
  (`Aveline.Docs.SearchRules`: 200 characters, sixteen words, every word
  then any word, the unfinished last word as a prefix; marks as parts
  whose odd places are the matched words). What is searched is a thread's
  title and its record: the summary and the questions it answers. No
  message's words are searched, so an aside never is.
  """

  alias Aveline.Docs.SearchRules

  defmodule Asked do
    @moduledoc "A list or a search as asked: the words (nil: none), which threads, the last word as a prefix."
    @enforce_keys [:q, :which, :prefix]
    defstruct [:q, :which, :prefix]

    @type t :: %__MODULE__{q: String.t() | nil, which: :open | :archived | :all, prefix: boolean()}
  end

  defmodule Found do
    @moduledoc """
    A thread a search found: where any word sits (`matched_in`, of
    "question", "title", "summary"), its title and its summary as parts
    (the summary nil when it has none), and the questions that hold a
    word, each as parts.
    """
    @enforce_keys [:thread_id, :matched_in, :title, :summary, :questions]
    defstruct [:thread_id, :matched_in, :title, :summary, :questions]

    @type t :: %__MODULE__{
            thread_id: integer(),
            matched_in: [String.t()],
            title: [String.t()],
            summary: [String.t()] | nil,
            questions: [[String.t()]]
          }
  end

  @type reason :: {:search, :too_long | :not_text | :nul}

  @results 20
  @questions 20

  @doc "The most threads a search answers with."
  @spec results() :: pos_integer()
  def results, do: @results

  @doc "The most questions `doc-questions?q=` answers with, docs' and threads' together."
  @spec questions() :: pos_integer()
  def questions, do: @questions

  @doc "Each caller's thread searches a minute (people and agents alike): the docs search's number, counted apart."
  @spec per_minute() :: pos_integer()
  def per_minute, do: SearchRules.per_minute()

  @doc """
  Which threads `archived=` names: none said the open ones, `1` the
  archived, `all` both. Anything else is the open ones, as the list has
  always read it.
  """
  @spec which(term()) :: :open | :archived | :all
  def which("1"), do: :archived
  def which("all"), do: :all
  def which(_), do: :open

  @doc """
  `?q=&archived=&prefix=` as asked. `q` empty or absent is no search
  (`q: nil`); one too long, not text or with a NUL is refused.
  """
  @spec parse(map()) :: {:ok, Asked.t()} | {:error, reason()}
  def parse(params) when is_map(params) do
    case SearchRules.query(params["q"]) do
      {:ok, q} ->
        {:ok,
         %Asked{
           q: q,
           which: which(params["archived"]),
           prefix: q != nil and params["prefix"] in ["1", "true"] and not String.match?(params["q"], ~r/\s$/u)
         }}

      {:error, {:invalid, :search, why}} ->
        {:error, {:search, why}}
    end
  end

  @doc """
  A found thread from what the database marked: `marked` is `%{thread_id,
  in_question, in_title, in_summary, title, summary, snippet, questions}`,
  the last four the marked texts (`summary` the whole summary or nil,
  `snippet` the marked words around a match in it or nil).
  """
  @spec found(map()) :: Found.t()
  def found(%{thread_id: id} = m) do
    %Found{
      thread_id: id,
      matched_in:
        for({name, true} <- [{"question", m.in_question}, {"title", m.in_title}, {"summary", m.in_summary}], do: name),
      title: SearchRules.parts(m.title, 200),
      summary: summary_parts(m.summary, if(m.in_summary, do: m.snippet)),
      questions: Enum.map(m.questions, &SearchRules.parts(&1, 400))
    }
  end

  @doc """
  A summary as a found row shows it: with no match in it, its beginning
  (one plain part, cut as a snippet is); with one, the marked words the
  database gave (`snippet`: a short summary whole, a longer one's words
  around the match), an ellipsis where the summary has words before or
  after them. Nil for no summary.
  """
  @spec summary_parts(String.t() | nil, String.t() | nil) :: [String.t()] | nil
  def summary_parts(nil, _snippet), do: nil

  def summary_parts(summary, nil), do: SearchRules.parts(strip(summary))

  def summary_parts(summary, snippet) do
    parts = SearchRules.parts(snippet)
    whole = summary |> strip() |> String.replace(~r/\s+/u, " ") |> String.trim()
    shown = parts |> SearchRules.plain() |> String.trim()
    cut? = String.ends_with?(shown, "…")

    # Where the shown words sit in the summary: what stands before and
    # after them. Words (a letter or a digit) there are an ellipsis; a
    # full stop the database left off is not.
    {before, rest} =
      case String.split(whole, String.trim_trailing(shown, "…"), parts: 2) do
        [before, rest] -> {before, rest}
        [_not_there] -> {"", ""}
      end

    parts
    |> lead(wordy?(before))
    |> trail(not cut? and wordy?(rest))
  end

  defp wordy?(text), do: String.match?(text, ~r/[\p{L}\p{N}]/u)

  # A summary never carries a mark of its own making.
  defp strip(text), do: String.replace(text, ~r/[\x{E000}-\x{E002}]/u, "")

  defp lead([first | rest], true), do: ["… " <> String.trim_leading(first) | rest]
  defp lead(parts, _), do: parts

  defp trail(parts, true), do: List.update_at(parts, -1, &(String.trim_trailing(&1) <> " …"))
  defp trail(parts, _), do: parts

  @doc "How a thread is named in a message's words: `#12` (docs/agents.md, \"Thread references and names\")."
  @spec ref(integer()) :: String.t()
  def ref(thread_id) when is_integer(thread_id), do: "#" <> Integer.to_string(thread_id)

  @doc """
  The questions docs answer and the ones threads answer as one answer,
  best first, `limit` at most. Each side is `%{matched: "all" | "any",
  questions: [%{rank}]}` (searched alike: every word, else any). When
  either side holds every word in a question, only such questions are
  kept (a side that fell back to any word is left out); else both sides'.
  Best first by rank; of two alike, the doc's before the thread's, and
  each side in the order it came.
  """
  @spec merge(map(), map(), pos_integer()) :: %{matched: String.t(), questions: [map()]}
  def merge(docs, threads, limit \\ @questions) do
    matched = if "all" in [docs.matched, threads.matched], do: "all", else: "any"

    kept =
      for {side, n} <- [{docs, 0}, {threads, 1}],
          side.matched == matched,
          {q, i} <- Enum.with_index(side.questions),
          do: {q, n, i}

    %{
      matched: matched,
      questions:
        kept
        |> Enum.sort_by(fn {q, n, i} -> {-q.rank, n, i} end)
        |> Enum.take(limit)
        |> Enum.map(&elem(&1, 0))
    }
  end
end
