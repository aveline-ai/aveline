defmodule Aveline.Search.Rules do
  @moduledoc """
  Pure: data in, data out. The one search over docs, threads, messages
  and skills (docs/api.md, "Searching everything"): what its parameters
  and the forms typed among its words ask, how a message's words are
  loosened, how a mark made in the loosened text is put back on the
  text itself, the order of docs and threads together, and the word a
  mistyped one is nearest to.

  The words of a search, its marks and its bounds are the docs search's
  (`Aveline.Docs.SearchRules`).
  """

  alias Aveline.Docs.SearchRules

  defmodule Asked do
    @moduledoc """
    A search as asked. `q`: the words, the typed forms taken out (nil:
    none left). `kinds`: everything, threads (and their messages),
    docs or skills. `which`: open threads, archived ones, or all. `from`: whose
    messages, as written (nil: anyone's). `prefix`: the last word is
    unfinished. `offset`: how many of the best results to pass over.
    """
    @enforce_keys [:q, :kinds, :which, :from, :prefix]
    defstruct [:q, :kinds, :which, :from, :prefix, tags: [], offset: 0]

    @type t :: %__MODULE__{
            q: String.t() | nil,
            kinds: :all | :threads | :docs | :skills,
            which: :open | :archived | :all,
            from: String.t() | nil,
            prefix: boolean(),
            tags: [String.t()],
            offset: non_neg_integer()
          }
  end

  @results 20
  @max_offset 1000
  @snippet SearchRules.snippet_chars()
  @lead 48

  @doc "The most results a search answers with, docs and threads together."
  @spec results() :: pos_integer()
  def results, do: @results

  @doc "How many searches a person may make in a minute."
  @spec per_minute() :: pos_integer()
  def per_minute, do: 240

  @doc "The most messages a found thread shows; the rest are counted."
  @spec shown_messages() :: pos_integer()
  def shown_messages, do: 2

  @doc "The most matching messages of one thread the stepper is given."
  @spec max_matches() :: pos_integer()
  def max_matches, do: 500

  # ---------- What is asked ----------

  @doc """
  `?q=&in=&state=&from=&prefix=` as asked. Among the words, outside
  quotes, a form says the same as a parameter and wins over it:
  `in:docs`, `in:threads`, `in:skills`, `in:all`; `is:open`, `is:archived`, `is:all`;
  `from:NAME`; `tag:TAG`, once for each tag (or `tag=a,b`, as the docs'
  list takes it): the docs the tags filter to (`Aveline.Docs.TagFilter`),
  and so docs alone, whatever `in` says (a thread has no tags). A form
  with a value it does not know (`is:late`, a tag no tag is written as) is left
  among the words. With no parameter and no form: everything, open and
  archived, anyone's. `q` with no word left is no search (`q: nil`); one
  too long, not text or with a NUL is refused (the docs search's rule).
  """
  @spec parse(map()) :: {:ok, Asked.t()} | {:error, {:search, :too_long | :not_text | :nul}}
  def parse(params) when is_map(params) do
    case SearchRules.query(params["q"]) do
      {:ok, nil} ->
        {:ok, asked(nil, %{}, params, false)}

      {:ok, q} ->
        {words, forms, last_is_word?} = forms(q)
        prefix = params["prefix"] in ["1", "true"] and last_is_word? and not String.match?(params["q"], ~r/\s$/u)
        {:ok, asked(if(words == "", do: nil, else: words), forms, params, prefix)}

      {:error, {:invalid, :search, why}} ->
        {:error, {:search, why}}
    end
  end

  defp asked(q, forms, params, prefix) do
    tags = if(forms[:tags], do: Enum.reverse(forms[:tags]), else: tags(params["tag"]))

    %Asked{
      q: q,
      kinds: if(tags != [], do: :docs, else: forms[:in] || kinds(params["in"]) || :all),
      which: forms[:is] || which(params["state"]) || :all,
      from: forms[:from] || from(params["from"]),
      prefix: q != nil and prefix,
      tags: tags,
      offset: offset(params["offset"])
    }
  end

  # How many results to pass over: a whole number from 0; anything else
  # is none, and one past the most is the most.
  defp offset(v) when is_integer(v) and v >= 0, do: min(v, @max_offset)

  defp offset(v) when is_binary(v) do
    case Integer.parse(v) do
      {n, ""} when n >= 0 -> min(n, @max_offset)
      _ -> 0
    end
  end

  defp offset(_), do: 0

  defp kinds(v) when v in ["docs", "doc"], do: :docs
  defp kinds(v) when v in ["threads", "thread", "messages"], do: :threads
  defp kinds(v) when v in ["skills", "skill"], do: :skills
  defp kinds("all"), do: :all
  defp kinds(_), do: nil

  defp which("open"), do: :open
  defp which("archived"), do: :archived
  defp which("all"), do: :all
  defp which(_), do: nil

  defp from(name) when is_binary(name) do
    case String.trim(name) do
      "" -> nil
      n -> String.slice(n, 0, 64)
    end
  end

  defp from(_), do: nil

  defp tag(v) when is_binary(v) do
    t = v |> String.trim() |> String.downcase()
    if Aveline.Docs.Rules.tag?(t), do: t
  end

  defp tag(_), do: nil

  # `tag=a,b`: each a tag as tags are written, each once, as many as a
  # filter may hold; anything else is no tag at all.
  defp tags(v) when is_binary(v) do
    found = v |> String.split(",", trim: true) |> Enum.map(&tag/1) |> Enum.uniq()
    if Enum.all?(found) and length(found) <= Aveline.Docs.Rules.max_tags(), do: found, else: []
  end

  defp tags(_), do: []

  # The words with the forms taken out, the forms, and whether the last
  # token is a word (a form typed last is not an unfinished word).
  defp forms(q) do
    {kept, forms, _in_quote, last_is_word?} =
      q
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.reduce({[], %{}, false, false}, fn token, {kept, forms, in_quote, _} ->
        quotes = token |> String.graphemes() |> Enum.count(&(&1 == "\""))
        closes = if rem(quotes, 2) == 1, do: not in_quote, else: in_quote

        case if(in_quote or quotes > 0, do: nil, else: form(token)) do
          nil ->
            {[token | kept], forms, closes, true}

          {:tag, tag} ->
            {kept, Map.update(forms, :tags, [tag], &if(tag in &1, do: &1, else: [tag | &1])), closes, false}

          {key, value} ->
            {kept, Map.put(forms, key, value), closes, false}
        end
      end)

    {kept |> Enum.reverse() |> Enum.join(" "), forms, last_is_word?}
  end

  defp form(token) do
    case Regex.run(~r/^(from|in|is|tag):(.+)$/iu, token) do
      [_, key, value] ->
        case {String.downcase(key), String.downcase(value)} do
          {"in", v} -> if(k = kinds(v), do: {:in, k})
          {"is", v} -> if(w = which(v), do: {:is, w})
          {"from", _} -> if(f = from(String.trim_leading(value, "@")), do: {:from, f})
          {"tag", v} -> if(t = tag(v), do: {:tag, t})
        end

      _ ->
        nil
    end
  end

  @doc """
  Whose messages `from` names, among the workspace's `people` (`[{id,
  username}]`): `{:user, id}` for a person by username (any case),
  `{:agent, :deployer}` for `deployer`, `{:agent, :any}` for `agent` or
  `agents`, `:nobody` for a name no one here has, nil for none asked.
  """
  @spec whose(String.t() | nil, [{String.t(), String.t()}]) ::
          nil | :nobody | {:user, String.t()} | {:agent, :any | :deployer}
  def whose(nil, _people), do: nil

  def whose(written, people) do
    name = String.downcase(written)

    cond do
      person = Enum.find(people, fn {_id, username} -> String.downcase(username) == name end) ->
        {:user, elem(person, 0)}

      name == "deployer" ->
        {:agent, :deployer}

      name in ["agent", "agents"] ->
        {:agent, :any}

      true ->
        :nobody
    end
  end

  @doc """
  A person named among the words: `{user_id, rest}` when one plain word
  (not negated, not in quotes) is a person's username and other words
  are left, so "mara crop" also finds what mara said about crop; else
  nil. The first such word counts.
  """
  @spec named(String.t(), [{String.t(), String.t()}]) :: {String.t(), String.t()} | nil
  def named(q, people) do
    tokens = String.split(q, ~r/\s+/u, trim: true)
    by_name = Map.new(people, fn {id, username} -> {String.downcase(username), id} end)

    if String.contains?(q, "\"") do
      nil
    else
      Enum.find_value(Enum.with_index(tokens), fn {token, i} ->
        id = Map.get(by_name, token |> String.trim_leading("@") |> String.downcase())
        rest = tokens |> List.delete_at(i) |> Enum.join(" ")
        if id && String.match?(rest, ~r/(^|\s)[\p{L}\p{N}]/u), do: {id, rest}
      end)
    end
  end

  @doc """
  The release a search names (`v28`, any case, alone or among other
  words: "what shipped in v30"), lowercase; nil when no word is one.
  The first such word counts. A thread shipped in that release is
  found by it, whatever the other words are.
  """
  @spec version(String.t()) :: String.t() | nil
  def version(q) do
    q
    |> String.downcase()
    |> String.split(~r/[\s?!,;]+/u, trim: true)
    |> Enum.find(&String.match?(&1, ~r/^v\d+(\.\d+)*$/))
  end

  # ---------- The same words, written another way ----------

  @alternates 6

  @doc """
  A search of plain words read the other ways a person writes the same
  thing, `#{@alternates}` at most: `[{q, words}]`, each `q` the whole
  search with one thing written differently (loosened, as `loose/1`
  does), `words` the words that differ (for the marks).

    * two neighbours as one word: `time zone` also reads `timezone`,
      `visual viewport` reads `visualviewport`, `25 mb` reads `25mb`;
    * a word of two glued by a capital: `visualViewport` also reads the
      phrase `visual viewport`. A digit glued to letters (`25mb`, `2fa`,
      `3am`, `10x`) is read as typed alone: the stored words already
      hold `25mb` for "25 MB", and parted, a lone digit would count as a
      word and find anything with a 2 in it;
    * a number's digit groups: `50000` also reads `50 000` (what the
      parser makes of `50,000`), and `50,000` reads `50000`.

  None for a search with a phrase or a word left out.
  """
  @spec alternates(String.t()) :: [{String.t(), [String.t()]}]
  def alternates(q) when is_binary(q) do
    tokens = String.split(q, ~r/\s+/u, trim: true)

    if String.match?(q, ~r/"|(^|\s)-/u) do
      []
    else
      # A number's parts are read as the phrase alone: a lone "50" or
      # "000" is no word of the search (none for the any-word pass, none
      # marked).
      splits =
        for {token, i} <- Enum.with_index(tokens), words = split(token), words != nil do
          {List.replace_at(
             tokens,
             i,
             if(match?([_], words), do: hd(words), else: ~s(") <> Enum.join(words, " ") <> ~s("))
           ), if(match?([_, _ | _], words) and String.match?(token, ~r/^\d+$/), do: [], else: words)}
        end

      joins =
        for {[a, b], i} <- tokens |> Enum.chunk_every(2, 1, :discard) |> Enum.with_index(),
            String.match?(a, ~r/^[\p{L}\p{N}]+$/u) and String.match?(b, ~r/^[\p{L}\p{N}]+$/u),
            not (String.match?(a, ~r/^\d+$/) and String.match?(b, ~r/^\d+$/)) do
          {tokens |> List.replace_at(i, a <> b) |> List.delete_at(i + 1), [a <> b]}
        end

      (splits ++ joins)
      |> Enum.take(@alternates)
      |> Enum.map(fn {tokens, words} -> {tokens |> Enum.join(" ") |> loose(), Enum.map(words, &String.downcase/1)} end)
    end
  end

  # A word that is two glued, as its parts; nil for any other.
  defp split(token) do
    cond do
      String.match?(token, ~r/^\d{1,3}(,\d{3})+$/) ->
        [String.replace(token, ",", "")]

      String.match?(token, ~r/^\d{4,}$/) ->
        token
        |> String.reverse()
        |> String.graphemes()
        |> Enum.chunk_every(3)
        |> Enum.map(&(&1 |> Enum.join() |> String.reverse()))
        |> Enum.reverse()

      String.match?(token, ~r/^[\p{L}\p{N}]*[\p{Ll}\p{N}]\p{Lu}[\p{L}\p{N}]*$/u) ->
        ~r/(?<=[\p{Ll}\p{N}])(?=\p{Lu})/u |> Regex.split(token) |> Enum.reject(&(&1 == ""))

      true ->
        nil
    end
  end

  @doc """
  A search of two plain words or more as one line of text to look for
  in order, as it was typed (lowercase, each run of anything but letters
  and digits one space, a space before it, and one after unless the
  last word is unfinished): what a message's text is compared with, so
  "is production down" stands in "Is production down?" and not in
  "the product docs went down". Nil for one word, a phrase or a word
  left out.
  """
  @spec in_order(String.t(), boolean()) :: String.t() | nil
  def in_order(q, prefix \\ false) do
    line = plain(q)

    if String.match?(line, ~r/^ \S+ $/) or line == " " or String.match?(q, ~r/"|(^|\s)-/u),
      do: nil,
      else: if(prefix, do: String.trim_trailing(line), else: line)
  end

  @doc "A text as `in_order/2` compares it: lowercase, each run of anything but letters and digits one space, a space at each end."
  @spec plain(String.t()) :: String.t()
  def plain(text) when is_binary(text) do
    case text |> String.downcase() |> String.split(~r/[^\p{L}\p{N}]+/u, trim: true) do
      [] -> " "
      words -> " " <> Enum.join(words, " ") <> " "
    end
  end

  # ---------- Loosened words ----------

  @loose ~r/[.\/_:@\\<>&]/u

  @doc """
  A search's words as a message's vector reads them (the migration
  `MessageSearch`: a space for each of `. / _ : @ \\ < > &`). A token
  those characters part outside quotes becomes a phrase of its parts
  (`mock.css` reads `"mock css"`, `-bin/check` reads `-"bin check"`), so
  the parts are still asked for together; inside quotes each is a space.
  """
  @spec loose(String.t()) :: String.t()
  def loose(q) when is_binary(q) do
    {out, _in_quote} =
      q
      |> String.split(~r/\s+/u, trim: true)
      |> Enum.map_reduce(false, fn token, in_quote ->
        quotes = token |> String.graphemes() |> Enum.count(&(&1 == "\""))
        closes = if rem(quotes, 2) == 1, do: not in_quote, else: in_quote

        out =
          if in_quote or quotes > 0 do
            String.replace(token, @loose, " ")
          else
            {minus, word} =
              if String.starts_with?(token, "-"), do: {"-", String.trim_leading(token, "-")}, else: {"", token}

            case String.split(word, @loose, trim: true) do
              [] -> ""
              [one] -> minus <> one
              many -> minus <> "\"" <> Enum.join(many, " ") <> "\""
            end
          end

        {out, closes}
      end)

    out |> Enum.reject(&(&1 == "")) |> Enum.join(" ")
  end

  # ---------- Marks ----------

  @open 0xE000
  @close 0xE001

  @doc """
  The whole `text` as parts (plain, marked, plain, ...), from the
  database's marks in its loosened copy (`marked`: the loosened text
  with a mark opened and closed around each matched word). The two are
  one character for one, so each mark is put at the same place in
  `text`. Should they not line up (the database wrote something else
  than it was given), the loosened copy's own parts are the answer:
  marked rightly, a dot or a slash read as a space.
  """
  @spec restore(String.t(), String.t()) :: [String.t()]
  def restore(text, marked) when is_binary(text) and is_binary(marked) do
    case walk(String.to_charlist(marked), String.to_charlist(text), [[]], false) do
      {:ok, parts} -> Enum.map(parts, &List.to_string(Enum.reverse(&1)))
      :error -> SearchRules.parts(marked, 1_000_000)
    end
  end

  defp walk([], [], acc, false), do: {:ok, Enum.reverse(acc)}
  defp walk([@open | rest], text, acc, false), do: walk(rest, text, [[] | acc], true)
  defp walk([@close | rest], text, acc, true), do: walk(rest, text, [[] | acc], false)

  defp walk([c | rest], [t | text], [cur | acc], marked) when c == t or c == ?\s,
    do: walk(rest, text, [[t | cur] | acc], marked)

  defp walk(_, _, _, _), do: :error

  @doc """
  The words around the first match, from a text's parts (`restore/2`):
  at most `max` characters, whitespace runs as one space, an ellipsis
  where words are left out before or after. With no match, the text's
  beginning.
  """
  @spec snippet([String.t()], pos_integer()) :: [String.t()]
  def snippet(parts, max \\ @snippet) do
    parts = Enum.map(parts, &String.replace(&1, ~r/\s+/u, " "))

    case parts do
      [before | [_ | _] = rest] ->
        lead = String.trim_leading(before)

        lead =
          if String.length(lead) > @lead do
            tail = String.slice(lead, -@lead, @lead)

            case String.split(tail, " ", parts: 2) do
              [_cut, words] -> "… " <> words
              [_one] -> "… " <> tail
            end
          else
            lead
          end

        cut([lead | rest], max)

      [only] ->
        cut([String.trim_leading(only)], max)
    end
  end

  # At most `max` characters; a part cut short ends at a word's end, in an ellipsis.
  defp cut(parts, max) do
    {kept, _left} =
      Enum.reduce(parts, {[], max}, fn p, {acc, left} ->
        cond do
          left <= 0 -> {acc, 0}
          String.length(p) <= left -> {[p | acc], left - String.length(p)}
          rem(length(acc), 2) == 1 -> {[p | acc], 0}
          true -> {[shorten(p, left) | acc], 0}
        end
      end)

    kept = Enum.reverse(kept)
    short? = length(kept) < length(parts)
    kept = if rem(length(kept), 2) == 0 and kept != [], do: kept ++ [""], else: kept

    if short? and not String.ends_with?(List.last(kept), "…"),
      do: List.update_at(kept, -1, &(String.trim_trailing(&1) <> " …")),
      else: kept
  end

  defp shorten(text, left) do
    head = String.slice(text, 0, left)

    case Regex.run(~r/^(.*\S)\s+\S*$/us, head) do
      [_, words] -> words <> " …"
      _ -> head <> "…"
    end
  end

  @doc "The words a text's parts mark, lowercase, each once, in order."
  @spec marked_words([String.t()]) :: [String.t()]
  def marked_words(parts) do
    parts
    |> Enum.drop(1)
    |> Enum.take_every(2)
    |> Enum.map(&String.downcase/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.uniq()
  end

  # ---------- Docs, threads and skills together ----------

  @doc """
  Why a search leaves the skills out, or nil when it reads them: a
  skill is nobody's message (`:from`, as a doc is left out) and carries
  no tag (`:tag`, as a thread is left out). Which threads (`is:`) says
  nothing about a skill, as it says nothing about a doc.
  """
  @spec skills_out(Asked.t()) :: nil | :from | :tag
  def skills_out(%Asked{tags: [_ | _]}), do: :tag
  def skills_out(%Asked{from: from}) when from != nil, do: :from
  def skills_out(%Asked{}), do: nil

  @doc """
  Docs, threads and skills in one order, `limit` at most: each side is
  `%{matched: "all" | "any", count, found: [%{titled, matches, at_ms}]}`,
  best first. One that holds the words in order as they were typed
  first (`in_order`; a doc's title is all that is known of a doc), then
  a match in a title (or a question), then one that holds every word in
  one place (`whole`: one message, or the thread's own words; a doc
  always does) before one whose messages hold them between them, then
  the most matches, then the newest; of two alike, the doc, then the
  skill (a skill is ranked as a doc is: its name is its title, and it
  holds every word in one place). `offset`
  passes over that many of the best. When any side
  holds every word, a side that fell back to any word is left out, and
  counts nothing. **A skill's long text does not make that so**: the
  skills count as holding every word only when one of them holds them
  in its name and what it is for (`strong`; a `SKILL.md` of two
  thousand words holds most sets of three somewhere, and would hide
  the thread named for two of them). Otherwise, while a doc or a
  thread holds some of the words, the skills are their any-word answer
  too (`loose`), listed beside those and ranked as any skill is; with
  no doc and no thread at all, the skills that hold every word are the
  answer, and it is one of every word. `kinds` keeps one side's results; the counts are every
  side's whatever it keeps. `%{matched, count, counts: %{docs,
  threads, skills}, found: [{:doc | :thread | :skill, item}]}`.
  """
  @spec merge(map(), map(), map(), :all | :threads | :docs | :skills, pos_integer(), non_neg_integer()) :: map()
  def merge(docs, threads, skills, kinds, limit \\ @results, offset \\ 0) do
    strong? = skills.matched == "all" and Map.get(skills, :strong, true)

    {matched, skills} =
      cond do
        "all" in [docs.matched, threads.matched] or strong? -> {"all", skills}
        skills.matched != "all" -> {"any", skills}
        docs.count + threads.count == 0 -> {"all", skills}
        true -> {"any", Map.get(skills, :loose) || %{skills | matched: "any"}}
      end

    side = fn s -> if s.matched == matched, do: s, else: %{s | count: 0, found: []} end
    docs = side.(docs)
    threads = side.(threads)
    skills = side.(skills)

    kept =
      for {kind, s, n, among} <- [{:doc, docs, 0, :docs}, {:skill, skills, 1, :skills}, {:thread, threads, 2, :threads}],
          kinds in [:all, among],
          {item, i} <- Enum.with_index(s.found),
          do: {kind, item, n, i}

    %{
      matched: matched,
      counts: %{docs: docs.count, threads: threads.count, skills: skills.count},
      count:
        case kinds do
          :all -> docs.count + threads.count + skills.count
          :docs -> docs.count
          :threads -> threads.count
          :skills -> skills.count
        end,
      found:
        kept
        |> Enum.sort_by(fn {_kind, item, n, i} ->
          {not Map.get(item, :in_order, false), not item.titled, not Map.get(item, :whole, true), -item.matches,
           -item.at_ms, n, i}
        end)
        |> Enum.drop(offset)
        |> Enum.take(limit)
        |> Enum.map(fn {kind, item, _n, _i} -> {kind, item} end)
    }
  end

  # ---------- A mistyped word ----------

  @doc """
  The word of `vocabulary` (the stems the workspace's texts hold,
  `[{stem, texts}]`) a mistyped word is nearest to, or nil. `forms` are
  the word as typed and its stem: a slip may be in the ending the stem
  drops, so each is measured and the nearer counts. Nil for a word the
  texts hold (it is no mistake), for one of three characters or fewer,
  and when the first letter differs.

  Near is one slip: two letters swapped, or (in a word of five
  characters or more: `care` is not `card`, `plan` is not `plain`) a
  letter too many, one missing or one wrong; two slips in a word of
  eight or more. The nearest wins; of two as near, the one more texts
  hold.
  """
  @spec near([String.t()], [{String.t(), non_neg_integer()}]) :: String.t() | nil
  def near(forms, vocabulary) do
    forms = forms |> Enum.map(&String.downcase/1) |> Enum.reject(&(String.length(&1) < 4)) |> Enum.uniq()
    held? = Enum.any?(vocabulary, fn {word, _n} -> word in forms end)

    if forms == [] or held? do
      nil
    else
      for {word, n} <- vocabulary,
          form <- forms,
          String.first(word) == String.first(form),
          abs(String.length(word) - String.length(form)) <= 2,
          d = slips(form, word),
          d != nil do
        {d, -n, word}
      end
      |> Enum.min(fn -> nil end)
      |> case do
        nil -> nil
        {_d, _n, word} -> word
      end
    end
  end

  @doc """
  A stem as a person would write it: the first of `words` (the words a
  search marked, lowercase) that begins as the stem does, give or take
  the stem's last letter (`happi` is `happy`); the stem itself when
  none does.
  """
  @spec written(String.t(), [String.t()]) :: String.t()
  def written(stem, words) do
    root = String.slice(stem, 0, max(String.length(stem) - 1, 3))
    Enum.find(words, stem, &String.starts_with?(&1, root))
  end

  # How many slips part `typed` from `word`, when they are few enough
  # to be the same word; else nil.
  defp slips(typed, word) do
    a = String.graphemes(typed)
    b = String.graphemes(word)
    d = distance(a, b)
    long = length(a)

    cond do
      d == 1 and (long >= 5 or (length(a) == length(b) and Enum.sort(a) == Enum.sort(b))) -> 1
      d == 2 and long >= 8 -> 2
      true -> nil
    end
  end

  # Edits between two words, a swap of two neighbours as one (optimal
  # string alignment), row by row.
  defp distance(a, b) do
    first = Enum.to_list(0..length(b))

    {_before, last, _prev} =
      Enum.reduce(Enum.with_index(a, 1), {nil, first, nil}, fn {ca, i}, {before, row, prev_a} ->
        {cells, _left, _diag, _prev_b} =
          b
          |> Enum.with_index(1)
          |> Enum.reduce({[i], i, hd(row), nil}, fn {cb, j}, {acc, left, diag, prev_b} ->
            up = Enum.at(row, j)
            cost = if ca == cb, do: 0, else: 1
            best = Enum.min([up + 1, left + 1, diag + cost])

            best =
              if before != nil and j > 1 and ca == prev_b and cb == prev_a,
                do: min(best, Enum.at(before, j - 2) + 1),
                else: best

            {[best | acc], best, up, cb}
          end)

        {row, Enum.reverse(cells), ca}
      end)

    List.last(last)
  end
end
