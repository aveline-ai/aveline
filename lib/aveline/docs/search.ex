defmodule Aveline.Docs.Search do
  @moduledoc """
  Searching a workspace's docs as a person would (lifted from the
  Workshop's `Workshop.Docs.Search`; docs/api.md, "Searching the docs"):
  Postgres full-text search over the current version of each undeleted
  doc of THIS workspace (every statement carries `workspace_id`), in
  English (the stored `search` column). The words and the marks are
  `Aveline.Docs.SearchRules`'.

  - **Words forgive their forms**: "approves" finds "approve"; stop words
    are ignored; quotes and minus as `websearch_to_tsquery` reads them.
  - **Every word first, then any word**: when no doc holds every word,
    the same search again with any of them (`matched: "any"`), so a
    search rarely comes back empty.
  - **Ranked as a person would expect**: every word in one question beats
    every word in the title, then the summary (or tags), then the body,
    then the words spread across a doc; then Postgres's cover density
    with a question weighing most and the body least; then the newest.
  - **What matched**: where any word sits (`matched_in`), the questions
    that hold one (in full, the words marked), and up to two snippets of
    the body of about twenty words, each under the heading it sits in.

  Marks travel as a private delimiter (U+E000 opens, U+E001 closes, U+E002
  parts fragments) that `ts_headline` writes and `parts/1` turns into a
  list whose odd places are the marked words: every such character is
  taken out of the doc's text before the database marks it, so a doc
  cannot forge or break a mark, and nothing from a doc is ever HTML.

  At most two statements a search (every word, then any word), in a
  transaction with a statement timeout of #{2000} ms. A query is at most
  200 characters (the door's rule) and #{16} words.
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.{SearchRules, TagFilter}
  alias Aveline.Repo

  @lang "english"

  @results 20
  @questions 20
  @list_page 50
  @timeout_ms 2000

  @frag <<0xE002::utf8>>
  # The three taken out of a doc's text before the database marks it.
  @private "chr(57344) || chr(57345) || chr(57346)"
  @marks "'StartSel=' || chr(57344) || ', StopSel=' || chr(57345)"

  # Both queries from the words: $1 the configuration, $2 all, $3 last,
  # $4 head, $5 any, $6 whether the mode is every word.
  # An unfinished last word that is a whole word the configuration drops
  # ("down", "the") narrows nothing: after other words it asks no more
  # than they do, so "is production down" is found as it is typed.
  @qs """
  qs AS (
    SELECT c.cfg, CASE WHEN $6::boolean THEN a.allq ELSE a.anyq END AS mq, a.anyq AS aq,
      tsvector_to_array(to_tsvector(c.cfg, $5::text)) AS lx
    FROM (SELECT $1::text::regconfig AS cfg) c,
    LATERAL (SELECT
      CASE WHEN $3::text IS NULL THEN websearch_to_tsquery(c.cfg, $2::text)
           WHEN numnode(websearch_to_tsquery(c.cfg, $3::text)) = 0 AND numnode(websearch_to_tsquery(c.cfg, $4::text)) > 0
             THEN websearch_to_tsquery(c.cfg, $4::text)
           ELSE websearch_to_tsquery(c.cfg, $4::text) &&
                (websearch_to_tsquery(c.cfg, $3::text) || to_tsquery('simple', $3::text || ':*')) END AS allq,
      CASE WHEN $3::text IS NULL THEN websearch_to_tsquery(c.cfg, $5::text)
           ELSE websearch_to_tsquery(c.cfg, $5::text) || to_tsquery('simple', $3::text || ':*') END AS anyq) a
    WHERE numnode(CASE WHEN $6::boolean THEN a.allq ELSE a.anyq END) > 0
  )
  """

  @doc "Each caller's searches a minute (people and agents alike)."
  @spec per_minute() :: pos_integer()
  def per_minute, do: Aveline.Docs.SearchRules.per_minute()

  @doc """
  What another search of this instance (the threads') shares with this
  one, as fixed SQL: `qs`, the `qs AS (...)` of a `WITH` that turns the
  words into the two queries (its parameters: $1 the configuration, $2
  all, $3 last, $4 head, $5 any, $6 whether every word; `qs.cfg`,
  `qs.mq`, `qs.aq`); `marks`, the `ts_headline` options that mark a
  word; `private`, the characters taken out of a text before it is
  marked; and the configuration, `lang`.
  """
  @spec shared() :: %{qs: String.t(), marks: String.t(), private: String.t(), lang: String.t()}
  def shared, do: %{qs: @qs, marks: @marks, private: @private, lang: @lang}

  @doc "The parameters `shared/0`'s `qs` reads, from a search's words (`SearchRules.words/2`)."
  @spec shared_params(map(), boolean()) :: [term()]
  def shared_params(w, all?), do: [@lang, w.all, w.last, w.head, w.any, all?]

  @doc """
  A search's statement timeout, and a view's or board's whole budget, in
  ms: #{@timeout_ms}, or lower by `config :workshop, search_timeout_ms:`.
  """
  @spec timeout_ms() :: pos_integer()
  def timeout_ms, do: @timeout_ms

  @spec results() :: pos_integer()
  def results, do: @results

  # ---------- The search ----------

  @search """
  WITH #{@qs},
  hits AS (
    SELECT d.id, d.slug, d.title, d.summary, d.tags, d.version, d.orientation, d.why,
      d.actor_kind, d.actor_role, d.actor_user, d.actor_agent, d.actor_person,
      d.inserted_at, d.body, d.questions, v.vq, v.vx, v.vd
    FROM docs d CROSS JOIN qs
    CROSS JOIN LATERAL (SELECT
      to_tsvector(qs.cfg, array_to_string(d.questions, ' ')) AS vq,
      to_tsvector(qs.cfg, translate(array_to_string(d.tags, ' '), ':-', '  ')) AS vx,
      __DOC_VECTOR__ AS vd
      OFFSET 0) v
    WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL AND __TAGS__
      AND (v.vd || v.vq || v.vx) @@ qs.mq
  ),
  ranked AS (
    SELECT h.*,
      CASE WHEN h.vq @@ qs.mq THEN 4 WHEN f.vt @@ qs.mq THEN 3 WHEN f.vs @@ qs.mq THEN 2
           WHEN f.vb @@ qs.mq THEN 1 ELSE 0 END AS tier,
      ts_rank_cd('{0.1, 0.2, 0.4, 1.0}',
        setweight(h.vq, 'A') || setweight(f.vt, 'B') || setweight(f.vs, 'C') || setweight(f.vb, 'D'), qs.mq) AS rank,
      (SELECT coalesce(sum(cardinality(u.positions)), 0) FROM unnest(h.vd || h.vq || h.vx) u
        WHERE u.lexeme = ANY(qs.lx) OR ($3::text IS NOT NULL AND starts_with(u.lexeme, $3::text)))::int AS occ,
      h.vq @@ qs.aq AS in_q, f.vt @@ qs.aq AS in_t, f.vs @@ qs.aq AS in_s, f.vb @@ qs.aq AS in_b
    FROM hits h CROSS JOIN qs
    CROSS JOIN LATERAL (SELECT ts_filter(h.vd, '{a}') AS vt, ts_filter(h.vd, '{b}') || h.vx AS vs,
      ts_filter(h.vd, '{c}') AS vb OFFSET 0) f
  ),
  top AS (
    SELECT r.*, count(*) OVER () AS matching
    FROM ranked r
    ORDER BY __ORDER_R__
    LIMIT $7
  )
  SELECT t.slug, t.title, t.summary, t.tags, t.version, t.orientation, t.why,
    t.actor_kind, t.actor_role, t.actor_user::text, (SELECT u.username FROM users u WHERE u.id = t.actor_user),
    t.actor_agent, (SELECT u.username FROM users u WHERE u.id = t.actor_person), t.actor_person::text,
    (extract(epoch from t.inserted_at) * 1000)::bigint,
    t.in_q, t.in_t, t.in_s, t.in_b,
    ARRAY(
      SELECT ts_headline(qs.cfg, translate(x.qq, #{@private}, ''), qs.aq, 'HighlightAll=true, ' || #{@marks})
      FROM unnest(t.questions) WITH ORDINALITY AS x(qq, n)
      WHERE to_tsvector(qs.cfg, x.qq) @@ qs.aq
      ORDER BY (to_tsvector(qs.cfg, x.qq) @@ qs.mq) DESC, x.n
      LIMIT 3),
    CASE WHEN t.in_b THEN coalesce((
      SELECT jsonb_agg(jsonb_build_array(s.heading,
        ts_headline(qs.cfg, left(s.text, 20000), qs.aq,
          'MaxFragments=2, MaxWords=20, MinWords=10, ' || #{@marks} || ', FragmentDelimiter=' || chr(57346)))
        ORDER BY s.rank DESC, s.n)
      FROM (
        SELECT p.n, p.heading, p.text, ts_rank_cd(to_tsvector(qs.cfg, p.text), qs.mq) AS rank
        FROM (
          -- The body's sections by the line rule `Aveline.Docs.Sections`
          -- applies: a heading line outside a fence starts one.
          SELECT h.sec AS n, max(h.heading) AS heading,
            string_agg(h.line, E'\n' ORDER BY h.ln) FILTER (WHERE NOT h.is_head) AS text
          FROM (
            SELECT f.ln, f.line, f.is_head,
              CASE WHEN f.is_head THEN substring(f.line from '^\#{1,6}[ \t]+(.*)$') END AS heading,
              sum(f.is_head::int) OVER (ORDER BY f.ln) AS sec
            FROM (
              SELECT l.ln, l.line,
                l.line ~ '^\#{1,6}[ \t]' AND coalesce(sum(l.fence::int) OVER
                  (ORDER BY l.ln ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) % 2 = 0 AS is_head
              FROM (
                SELECT x.ln, x.line, x.line ~ '^ {0,3}(```|~~~)' AS fence
                FROM regexp_split_to_table(translate(t.body, #{@private}, ''), E'\n')
                     WITH ORDINALITY AS x(line, ln)
              ) l
            ) f
          ) h
          GROUP BY h.sec
        ) p
        WHERE to_tsvector(qs.cfg, p.text) @@ qs.aq
        ORDER BY rank DESC, p.n
        LIMIT 2
      ) s), '[]'::jsonb) ELSE '[]'::jsonb END,
    t.tier, t.occ, t.matching
  FROM top t CROSS JOIN qs
  ORDER BY __ORDER_T__
  """

  # The docs search's own order, and the one docs take among threads
  # (`Aveline.Search.Rules.merge/4`): a match in a question or the title
  # first, then the most matches, then the newest. Fixed fragments.
  defp order(:own, x), do: "#{x}.tier DESC, #{x}.rank DESC, #{x}.inserted_at DESC, #{x}.id DESC"
  defp order(:together, x), do: "(#{x}.tier >= 3) DESC, #{x}.occ DESC, #{x}.inserted_at DESC, #{x}.id DESC"

  # Title (weight A), summary (B) and body (C): under the default
  # "english", the stored, generated `search` column of exactly that shape
  # (migration v12), so a search parses no body but its results'; under
  # any other configuration, parsed as the search runs.
  @search_stored String.replace(@search, "__DOC_VECTOR__", "d.search")
  @search_computed String.replace(
                     @search,
                     "__DOC_VECTOR__",
                     "(setweight(to_tsvector(qs.cfg, d.title), 'A') || " <>
                       "setweight(to_tsvector(qs.cfg, coalesce(d.summary, '')), 'B') || " <>
                       "setweight(to_tsvector(qs.cfg, d.body), 'C'))"
                   )

  @doc """
  The docs search's match as a condition on `d` (a current doc row), for
  another statement (a view's list): every word of the text in `q_ref`,
  in the configuration in `cfg_ref` (both parameter references such as
  `"$1"`), over questions, title, summary, tags and body. `lang` only
  picks between two fixed fragments; it is never written into the SQL.
  """
  @spec matches_sql(String.t(), String.t(), String.t()) :: String.t()
  def matches_sql(lang, q_ref, cfg_ref) when is_binary(lang) do
    cfg = "#{cfg_ref}::text::regconfig"

    doc =
      if lang == "english",
        do: "d.search",
        else:
          "(setweight(to_tsvector(#{cfg}, d.title), 'A') || " <>
            "setweight(to_tsvector(#{cfg}, coalesce(d.summary, '')), 'B') || " <>
            "setweight(to_tsvector(#{cfg}, d.body), 'C'))"

    "(#{doc} || to_tsvector(#{cfg}, array_to_string(d.questions, ' ')) || " <>
      "to_tsvector(#{cfg}, translate(array_to_string(d.tags, ' '), ':-', '  '))) " <>
      "@@ websearch_to_tsquery(#{cfg}, #{q_ref}::text)"
  end

  defp search_sql("english"), do: @search_stored
  defp search_sql(_), do: @search_computed

  @doc """
  The docs matching `q`, best first, at most #{@results}: `{:ok,
  %{matched: "all" | "any", count, results: [result]}}`, or `{:error, :slow}`
  when the statement timeout ran out. `tags` narrows to the docs that
  answer them (`Aveline.Docs.TagFilter`). A result is the doc's list fields and `matched_in`,
  `matched_questions` (parts) and `snippets` (`%{heading, parts}`);
  `count`, every doc the search matches, past its best #{@results} too.
  A result also says `titled` (every word in a question or the title)
  and `matches` (how many times its words stand in the doc): with
  `order: :together` the docs come in the order they take among threads
  (`Aveline.Search.Rules.merge/4`), not the docs search's own.
  """
  @spec run(Scope.t(), String.t(), [String.t()], keyword()) :: {:ok, map()} | {:error, :busy | :slow | :unreadable}
  def run(%Scope{} = scope, q, tags, opts \\ []) do
    w = SearchRules.words(q, opts)
    limit = Keyword.get(opts, :limit, @results)
    lang = @lang
    {carry, tag_params} = TagFilter.sql([tags], 8)
    by = if opts[:order] == :together, do: :together, else: :own

    sql =
      search_sql(lang)
      |> String.replace("__TAGS__", carry)
      |> String.replace("__ORDER_R__", order(by, "r"))
      |> String.replace("__ORDER_T__", order(by, "t"))

    params = fn all? -> [lang, w.all, w.last, w.head, w.any, all?, limit | tag_params] end

    timed(fn ->
      case Store.run!(scope, sql, params.(true)).rows do
        [] when w.any != "" or w.last != nil -> found("any", Store.run!(scope, sql, params.(false)).rows)
        rows -> found("all", rows)
      end
    end)
  end

  # Each row says last how many there are in all.
  defp found(matched, rows) do
    count = if rows == [], do: 0, else: rows |> hd() |> List.last()
    %{matched: matched, count: count, results: Enum.map(rows, &result/1)}
  end

  defp result([
         slug,
         title,
         summary,
         tags,
         version,
         orientation,
         why,
         kind,
         role,
         user_id,
         user_name,
         agent_id,
         person_name,
         person_id,
         at_ms,
         in_q,
         in_t,
         in_s,
         in_b,
         questions,
         snippets,
         tier,
         occ,
         _count
       ]) do
    %{
      slug: slug,
      title: title,
      summary: summary,
      tags: tags || [],
      version: version,
      orientation: orientation,
      why: why,
      by: Aveline.Docs.Rules.by(kind, role, {user_id, user_name}, agent_id, {person_id, person_name}),
      at_ms: at_ms,
      matched_in: for({f, true} <- [{"question", in_q}, {"title", in_t}, {"summary", in_s}, {"body", in_b}], do: f),
      matched_questions: Enum.map(questions, &SearchRules.parts(&1, 400)),
      snippets: snippets_of(snippets),
      titled: tier >= 3,
      matches: occ
    }
  end

  @doc """
  The snippets a search's statement answers (`[[heading, marked text]]`,
  fragments parted by U+E002) as `[%{heading, parts}]`, two at most. The
  skills' search cuts a body the same way (`Aveline.Skills.Search`).
  """
  @spec snippets_of([[String.t() | nil]]) :: [%{heading: String.t() | nil, parts: [String.t()]}]
  def snippets_of(pairs) do
    pairs
    |> Enum.flat_map(fn [heading, text] ->
      h = if heading, do: Aveline.Docs.Sections.clean(heading)

      text
      |> String.split(@frag)
      |> Enum.map(&String.trim/1)
      |> Enum.reject(&(&1 == ""))
      |> Enum.map(&%{heading: if(h in [nil, ""], do: nil, else: h), parts: SearchRules.parts(&1)})
    end)
    |> Enum.take(2)
  end

  # ---------- The questions alone ----------

  @questions_sql """
  WITH #{@qs},
  hit AS (
    SELECT x.qq, d.slug, d.title, ts_rank_cd(v.v, qs.mq) AS rank, d.inserted_at, d.id, x.n
    FROM docs d CROSS JOIN qs
    CROSS JOIN LATERAL unnest(d.questions) WITH ORDINALITY AS x(qq, n)
    CROSS JOIN LATERAL (SELECT to_tsvector(qs.cfg, x.qq) AS v OFFSET 0) v
    WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL AND v.v @@ qs.mq
    ORDER BY rank DESC, d.inserted_at DESC, d.id DESC, x.n
    LIMIT $7
  )
  SELECT ts_headline(qs.cfg, translate(h.qq, #{@private}, ''), qs.aq, 'HighlightAll=true, ' || #{@marks}),
    h.slug, h.title, h.rank::float8
  FROM hit h CROSS JOIN qs
  ORDER BY h.rank DESC, h.inserted_at DESC, h.id DESC, h.n
  """

  @doc """
  The questions matching `q` (every word, else any word), best first, at
  most #{@questions}: `{:ok, %{matched, questions: [%{parts, question,
  slug, title, rank}]}}`, or `{:error, :slow}`.
  """
  @spec questions(Scope.t(), String.t(), keyword()) :: {:ok, map()} | {:error, :busy | :slow | :unreadable}
  def questions(%Scope{} = scope, q, opts \\ []) do
    w = SearchRules.words(q, opts)

    params = fn all? ->
      [@lang, w.all, w.last, w.head, w.any, all?, @questions]
    end

    shape = fn rows ->
      Enum.map(rows, fn [text, slug, title, rank] ->
        p = SearchRules.parts(text, 400)
        %{question: SearchRules.plain(p), parts: p, slug: slug, title: title, rank: rank}
      end)
    end

    timed(fn ->
      case Store.run!(scope, @questions_sql, params.(true)).rows do
        [] when w.any != "" or w.last != nil ->
          %{matched: "any", questions: shape.(Store.run!(scope, @questions_sql, params.(false)).rows)}

        rows ->
          %{matched: "all", questions: shape.(rows)}
      end
    end)
  end

  @doc """
  Every question, by doc (current, undeleted docs with one or more, by
  title), #{@list_page} docs a page from `offset`: `{docs: [%{slug, title,
  questions}], more}` (`more` the next offset, or nil).
  """
  @spec question_list(Scope.t(), non_neg_integer()) :: map()
  def question_list(%Scope{} = scope, offset) do
    rows =
      Store.run!(
        scope,
        "SELECT slug, title, questions FROM docs " <>
          "WHERE workspace_id = $W AND NOT superseded AND deleted_at IS NULL AND cardinality(questions) > 0 " <>
          "ORDER BY lower(title), id LIMIT $1 OFFSET $2",
        [@list_page + 1, offset]
      ).rows

    %{
      docs:
        rows
        |> Enum.take(@list_page)
        |> Enum.map(fn [slug, title, qs] -> %{slug: slug, title: title, questions: qs} end),
      more: if(length(rows) > @list_page, do: offset + @list_page)
    }
  end

  # The search proper, bounded.
  defp timed(fun), do: bounded(fun)

  @typedoc """
  Whose slots a bounded run holds: how one is taken (`{:ok, ref}`, or
  `:busy` when none is free after a brief wait) and given back.
  """
  @type slots :: %{acquire: (-> {:ok, reference()} | :busy), release: (reference() -> term())}

  @doc "The docs search's slots (`Aveline.Docs.SearchSlots`): the node's, two at a time."
  @spec docs_slots() :: slots()
  def docs_slots, do: %{acquire: &Aveline.Docs.SearchSlots.acquire/0, release: &Aveline.Docs.SearchSlots.release/1}

  @doc """
  Runs `fun` as a search runs (docs/workshop.md, "Searching the docs"):
  holding one of `slots` (the docs search's, unless the caller has its
  own; none free after a brief wait: `{:error, :busy}`), in one
  transaction with the statement timeout (`timeout_ms/0`). A statement
  that runs out of it, or a `deadline!/1` past its budget, is `{:error,
  :slow}`; one the database cannot read as a search (`unreadable?/1`) is
  `{:error, :unreadable}`: never a 500. Else `{:ok, fun's value}`.
  """
  @spec bounded((-> term()), slots()) :: {:ok, term()} | {:error, :busy | :slow | :unreadable}
  def bounded(fun, slots \\ docs_slots()) do
    case slots.acquire.() do
      :busy ->
        {:error, :busy}

      {:ok, slot} ->
        try do
          Repo.transaction(fn ->
            Repo.query!("SET LOCAL statement_timeout = #{timeout_ms()}", [])

            try do
              fun.()
            rescue
              e in Postgrex.Error ->
                cond do
                  match?(%{postgres: %{code: :query_canceled}}, e) -> Repo.rollback(:slow)
                  unreadable?(e) -> Repo.rollback(:unreadable)
                  true -> reraise(e, __STACKTRACE__)
                end
            end
          end)
        after
          slots.release.(slot)
        end
    end
  end

  @doc """
  Whether a failed statement failed on the words of the search and not
  on anything of ours: what Postgres raises when it cannot turn a text
  into a query. `websearch_to_tsquery` never reports a syntax error, but
  it nests one level for each `-` before a word, and past its own depth
  that is "tsquery stack too small" (an internal error, XX000, told by
  its message alone); the others are the classes a text search's parser
  and its limits use (a tsquery's syntax, a value past a program limit,
  the stack's depth). `SearchRules.words/2` already sends none of these;
  this is the net under it.
  """
  @spec unreadable?(Exception.t()) :: boolean()
  def unreadable?(%Postgrex.Error{postgres: %{code: code, message: message}}) do
    code in [:syntax_error, :program_limit_exceeded, :statement_too_complex] or
      (code == :internal_error and is_binary(message) and String.contains?(message, "tsquery stack too small"))
  end

  def unreadable?(_), do: false

  @doc "The monotonic time a bounded run of several statements must end by."
  @spec deadline() :: integer()
  def deadline, do: System.monotonic_time(:millisecond) + timeout_ms()

  @doc "Inside `bounded/2`: past `deadline`, the run ends as `{:error, :slow}`."
  @spec deadline!(integer()) :: :ok
  def deadline!(deadline) do
    if System.monotonic_time(:millisecond) > deadline, do: Repo.rollback(:slow), else: :ok
  end
end
