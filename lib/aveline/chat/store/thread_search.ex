defmodule Aveline.Chat.Store.ThreadSearch do
  @moduledoc """
  Searching a workspace's threads (docs/api.md, "Finding threads"):
  Postgres full-text search, in English as the docs' is, over each
  thread's title and its record's summary and questions, in THIS
  workspace (every statement carries `workspace_id`). No message's words
  are read, so an aside is never searched.

  The words, the two queries (every word, then any word) and the marks
  are the docs search's (`Aveline.Docs.Search.shared/0`,
  `Aveline.Docs.SearchRules`). Ranked as there: every word in one
  question, then in the title, then in the summary, then spread across
  them; then Postgres's cover density (a question weighing most, the
  summary least); then the newest activity.

  The words are stored (`thread_search.words`, one row a thread, with a
  GIN index; triggers keep it right on every write that changes a title,
  a summary or a question: the migration `ThreadSearch`), so a search
  parses nothing but its own words: it reads the vectors of the
  workspace's matching threads, ranks them in rows of a few numbers, and
  only for the twenty it answers with reads the title, the summary and
  the questions to mark them. A question weighs A in the vector, the
  title B, the summary C. Under the statement timeout a caller sets
  (`Aveline.Chat.ThreadSearch.Slots.bounded/2`).
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Chat.ThreadSearch.Rules
  alias Aveline.Docs.{Search, SearchRules}

  @shared Search.shared()
  # A summary this short is marked whole; a longer one shows the words
  # around its match (a snippet's length, a fixed number: never a caller's).
  @whole SearchRules.snippet_chars()

  defp which_sql(:open), do: "AND t.archived_at IS NULL"
  defp which_sql(:archived), do: "AND t.archived_at IS NOT NULL"
  defp which_sql(:all), do: ""

  # The agent reads no thread whose only messages are asides.
  defp seen_sql(:agent), do: Store.Threads.agent_seen_sql()
  defp seen_sql(:people), do: ""

  defp activity_sql(:agent), do: "coalesce(seen.at, t.last_message_at)"
  defp activity_sql(:people), do: "t.last_message_at"

  # What a found thread says it matched, read from `s` (its
  # `thread_search` row), `t` (the thread), `r` (its record, or none)
  # and `qs`: whether a word is in a question, the title, the summary;
  # the title marked; the summary; its marked words; the marked
  # questions.
  @found_cols """
      ts_filter(s.words, '{a}') @@ qs.aq, ts_filter(s.words, '{b}') @@ qs.aq, ts_filter(s.words, '{c}') @@ qs.aq,
      ts_headline(qs.cfg, translate(t.title, #{@shared.private}, ''), qs.aq, 'HighlightAll=true, ' || #{@shared.marks}),
      r.summary,
      CASE WHEN r.summary IS NULL OR NOT ts_filter(s.words, '{c}') @@ qs.aq THEN NULL
        WHEN char_length(r.summary) <= #{@whole} THEN
          ts_headline(qs.cfg, translate(r.summary, #{@shared.private}, ''), qs.aq,
            'HighlightAll=true, ' || #{@shared.marks})
        ELSE
          ts_headline(qs.cfg, translate(r.summary, #{@shared.private}, ''), qs.aq,
            'MaxFragments=1, MaxWords=24, MinWords=10, ' || #{@shared.marks})
      END,
      ARRAY(
        SELECT ts_headline(qs.cfg, translate(x.qq, #{@shared.private}, ''), qs.aq, 'HighlightAll=true, ' || #{@shared.marks})
        FROM jsonb_array_elements_text(coalesce(r.questions, '[]'::jsonb)) WITH ORDINALITY AS x(qq, n)
        WHERE to_tsvector(qs.cfg, x.qq) @@ qs.aq
        ORDER BY (to_tsvector(qs.cfg, x.qq) @@ qs.mq) DESC, x.n
        LIMIT 3),
  """

  # $7 the most rows. `hits` is narrow on purpose (an id and three
  # numbers a thread) and MATERIALIZED, so ranking and counting every
  # match stays in memory: inlined, the planner carried each thread's
  # vectors up through the count's window (27 MB on disk for 7,000 matches).
  defp search_sql(view, which) do
    """
    WITH #{@shared.qs},
    hits AS MATERIALIZED (
      SELECT s.thread_id AS id, #{activity_sql(view)} AS activity,
        CASE WHEN f.vq @@ qs.mq THEN 4 WHEN f.vt @@ qs.mq THEN 3 WHEN f.vs @@ qs.mq THEN 2 ELSE 0 END AS tier,
        ts_rank_cd('{0.1, 0.2, 0.4, 1.0}', s.words, qs.mq) AS rank
      FROM thread_search s
      JOIN threads t ON t.workspace_id = s.workspace_id AND t.id = s.thread_id
      #{seen_sql(view)}
      CROSS JOIN qs
      CROSS JOIN LATERAL (SELECT ts_filter(s.words, '{a}') AS vq, ts_filter(s.words, '{b}') AS vt,
        ts_filter(s.words, '{c}') AS vs OFFSET 0) f
      WHERE s.workspace_id = $W #{which_sql(which)}
        AND s.words @@ qs.mq
    ),
    top AS (
      SELECT h.*, count(*) OVER () AS matching
      FROM hits h
      ORDER BY h.tier DESC, h.rank DESC, h.activity DESC, h.id DESC
      LIMIT $7
    )
    SELECT top.id,
    #{@found_cols}
      top.matching
    FROM top
    JOIN thread_search s ON s.workspace_id = $W AND s.thread_id = top.id
    JOIN threads t ON t.workspace_id = s.workspace_id AND t.id = s.thread_id
    LEFT JOIN thread_records r ON r.workspace_id = t.workspace_id AND r.thread_id = t.id
    CROSS JOIN qs
    ORDER BY top.tier DESC, top.rank DESC, top.activity DESC, top.id DESC
    """
  end

  @doc """
  The threads matching `q`, best first, `Rules.results/0` at most:
  `%{matched: "all" | "any", count, found: [Rules.Found.t()]}`; `count`,
  every thread the search matches. `view` is `:people`, or `:agent`:
  only the threads the agent may read. `which`: the open ones, the
  archived, or all. Run it inside `Aveline.Chat.ThreadSearch.Slots.bounded/2`.
  """
  @spec run(Scope.t(), :people | :agent, String.t(), :open | :archived | :all, keyword()) :: map()
  def run(%Scope{} = scope, view, q, which, opts \\ []) do
    w = SearchRules.words(q, opts)
    sql = search_sql(view, which)
    params = fn all? -> Search.shared_params(w, all?) ++ [Rules.results()] end

    case Store.run!(scope, sql, params.(true)).rows do
      [] when w.any != "" or w.last != nil -> found("any", Store.run!(scope, sql, params.(false)).rows)
      rows -> found("all", rows)
    end
  end

  # Each row says last how many there are in all.
  defp found(matched, rows) do
    %{
      matched: matched,
      count: if(rows == [], do: 0, else: rows |> hd() |> List.last()),
      found: Enum.map(rows, fn row -> row |> Enum.drop(-1) |> found_row() end)
    }
  end

  defp found_row([id, in_q, in_t, in_s, title, summary, snippet, questions]) do
    Rules.found(%{
      thread_id: id,
      in_question: in_q == true,
      in_title: in_t == true,
      in_summary: in_s == true,
      title: title,
      summary: summary,
      snippet: snippet,
      questions: questions
    })
  end

  @marked_sql """
  WITH #{@shared.qs}
  SELECT t.id,
  #{@found_cols}
  0
  FROM threads t
  JOIN thread_search s ON s.workspace_id = t.workspace_id AND s.thread_id = t.id
  LEFT JOIN thread_records r ON r.workspace_id = t.workspace_id AND r.thread_id = t.id
  CROSS JOIN qs
  WHERE t.workspace_id = $W AND t.id = ANY($7::bigint[])
  """

  @doc """
  What each of the threads `ids` says of a search (`w`:
  `SearchRules.words/2`; `all?`: every word, or any): `%{thread_id =>
  Rules.Found.t()}`, the title, the summary and the questions marked
  where a word stands, whether the thread's own words matched or not
  (the search of everything finds a thread by its messages too). The
  caller says which threads; this reads no more than them.
  """
  @spec marked(Scope.t(), [integer()], map(), boolean()) :: %{integer() => Rules.Found.t()}
  def marked(_scope, [], _w, _all?), do: %{}

  def marked(%Scope{} = scope, ids, w, all?) do
    scope
    |> Store.run!(@marked_sql, Search.shared_params(w, all?) ++ [ids])
    |> Map.fetch!(:rows)
    |> Map.new(fn row ->
      found = row |> Enum.drop(-1) |> found_row()
      {found.thread_id, found}
    end)
  end

  # Each question's own stored vector is matched and ranked
  # (`thread_search.questions`, in the record's order), in the threads
  # whose words the index says hold the search; the text is read for the
  # twenty answered with alone. Nothing is parsed but the search.
  @questions_sql """
  WITH #{@shared.qs},
  hit AS (
    SELECT t.id, x.n, ts_rank_cd(x.v, qs.mq) AS rank, coalesce(seen.at, t.last_message_at) AS activity
    FROM thread_search s
    JOIN threads t ON t.workspace_id = s.workspace_id AND t.id = s.thread_id
    #{Store.Threads.agent_seen_sql()}
    CROSS JOIN qs
    CROSS JOIN LATERAL unnest(s.questions) WITH ORDINALITY AS x(v, n)
    WHERE s.workspace_id = $W AND s.words @@ qs.aq AND x.v @@ qs.mq
    ORDER BY rank DESC, activity DESC, t.id DESC, x.n
    LIMIT $7
  )
  SELECT ts_headline(qs.cfg, translate(r.questions ->> (h.n - 1)::int, #{@shared.private}, ''), qs.aq,
      'HighlightAll=true, ' || #{@shared.marks}),
    h.id, t.title, t.archived_at IS NOT NULL, h.rank::float8
  FROM hit h
  JOIN threads t ON t.workspace_id = $W AND t.id = h.id
  JOIN thread_records r ON r.workspace_id = t.workspace_id AND r.thread_id = t.id
  CROSS JOIN qs
  ORDER BY h.rank DESC, h.activity DESC, h.id DESC, h.n
  """

  @doc """
  The questions threads answer that match `q` (every word, else any
  word), best first, `Rules.questions/0` at most, of the threads the
  agent may read, open or archived: `%{matched, questions: [%{question,
  parts, thread_id, title, archived, rank}]}`. Run it inside
  `Aveline.Chat.ThreadSearch.Slots.bounded/2`.
  """
  @spec questions(Scope.t(), String.t(), keyword()) :: map()
  def questions(%Scope{} = scope, q, opts \\ []) do
    w = SearchRules.words(q, opts)
    params = fn all? -> Search.shared_params(w, all?) ++ [Rules.questions()] end

    shape = fn rows ->
      Enum.map(rows, fn [text, id, title, archived, rank] ->
        p = SearchRules.parts(text, 400)
        %{question: SearchRules.plain(p), parts: p, thread_id: id, title: title, archived: archived, rank: rank}
      end)
    end

    case Store.run!(scope, @questions_sql, params.(true)).rows do
      [] when w.any != "" or w.last != nil ->
        %{matched: "any", questions: shape.(Store.run!(scope, @questions_sql, params.(false)).rows)}

      rows ->
        %{matched: "all", questions: shape.(rows)}
    end
  end
end
