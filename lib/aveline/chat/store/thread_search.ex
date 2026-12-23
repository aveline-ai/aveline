defmodule Aveline.Chat.Store.ThreadSearch do
  @moduledoc """
  Searching a workspace's threads (docs/api.md, "Searching the threads"):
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

  Nothing is stored for it: a title is 80 characters at most, a summary
  600 and eight questions 160 each, so a search parses a workspace's
  threads as it runs (the docs search reads every doc's stored vector the
  same way: neither uses an index), under the statement timeout a caller
  sets (`Aveline.Docs.Search.bounded/1`).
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

  # $7 the most rows.
  defp search_sql(view, which) do
    """
    WITH #{@shared.qs},
    hits AS (
      SELECT t.id, t.title, r.summary, r.questions, #{activity_sql(view)} AS activity, v.vq, v.vt, v.vs
      FROM threads t
      #{seen_sql(view)}
      LEFT JOIN thread_records r ON r.workspace_id = t.workspace_id AND r.thread_id = t.id
      CROSS JOIN qs
      CROSS JOIN LATERAL (SELECT
        to_tsvector(qs.cfg, coalesce((SELECT string_agg(x.qq, ' ') FROM jsonb_array_elements_text(r.questions) AS x(qq)), '')) AS vq,
        to_tsvector(qs.cfg, t.title) AS vt,
        to_tsvector(qs.cfg, coalesce(r.summary, '')) AS vs
        OFFSET 0) v
      WHERE t.workspace_id = $W #{which_sql(which)}
        AND (v.vq || v.vt || v.vs) @@ qs.mq
    ),
    top AS (
      SELECT h.*,
        CASE WHEN h.vq @@ qs.mq THEN 4 WHEN h.vt @@ qs.mq THEN 3 WHEN h.vs @@ qs.mq THEN 2 ELSE 0 END AS tier,
        ts_rank_cd('{0.1, 0.2, 0.4, 1.0}',
          setweight(h.vq, 'A') || setweight(h.vt, 'B') || setweight(h.vs, 'C'), qs.mq) AS rank,
        count(*) OVER () AS matching,
        h.vq @@ qs.aq AS in_q, h.vt @@ qs.aq AS in_t, h.vs @@ qs.aq AS in_s
      FROM hits h CROSS JOIN qs
      ORDER BY tier DESC, rank DESC, h.activity DESC, h.id DESC
      LIMIT $7
    )
    SELECT t.id, t.in_q, t.in_t, t.in_s,
      ts_headline(qs.cfg, translate(t.title, #{@shared.private}, ''), qs.aq, 'HighlightAll=true, ' || #{@shared.marks}),
      t.summary,
      CASE WHEN NOT t.in_s THEN NULL
        WHEN char_length(t.summary) <= #{@whole} THEN
          ts_headline(qs.cfg, translate(t.summary, #{@shared.private}, ''), qs.aq,
            'HighlightAll=true, ' || #{@shared.marks})
        ELSE
          ts_headline(qs.cfg, translate(t.summary, #{@shared.private}, ''), qs.aq,
            'MaxFragments=1, MaxWords=24, MinWords=10, ' || #{@shared.marks})
      END,
      ARRAY(
        SELECT ts_headline(qs.cfg, translate(x.qq, #{@shared.private}, ''), qs.aq, 'HighlightAll=true, ' || #{@shared.marks})
        FROM jsonb_array_elements_text(coalesce(t.questions, '[]'::jsonb)) WITH ORDINALITY AS x(qq, n)
        WHERE to_tsvector(qs.cfg, x.qq) @@ qs.aq
        ORDER BY (to_tsvector(qs.cfg, x.qq) @@ qs.mq) DESC, x.n
        LIMIT 3),
      t.matching
    FROM top t CROSS JOIN qs
    ORDER BY t.tier DESC, t.rank DESC, t.activity DESC, t.id DESC
    """
  end

  @doc """
  The threads matching `q`, best first, `Rules.results/0` at most:
  `%{matched: "all" | "any", count, found: [Rules.Found.t()]}`; `count`,
  every thread the search matches. `view` is `:people`, or `:agent`:
  only the threads the agent may read. `which`: the open ones, the
  archived, or all. Run it inside `Aveline.Docs.Search.bounded/1`.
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
      found:
        Enum.map(rows, fn [id, in_q, in_t, in_s, title, summary, snippet, questions, _count] ->
          Rules.found(%{
            thread_id: id,
            in_question: in_q,
            in_title: in_t,
            in_summary: in_s,
            title: title,
            summary: summary,
            snippet: snippet,
            questions: questions
          })
        end)
    }
  end

  @questions_sql """
  WITH #{@shared.qs},
  hit AS (
    SELECT x.qq, t.id, t.title, t.archived_at IS NOT NULL AS archived, ts_rank_cd(v.v, qs.mq) AS rank,
      coalesce(seen.at, t.last_message_at) AS activity, x.n
    FROM threads t
    #{Store.Threads.agent_seen_sql()}
    JOIN thread_records r ON r.workspace_id = t.workspace_id AND r.thread_id = t.id
    CROSS JOIN qs
    CROSS JOIN LATERAL jsonb_array_elements_text(r.questions) WITH ORDINALITY AS x(qq, n)
    CROSS JOIN LATERAL (SELECT to_tsvector(qs.cfg, x.qq) AS v OFFSET 0) v
    WHERE t.workspace_id = $W AND v.v @@ qs.mq
    ORDER BY rank DESC, activity DESC, t.id DESC, x.n
    LIMIT $7
  )
  SELECT ts_headline(qs.cfg, translate(h.qq, #{@shared.private}, ''), qs.aq, 'HighlightAll=true, ' || #{@shared.marks}),
    h.id, h.title, h.archived, h.rank::float8
  FROM hit h CROSS JOIN qs
  ORDER BY h.rank DESC, h.activity DESC, h.id DESC, h.n
  """

  @doc """
  The questions threads answer that match `q` (every word, else any
  word), best first, `Rules.questions/0` at most, of the threads the
  agent may read, open or archived: `%{matched, questions: [%{question,
  parts, thread_id, title, archived, rank}]}`. Run it inside
  `Aveline.Docs.Search.bounded/1`.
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
