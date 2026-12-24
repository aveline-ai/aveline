defmodule Aveline.Skills.Search do
  @moduledoc """
  Searching a workspace's skills as its docs are searched (docs/api.md,
  "Searching everything"): the same words, forms, phrases and minus
  (`Aveline.Docs.SearchRules.words/2`, the docs search's own queries),
  over the skills THIS workspace holds now (the statement carries
  `workspace_id`). A skill's name is its title, what its frontmatter
  says it is for (`description`) its summary, and `SKILL.md` after its
  frontmatter its body.

  **Nothing is stored for it.** The text is parsed as the search runs:
  a workspace holds a handful of skills, and a sync replaces them
  (`Aveline.Skills.Store.sync/4`), so a search reads the rows a sync
  left and can never show a skill that was removed, or words a skill no
  longer has. No column, no index, no migration.

  The frontmatter is taken off the body by its fences (a first line
  `---`, a later line `---` or `...`), as `Aveline.Skills.Frontmatter`
  reads them when lines end in `\\n` or `\\r\\n`; a text it does not see
  a frontmatter in is searched whole.

  Ranked as a doc is among threads (`Aveline.Search.Rules.merge/6`):
  every word in the name first, then the most matches (`matches/3`: one
  not named for the words counts for less than one match), then the one
  synced last. Marks travel as the docs search's do (never HTML).
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.{Search, SearchRules}

  @shared Search.shared()

  # What a skill is for, in a result: this many characters at most; from
  # its start when the first match is within `@lead` of it, else from
  # about `@before` characters before that match.
  @described 160
  @lead 90
  @before 60

  # A SKILL.md's frontmatter, to its closing fence. Non-greedy from its
  # first atom on, so the whole match is the shortest one: it ends at
  # the first closing fence, not the last `---` line of the text.
  @frontmatter "'^(?:' || chr(65279) || ')??---[ \\t]*\\r?\\n(?:.*?\\n)??(?:---|\\.\\.\\.)[ \\t]*(?:\\r?\\n|$)'"

  @search """
  WITH #{@shared.qs},
  hits AS (
    SELECT s.id, s.name, s.description, s.updated_at, y.commit_sha, b.text AS body, v.vt, v.vs, v.vb
    FROM skills s
    JOIN skill_syncs y ON y.workspace_id = s.workspace_id AND y.id = s.sync_id
    CROSS JOIN qs
    CROSS JOIN LATERAL (SELECT regexp_replace(translate(s.body, #{@shared.private}, ''), #{@frontmatter}, '') AS text
      OFFSET 0) b
    CROSS JOIN LATERAL (SELECT
      to_tsvector(qs.cfg, s.name) AS vt,
      to_tsvector(qs.cfg, coalesce(s.description, '')) AS vs,
      to_tsvector(qs.cfg, b.text) AS vb
      OFFSET 0) v
    WHERE s.workspace_id = $W AND (v.vt || v.vs || v.vb) @@ qs.mq
  ),
  ranked AS (
    SELECT h.*,
      CASE WHEN h.vt @@ qs.mq THEN 3 WHEN h.vs @@ qs.mq THEN 2 WHEN h.vb @@ qs.mq THEN 1 ELSE 0 END AS tier,
      (SELECT coalesce(sum(cardinality(u.positions)), 0) FROM unnest(h.vt || h.vs || h.vb) u
        WHERE u.lexeme = ANY(qs.lx) OR ($3::text IS NOT NULL AND starts_with(u.lexeme, $3::text)))::int AS occ,
      (SELECT coalesce(sum(cardinality(u.positions)), 0) FROM unnest(h.vt || h.vs) u
        WHERE u.lexeme = ANY(qs.lx) OR ($3::text IS NOT NULL AND starts_with(u.lexeme, $3::text)))::int AS head,
      h.vt @@ qs.aq AS in_t, h.vs @@ qs.aq AS in_s, h.vb @@ qs.aq AS in_b,
      -- Its name and what it is for hold the search between them
      -- (every word, when every word is asked), and how many words the
      -- search is: its stems, not the query's nodes (a last word matched
      -- as a prefix too is one word and two nodes).
      (h.vt || h.vs) @@ qs.mq AS headed,
      cardinality(qs.lx) AS nodes
    FROM hits h CROSS JOIN qs
  ),
  top AS (
    SELECT r.*, count(*) OVER () AS matching
    FROM ranked r
    ORDER BY (r.tier >= 3) DESC, r.headed DESC, r.occ DESC, r.updated_at DESC, r.id DESC
    LIMIT $7
  )
  SELECT t.name, t.description, t.commit_sha, (extract(epoch from t.updated_at) * 1000)::bigint,
    t.in_t, t.in_s, t.in_b,
    CASE WHEN t.in_t THEN ts_headline(qs.cfg, translate(t.name, #{@shared.private}, ''), qs.aq,
      'HighlightAll=true, ' || #{@shared.marks}) END,
    CASE WHEN t.in_s THEN ts_headline(qs.cfg, translate(t.description, #{@shared.private}, ''), qs.aq,
      'HighlightAll=true, ' || #{@shared.marks}) END,
    CASE WHEN t.in_b THEN coalesce((
      SELECT jsonb_agg(jsonb_build_array(s.heading,
        ts_headline(qs.cfg, left(s.text, 20000), qs.aq,
          'MaxFragments=2, MaxWords=20, MinWords=10, ' || #{@shared.marks} || ', FragmentDelimiter=' || chr(57346)))
        ORDER BY s.rank DESC, s.n)
      FROM (
        SELECT p.n, p.heading, p.text, ts_rank_cd(to_tsvector(qs.cfg, p.text), qs.mq) AS rank
        FROM (
          -- The body's sections, as the docs search cuts a doc's
          -- (`Aveline.Docs.Search`): a heading line outside a fence starts
          -- one. A fence's own lines (its backticks) are no words of it.
          SELECT h.sec AS n, max(h.heading) AS heading,
            string_agg(h.line, E'\n' ORDER BY h.ln) FILTER (WHERE NOT h.is_head AND NOT h.fence) AS text
          FROM (
            SELECT f.ln, f.line, f.is_head, f.fence,
              CASE WHEN f.is_head THEN substring(f.line from '^\#{1,6}[ \t]+(.*)$') END AS heading,
              sum(f.is_head::int) OVER (ORDER BY f.ln) AS sec
            FROM (
              SELECT l.ln, l.line, l.fence,
                l.line ~ '^\#{1,6}[ \t]' AND coalesce(sum(l.fence::int) OVER
                  (ORDER BY l.ln ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING), 0) % 2 = 0 AS is_head
              FROM (
                SELECT x.ln, x.line, x.line ~ '^ {0,3}(```|~~~)' AS fence
                FROM regexp_split_to_table(t.body, E'\n') WITH ORDINALITY AS x(line, ln)
              ) l
            ) f
          ) h
          GROUP BY h.sec
        ) p
        WHERE to_tsvector(qs.cfg, p.text) @@ qs.aq
        ORDER BY rank DESC, p.n
        LIMIT 2
      ) s), '[]'::jsonb) ELSE '[]'::jsonb END,
    t.tier, t.occ, t.head, t.headed, t.nodes, t.matching
  FROM top t CROSS JOIN qs
  ORDER BY (t.tier >= 3) DESC, t.headed DESC, t.occ DESC, t.updated_at DESC, t.id DESC
  """

  @doc """
  The skills matching `q`, best first, `limit` at most (`opts`: `prefix`,
  `limit`): `{:ok, %{matched: "all" | "any", count, results: [result]}}`,
  or what a bounded search answers when it cannot (`Search.bounded/2`).
  Every word first, then any word, as the docs search. A result is
  `%{name, description, commit, at_ms, matched_in, name_parts,
  description_parts, snippets, titled, headed, every, matches}`: `matched_in` of
  `name`, `description`, `body`; `name_parts` the name with its matching
  words marked (nil when it holds none); `description_parts` the words around the match in what it is
  for (nil when it holds none); `snippets` up to two of the body, each
  under its heading; `count`, every skill the search matches.

  `headed`: the skill's name and what it is for hold every word between
  them; `strong`, whether any skill found is. A `SKILL.md` is long
  enough to hold most sets of three words somewhere, so a skill that
  holds every word only with its text does not make the search one of
  every word (`Aveline.Search.Rules.merge/6`): when no skill found is
  `headed` (and the search is of more than one word), `loose` is the
  any-word answer as well, the skills to list beside the docs and
  threads that hold some of the words; in it a skill that holds every
  word (in its text) says so (`every`), and stands above what holds
  only some. A search that is one quoted phrase and nothing else is
  always `strong`: a phrase is found as it was typed.
  """
  @spec run(Scope.t(), String.t(), keyword()) :: {:ok, map()} | {:error, :busy | :slow | :unreadable}
  def run(%Scope{} = scope, q, opts \\ []) do
    w = SearchRules.words(q, opts)
    limit = Keyword.get(opts, :limit, Search.results())
    params = fn all? -> Search.shared_params(w, all?) ++ [limit] end

    Search.bounded(fn ->
      any = fn -> found("any", Store.run!(scope, @search, params.(false)).rows) end

      case Store.run!(scope, @search, params.(true)).rows do
        [] when w.any != "" or w.last != nil ->
          any.()

        rows ->
          all = found("all", rows)

          cond do
            # A search that is one quoted phrase is held as it was typed:
            # no accident of a long text. (A quote around one word of
            # several, or with bare words beside it, is no such thing.)
            String.match?(String.trim(q), ~r/^"[^"]+"$/u) -> %{all | strong: true}
            all.strong or (w.any == "" and w.last == nil) -> all
            true -> Map.put(all, :loose, loose(any.(), all))
          end
      end
    end)
  end

  @doc """
  What a skill is for, from where a result's row shows it: its start
  when the first marked word is near it, else from a word a little
  before that word (an ellipsis says words were left out), so the
  row's lines always hold a match.
  """
  @spec around(String.t()) :: String.t()
  def around(marked) do
    case String.split(marked, <<0xE000::utf8>>, parts: 2) do
      [before, rest] ->
        if String.length(before) <= @lead do
          marked
        else
          kept = String.slice(before, -@before..-1//1)

          kept =
            case String.split(kept, ~r/\s+/u, parts: 2) do
              [_cut, words] -> words
              [whole] -> whole
            end

          "… " <> kept <> <<0xE000::utf8>> <> rest
        end

      [_no_mark] ->
        marked
    end
  end

  @doc """
  How many matches a skill counts for among docs and threads
  (`Aveline.Search.Rules.merge/6`). One named for the words (`named?`:
  every word is in its name) counts the times they stand in its name
  and in what it is for, as a doc's title and summary count. Any other
  counts for less than one match however often it says a word: a skill
  is thousands of words of prose written to be matched (what it is for
  lists when to use it), a message is a line. So a skill found in what
  it is for, or only in its text, comes after any doc or thread that
  says the word; among such skills one found in what it is for comes
  before one found only in its text, and then the one that says it
  most.
  """
  @spec matches(boolean(), non_neg_integer(), non_neg_integer()) :: number()
  def matches(named?, head, occ), do: matches(named?, false, head, occ)

  @doc """
  `matches/3`, and: a search of two words or more that a skill's name
  and what it is for hold whole between them (`phrased?`) counts 1, as
  a message that says them once: the skill described by the very words
  asked is not left to the second page of a busy workspace. One word
  stays under 1.
  """
  @spec matches(boolean(), boolean(), non_neg_integer(), non_neg_integer()) :: number()
  def matches(true, _phrased?, head, _occ), do: max(head, 1)
  def matches(false, true, _head, _occ), do: 1
  def matches(false, false, head, occ), do: do_matches(head, occ)

  defp do_matches(head, _occ) when head > 0, do: 0.5 + min(head, 49) / 100
  defp do_matches(0, occ), do: min(occ, 49) / 100

  # The any-word answer, each skill that holds every word marked so.
  defp loose(any, all) do
    every = MapSet.new(all.results, & &1.name)
    %{any | results: Enum.map(any.results, &%{&1 | every: MapSet.member?(every, &1.name)})}
  end

  # Each row says last how many there are in all.
  defp found(matched, rows) do
    count = if rows == [], do: 0, else: rows |> hd() |> List.last()
    results = Enum.map(rows, &result(&1, matched == "all"))
    %{matched: matched, count: count, results: results, strong: Enum.any?(results, & &1.headed)}
  end

  defp result(
         [
           name,
           description,
           commit,
           at_ms,
           in_t,
           in_s,
           in_b,
           named,
           described,
           snippets,
           tier,
           occ,
           head,
           headed,
           nodes,
           _n
         ],
         all?
       ) do
    headed = all? and headed

    %{
      name: name,
      description: description,
      commit: commit,
      at_ms: at_ms,
      matched_in: for({f, true} <- [{"name", in_t}, {"description", in_s}, {"body", in_b}], do: f),
      name_parts: named && SearchRules.parts(named, 200),
      description_parts: described && SearchRules.parts(around(described), @described),
      snippets: Search.snippets_of(snippets),
      titled: tier >= 3,
      headed: headed,
      every: all?,
      matches:
        cond do
          # More than one word, whole in its name and what it is for.
          all? -> matches(tier >= 3, headed and nodes > 1, head, occ)
          # Among any-word results a name holds one of the words, not the
          # search: it counts once, not every time what it is for says it.
          tier >= 3 -> 1
          true -> matches(false, false, head, occ)
        end
    }
  end
end
