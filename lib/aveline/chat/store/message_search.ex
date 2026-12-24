defmodule Aveline.Chat.Store.MessageSearch do
  @moduledoc """
  Searching a workspace's threads by their messages too (docs/api.md,
  "Searching everything"): Postgres full-text search, in English, over
  each message's stored words (`message_search`, one row a message, with
  a GIN index; triggers keep it: the migration `MessageSearch`) and each
  thread's own (`thread_search`: its title and its record), in THIS
  workspace (every statement carries `workspace_id`).

  **Who reads what.** `view` is `:people`, `:deployer` or `:builder`. A
  person reads every message of the workspace. An agent never reads an
  aside: one is not matched, not counted, not quoted, and a thread whose
  only matching messages are asides is not found by them (nor, as in
  every agent's door, a thread that holds nothing but asides). A builder
  does not read an owner's answer to a card either.

  **What a thread is found by.** Every word first: a thread one of
  whose messages holds them all, or whose own words do, or (a search of
  plain words) whose messages and own words hold them all between them:
  `logo 44px` finds the thread named for the logo in which someone said
  44px. Its matching messages are then those that hold every word, or,
  when none does, those that hold any. When no thread holds every word,
  any word.

  **Order**: a thread that holds the words in order as they were typed
  (in its title or in one message: "is production down" before a
  message that says the product docs went down) first, then one whose
  title or questions hold every word, then one that holds every word in
  one place (one message, or its own words) before one whose messages
  hold them only between them (a long chatty thread does not drown the
  one message that says it), then the most matches (how many times the
  words stand in its messages and its own words), then the newest
  activity. A found thread says how many of its messages match, whether
  those hold every word or only some, and shows its best two.

  **The same words written another way** (`Rules.alternates/1`): `time
  zone` also finds `timezone`, `25mb` finds `25 MB`, `50000` finds
  `50,000`; and the stored words hold a camelCase word's parts
  (`visualViewport` is found by `viewport`), a number with its unit
  both ways and a number without its commas (the migration
  `MessageSearch`, `message_search_more/1`).

  The words are loosened as the stored vectors are
  (`Aveline.Search.Rules.loose/1`), so `search.ex` finds
  `lib/aveline/docs/search.ex`. Under the statement timeout a caller
  sets (`Aveline.Chat.ThreadSearch.Slots.bounded/2`).
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.{Search, SearchRules}
  alias Aveline.Search.Rules

  @shared Search.shared()

  @type view :: :people | :deployer | :builder

  @typedoc """
  A search of the threads: `w` the words (`SearchRules.words/2`),
  `which` threads, `from` whose messages (`Rules.whose/2`'s answer, never
  `:nobody`), `named` a person among the words with the words left
  (`Rules.named/2`), `version` a release a word names; and, when the
  caller has them, `alts` (`Rules.alternates/1`) and `in_order`
  (`Rules.in_order/2`).
  """
  @type asked :: %{
          w: map(),
          which: :open | :archived | :all,
          from: nil | {:user, String.t()} | {:agent, :any | :deployer},
          named: nil | {String.t(), String.t()},
          version: String.t() | nil,
          alts: [{String.t(), [String.t()]}],
          in_order: String.t() | nil
        }

  # The queries. $1 the configuration, $2 all, $3 last, $4 head, $5 any,
  # $6 whether every word (the docs search's six), $7 and $8 `all` and
  # `head` loosened, $9 a named person, $10 the words left without the
  # name (loosened), $11 from a person, $12 from an agent (`any`,
  # `deployer`), $13 a release's version; after a statement's own two,
  # $16 the search written other ways (whole searches, loosened), $17
  # the words those add (any of them, for the marks), $18 the words in
  # order as typed. `mq` reads a thread's own
  # words, `lq` a message's, `rq` a named person's messages, `aq` (any
  # word) marks and ranks; `lx`, the stems counted as matches, `last_lx`
  # those of the unfinished last word.
  @qs """
  qs AS (
    SELECT c.cfg, a.lx, a.last_lx, $13::text AS version, $18::text AS in_order,
      CASE WHEN b.more IS NULL THEN a.aq ELSE a.aq || b.more END AS aq,
      CASE WHEN NOT $6::boolean THEN (CASE WHEN b.more IS NULL THEN a.aq ELSE a.aq || b.more END)
           WHEN b.altq IS NULL THEN a.allq ELSE a.allq || b.altq END AS mq,
      CASE WHEN NOT $6::boolean THEN (CASE WHEN b.more IS NULL THEN a.aq ELSE a.aq || b.more END)
           WHEN b.altq IS NULL THEN a.looseq ELSE a.looseq || b.altq END AS lq,
      CASE WHEN $6::boolean AND numnode(a.restq) > 0 THEN a.restq END AS rq
    FROM (SELECT $1::text::regconfig AS cfg) c,
    LATERAL (SELECT
      (SELECT string_agg(websearch_to_tsquery(c.cfg, x.q)::text, ' | ')
         FROM unnest($16::text[]) AS x(q) WHERE numnode(websearch_to_tsquery(c.cfg, x.q)) > 0)::tsquery AS altq,
      nullif(websearch_to_tsquery(c.cfg, coalesce($17::text, ''))::text, '')::tsquery AS more) b,
    LATERAL (SELECT
      CASE WHEN $3::text IS NULL THEN websearch_to_tsquery(c.cfg, $2::text)
           WHEN numnode(websearch_to_tsquery(c.cfg, $3::text)) = 0 AND numnode(websearch_to_tsquery(c.cfg, $4::text)) > 0
             THEN websearch_to_tsquery(c.cfg, $4::text)
           ELSE websearch_to_tsquery(c.cfg, $4::text) &&
                (websearch_to_tsquery(c.cfg, $3::text) || to_tsquery('simple', $3::text || ':*')) END AS allq,
      CASE WHEN $3::text IS NULL THEN websearch_to_tsquery(c.cfg, $7::text)
           WHEN numnode(websearch_to_tsquery(c.cfg, $3::text)) = 0 AND numnode(websearch_to_tsquery(c.cfg, $8::text)) > 0
             THEN websearch_to_tsquery(c.cfg, $8::text)
           ELSE websearch_to_tsquery(c.cfg, $8::text) &&
                (websearch_to_tsquery(c.cfg, $3::text) || to_tsquery('simple', $3::text || ':*')) END AS looseq,
      CASE WHEN $3::text IS NULL THEN websearch_to_tsquery(c.cfg, $5::text)
           ELSE websearch_to_tsquery(c.cfg, $5::text) || to_tsquery('simple', $3::text || ':*') END AS aq,
      websearch_to_tsquery(c.cfg, coalesce($10::text, '')) AS restq,
      tsvector_to_array(to_tsvector(c.cfg, $5::text)) AS lx,
      tsvector_to_array(to_tsvector(c.cfg, coalesce($3::text, ''))) AS last_lx) a
    WHERE numnode(CASE WHEN $6::boolean THEN a.looseq ELSE a.aq END) > 0
  )
  """

  # How many times the search's words stand in the vector `v`.
  defp occ_sql(v) do
    "(SELECT coalesce(sum(cardinality(u.positions)), 0) FROM unnest(#{v}) u " <>
      "WHERE u.lexeme = ANY(qs.lx) OR ($3::text IS NOT NULL AND starts_with(u.lexeme, $3::text)))::int"
  end

  # A message `ms` (its `messages` row `m`) that holds what the search
  # asks: every word (or, of a named person's, the words left), or in
  # the any-word mode any.
  @full "(ms.words @@ qs.lq OR (qs.rq IS NOT NULL AND m.user_id = $9::text::uuid AND ms.words @@ qs.rq))"

  # A message the search matches, that the view may read and that is
  # from whom was asked.
  defp match_sql(view), do: @full <> "\n" <> allowed_sql(view)

  # A message that holds any of the words, read and written likewise.
  defp some_sql(view), do: "(ms.words @@ qs.aq OR #{@full})\n" <> allowed_sql(view)

  defp allowed_sql(view) do
    """
    #{read_sql(view)}
    AND ($11::text IS NULL OR m.user_id = $11::text::uuid)
    AND ($12::text IS NULL OR (m.author_kind = 'agent' AND ($12::text = 'any' OR EXISTS (
      SELECT 1 FROM agents ag WHERE ag.workspace_id = m.workspace_id AND ag.id = m.agent_id AND ag.kind = 'deployer'))))
    """
  end

  # A text as `Rules.in_order/2` writes a search: lowercase, each run of
  # anything but letters and digits one space, a space at each end.
  defp plain_sql(text), do: "' ' || regexp_replace(lower(#{text}), '[^[:alnum:]]+', ' ', 'g') || ' '"

  defp read_sql(:people), do: ""
  defp read_sql(:deployer), do: "AND NOT ms.aside"
  defp read_sql(:builder), do: "AND NOT ms.aside AND m.kind <> 'answer'"

  defp which_sql(:open), do: "AND t.archived_at IS NULL"
  defp which_sql(:archived), do: "AND t.archived_at IS NOT NULL"
  defp which_sql(:all), do: ""

  # The agent reads no thread whose only messages are asides.
  defp seen_sql(:people), do: ""
  defp seen_sql(_agent), do: Store.Threads.agent_seen_sql()

  defp activity_sql(:people), do: "t.last_message_at"
  defp activity_sql(_agent), do: "coalesce(seen.at, t.last_message_at)"

  # $14 the most rows, $15 whether words held between a thread's
  # messages and its own words count (a search of plain words, in the
  # every-word mode). A thread is found by its own words (never when the
  # search is of one author's messages: a title has none), by the
  # release the search names, by a message, or by all of them together
  # (`spread`: each stem stands in some message the view reads or in the
  # thread's own words).
  defp threads_sql(view, which) do
    """
    WITH #{@qs},
    msgs AS MATERIALIZED (
      SELECT ms.thread_id, ms.words, #{occ_sql("ms.words")} AS occ, #{@full} AS whole,
        CASE WHEN qs.in_order IS NOT NULL AND #{@full} THEN position(qs.in_order in
          #{plain_sql("coalesce(m.approval_title || ' ', '') || coalesce(m.body, '')")}) > 0 ELSE false END AS in_order
      FROM message_search ms
      JOIN messages m ON m.workspace_id = ms.workspace_id AND m.id = ms.message_id
      CROSS JOIN qs
      WHERE ms.workspace_id = $W AND #{some_sql(view)}
    ),
    per AS (
      SELECT thread_id, count(*) FILTER (WHERE whole) AS n_full, coalesce(sum(occ) FILTER (WHERE whole), 0) AS occ_full,
        count(*) AS n_some, sum(occ) AS occ_some, bool_or(in_order) AS in_order
      FROM msgs GROUP BY thread_id
    ),
    spread AS MATERIALIZED (
      SELECT x.thread_id
      FROM (
        SELECT thread_id, words FROM msgs
        UNION ALL
        SELECT s.thread_id, s.words FROM thread_search s CROSS JOIN qs
        WHERE s.workspace_id = $W AND $11::text IS NULL AND $12::text IS NULL AND s.words @@ qs.aq
      ) x
      CROSS JOIN qs
      CROSS JOIN LATERAL unnest(qs.lx) AS l(lexeme)
      WHERE $15::boolean AND cardinality(qs.lx) > 1
        AND (x.words @@ phraseto_tsquery('simple', l.lexeme)
          OR ($3::text IS NOT NULL AND l.lexeme = ANY(qs.last_lx) AND x.words @@ to_tsquery('simple', $3::text || ':*')))
      GROUP BY x.thread_id, qs.lx
      HAVING count(DISTINCT l.lexeme) = cardinality(qs.lx)
    ),
    hits AS MATERIALIZED (
      SELECT t.id, #{activity_sql(view)} AS activity,
        CASE WHEN coalesce(per.n_full, 0) > 0 THEN per.n_full ELSE coalesce(per.n_some, 0) END AS n,
        (own.hit AND ts_filter(s.words, '{a,b}') @@ qs.mq) OR own.shipped AS titled,
        CASE WHEN coalesce(per.n_full, 0) > 0 THEN per.occ_full ELSE coalesce(per.occ_some, 0) END
          + CASE WHEN $11::text IS NULL AND $12::text IS NULL THEN #{occ_sql("s.words")} ELSE 0 END
          + own.shipped::int AS occ,
        own.shipped,
        $6::boolean AND (coalesce(per.n_full, 0) > 0 OR own.hit) AS whole,
        $6::boolean AND coalesce(per.n_full, 0) > 0 AS full,
        coalesce(per.in_order, false) OR (qs.in_order IS NOT NULL AND $11::text IS NULL AND $12::text IS NULL
          AND position(qs.in_order in #{plain_sql("t.title")}) > 0) AS in_order
      FROM threads t
      #{seen_sql(view)}
      CROSS JOIN qs
      LEFT JOIN thread_search s ON s.workspace_id = t.workspace_id AND s.thread_id = t.id
      LEFT JOIN per ON per.thread_id = t.id
      LEFT JOIN spread ON spread.thread_id = t.id
      CROSS JOIN LATERAL (SELECT
        ($11::text IS NULL AND $12::text IS NULL AND s.words @@ qs.mq) IS TRUE AS hit,
        (qs.version IS NOT NULL AND $11::text IS NULL AND $12::text IS NULL AND EXISTS (
          SELECT 1 FROM releases r WHERE r.workspace_id = t.workspace_id AND t.id = ANY(r.thread_ids)
            AND lower(r.version) = qs.version)) AS shipped
        OFFSET 0) own
      WHERE t.workspace_id = $W #{which_sql(which)}
        AND (own.hit OR own.shipped OR coalesce(per.n_full, 0) > 0 OR spread.thread_id IS NOT NULL)
    )
    SELECT h.id, h.titled, h.occ, h.n, (extract(epoch from h.activity) * 1000)::bigint, h.shipped,
      h.whole, h.in_order, h.full, count(*) OVER ()
    FROM hits h
    ORDER BY h.in_order DESC, h.titled DESC, h.whole DESC, h.occ DESC, h.activity DESC, h.id DESC
    LIMIT $14
    """
  end

  # $14 the threads, $15 how many messages of each: of a thread's
  # messages that hold every word, or, when it has none, of those that
  # hold any. The best first: one the named person wrote (a search of a
  # name and words), then one that holds a word the thread's own words
  # do not (`logo 44px`: the message that says 44px, not one more that
  # says logo), then the one the words stand closest and most often in,
  # then the newest.
  defp best_sql(view) do
    """
    WITH #{@qs},
    ranked AS (
      SELECT c.thread_id, c.message_id,
        row_number() OVER (PARTITION BY c.thread_id
          ORDER BY c.named DESC, c.fresh DESC, c.rank DESC, c.message_id DESC) AS place
      FROM (
        SELECT ms.thread_id, ms.message_id, #{@full} AS whole,
          bool_or(#{@full}) OVER (PARTITION BY ms.thread_id) AS some_full,
          (qs.rq IS NOT NULL AND m.user_id = $9::text::uuid) IS TRUE AS named,
          EXISTS (SELECT 1 FROM unnest(qs.lx) AS l(lexeme)
            WHERE ms.words @@ phraseto_tsquery('simple', l.lexeme)
              AND (s.words @@ phraseto_tsquery('simple', l.lexeme)) IS NOT TRUE) AS fresh,
          ts_rank_cd(ms.words, qs.aq) AS rank
        FROM message_search ms
        JOIN messages m ON m.workspace_id = ms.workspace_id AND m.id = ms.message_id
        LEFT JOIN thread_search s ON s.workspace_id = ms.workspace_id AND s.thread_id = ms.thread_id
        CROSS JOIN qs
        WHERE ms.workspace_id = $W AND ms.thread_id = ANY($14::bigint[]) AND #{some_sql(view)}
      ) c
      WHERE c.whole OR NOT c.some_full
    )
    #{marked_sql()}
    FROM ranked k
    JOIN messages m ON m.workspace_id = $W AND m.id = k.message_id
    LEFT JOIN grids g ON g.workspace_id = m.workspace_id AND g.message_id = m.id
    CROSS JOIN qs
    CROSS JOIN LATERAL (SELECT left(message_search_text(m.approval_title, m.body, g.variants || g.pages), 20000) AS text
      OFFSET 0) x
    WHERE k.place <= $15
    ORDER BY k.thread_id, k.place
    """
  end

  # A message's thread, its id, its text, and the loosened text with the
  # matched words marked.
  defp marked_sql do
    """
    SELECT m.thread_id, m.id, x.text,
      ts_headline(qs.cfg, message_search_loose(x.text), qs.aq, 'HighlightAll=true, ' || #{@shared.marks})
    """
  end

  # $14 the thread, $15 the most ids: its matching messages, oldest first.
  defp thread_sql(view) do
    """
    WITH #{@qs}
    #{marked_sql()}
    FROM message_search ms
    JOIN messages m ON m.workspace_id = ms.workspace_id AND m.id = ms.message_id
    LEFT JOIN grids g ON g.workspace_id = m.workspace_id AND g.message_id = m.id
    CROSS JOIN qs
    CROSS JOIN LATERAL (SELECT left(message_search_text(m.approval_title, m.body, g.variants || g.pages), 20000) AS text
      OFFSET 0) x
    WHERE ms.workspace_id = $W AND ms.thread_id = $14 AND #{match_sql(view)}
    ORDER BY m.id
    LIMIT $15
    """
  end

  defp params(asked, all?) do
    w = asked.w
    {name, rest} = asked.named || {nil, nil}

    {from_user, from_agent} =
      case asked.from do
        {:user, id} -> {id, nil}
        {:agent, kind} -> {nil, Atom.to_string(kind)}
        nil -> {nil, nil}
      end

    Search.shared_params(w, all?) ++
      [Rules.loose(w.all), w.head && Rules.loose(w.head), name, rest && Rules.loose(rest), from_user, from_agent] ++
      [asked.version]
  end

  # The three every statement takes after its own two.
  defp more(asked) do
    alts = Map.get(asked, :alts, [])
    words = alts |> Enum.flat_map(fn {_q, words} -> words end) |> Enum.uniq()

    [
      Enum.map(alts, fn {q, _words} -> q end),
      if(words != [], do: Enum.join(words, " or ")),
      Map.get(asked, :in_order)
    ]
  end

  defp any?(%{w: w}), do: w.any != "" or w.last != nil

  # Plain words: no phrase, nothing left out.
  defp plain?(%{w: w}), do: not String.match?(w.all, ~r/"|(^|\s)-/u)

  @doc """
  The threads a search finds, best first, `limit` at most: `%{matched:
  "all" | "any", count, found: [%{thread_id, titled, matches, messages,
  at_ms, shipped, best: [%{id, parts}]}]}`. Every word first; when
  no thread holds every word, any word. `count` is every thread the
  search matches; `messages`, how many of the thread's messages match;
  `best`, its best two, each the words around its first match as parts
  (plain, marked, plain, ...); `shipped`, that the release the search
  names shipped it; `whole`, that one message or the thread's own words
  hold every word; `message_matched`, `"all"` when the messages counted
  each hold every word, `"any"` when they hold only some (the thread
  was found by words spread between them, or by any word); `in_order`,
  that the words stand in order as typed in its title or a message.
  Run it inside `Slots.bounded/2`.
  """
  @spec run(Scope.t(), view(), asked(), pos_integer()) :: map()
  def run(%Scope{} = scope, view, asked, limit \\ Rules.results()) do
    sql = threads_sql(view, asked.which)

    {matched, all?, rows} =
      case Store.run!(scope, sql, params(asked, true) ++ [limit, plain?(asked)] ++ more(asked)).rows do
        [] ->
          if any?(asked),
            do: {"any", false, Store.run!(scope, sql, params(asked, false) ++ [limit, false] ++ more(asked)).rows},
            else: {"all", true, []}

        rows ->
          {"all", true, rows}
      end

    ids = Enum.map(rows, &hd/1)

    best =
      if ids == [] do
        %{}
      else
        scope
        |> Store.run!(best_sql(view), params(asked, all?) ++ [ids, Rules.shown_messages()] ++ more(asked))
        |> Map.fetch!(:rows)
        |> Enum.group_by(&hd/1, fn [_thread, id, text, marked] ->
          %{id: id, parts: text |> Rules.restore(marked) |> Rules.snippet()}
        end)
      end

    %{
      matched: matched,
      all?: all?,
      count: if(rows == [], do: 0, else: rows |> hd() |> List.last()),
      found:
        Enum.map(rows, fn [id, titled, occ, n, at_ms, shipped, whole, in_order, full, _count] ->
          %{
            thread_id: id,
            titled: titled,
            matches: occ,
            messages: n,
            at_ms: at_ms,
            shipped: shipped,
            whole: whole,
            in_order: in_order,
            message_matched: if(full, do: "all", else: "any"),
            best: Map.get(best, id, [])
          }
        end)
    }
  end

  @doc """
  The messages of one thread a search matches, oldest first,
  `Rules.max_matches/0` at most: `%{matched, ids, words}`; `words`, the
  words the database marked in them, lowercase, each once (what a page
  marks in the thread it shows). Those that hold every word, or, when
  none does, those that hold any: the messages `run/4` counts for the
  thread. Run it inside `Slots.bounded/2`.
  """
  @spec in_thread(Scope.t(), view(), integer(), asked()) :: map()
  def in_thread(%Scope{} = scope, view, thread_id, asked) do
    sql = thread_sql(view)

    run = fn all? ->
      Store.run!(scope, sql, params(asked, all?) ++ [thread_id, Rules.max_matches()] ++ more(asked)).rows
    end

    {matched, rows} =
      case run.(true) do
        [] -> if any?(asked), do: {"any", run.(false)}, else: {"all", []}
        rows -> {"all", rows}
      end

    %{
      matched: matched,
      ids: Enum.map(rows, fn [_thread, id, _text, _marked] -> id end),
      words:
        rows
        |> Enum.flat_map(fn [_thread, _id, text, marked] -> text |> Rules.restore(marked) |> Rules.marked_words() end)
        |> Enum.uniq()
        |> Enum.take(64)
    }
  end

  @doc """
  The stems the workspace's texts hold that start with one of `letters`
  (a mistyped word's nearest is looked for among them:
  `Rules.near/2`): `[{stem, texts}]`, of the messages the view may read,
  the threads' own words, the docs' and (for people, who read them) the
  skills', plain stems only. Run it inside
  `Slots.bounded/2`.
  """
  @spec vocabulary(Scope.t(), view(), [String.t()]) :: [{String.t(), non_neg_integer()}]
  def vocabulary(_scope, _view, []), do: []

  def vocabulary(%Scope{} = scope, view, letters) do
    scope
    |> Store.run!(
      """
      SELECT u.lexeme, count(*)::int FROM (
        SELECT ms.words AS v FROM message_search ms
        JOIN messages m ON m.workspace_id = ms.workspace_id AND m.id = ms.message_id
        WHERE ms.workspace_id = $W #{read_sql(view)}
        UNION ALL
        SELECT s.words FROM thread_search s WHERE s.workspace_id = $W
        UNION ALL
        SELECT d.search FROM docs d WHERE d.workspace_id = $W AND NOT d.superseded AND d.deleted_at IS NULL
        #{skills_words(view)}
      ) x
      CROSS JOIN LATERAL unnest(x.v) u
      WHERE left(u.lexeme, 1) = ANY($1::text[]) AND u.lexeme ~ '^[a-z0-9]+$'
      GROUP BY u.lexeme
      """,
      [letters]
    )
    |> Map.fetch!(:rows)
    |> Enum.map(fn [stem, n] -> {stem, n} end)
  end

  # A skill's words, parsed as the search runs (`Aveline.Skills.Search`:
  # a handful of rows, nothing stored). An agent's search reads no skill.
  defp skills_words(:people) do
    "UNION ALL SELECT to_tsvector('#{@shared.lang}'::regconfig, k.name || ' ' || coalesce(k.description, '') || ' ' || k.body) " <>
      "FROM skills k WHERE k.workspace_id = $W"
  end

  defp skills_words(_view), do: ""

  @doc """
  The stems of a search's plain words, in the search's own
  configuration: `[{word, stem}]` (`stem` "" for a word the
  configuration drops). No table is read.
  """
  @spec stems(String.t()) :: [{String.t(), String.t()}]
  def stems(q) do
    case SearchRules.words(q).any |> String.split(" or ", trim: true) do
      [] ->
        []

      words ->
        Aveline.Repo.query!(
          "SELECT w.word, (SELECT string_agg(l, ' ') FROM unnest(tsvector_to_array(to_tsvector($1::text::regconfig, w.word))) l) " <>
            "FROM unnest($2::text[]) WITH ORDINALITY AS w(word, n) ORDER BY w.n",
          [@shared.lang, words]
        ).rows
        |> Enum.map(fn [word, stem] -> {word, stem || ""} end)
    end
  end
end
