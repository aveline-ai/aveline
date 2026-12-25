defmodule Aveline.Search do
  @moduledoc """
  The one search over docs, threads, messages and skills (docs/api.md,
  "Searching everything"), and what a page needs to open a thread at a
  message it found. Each door is parse, load, decide, render: the rules
  are `Aveline.Search.Rules` (pure), the statements
  `Aveline.Chat.Store.MessageSearch`, `Aveline.Chat.Store.ThreadSearch`,
  `Aveline.Docs.Search` and `Aveline.Skills.Search`.

      GET search?q=&in=&state=&from=&prefix=&exact=&offset=   people: docs, threads and skills together
      GET threads/:id/matches?q=&from=&prefix=    people: a thread's matching messages, in order

  The agent's `GET agent/threads?q=` finds threads by their messages the
  same way (`threads/5`), never by an aside.

  Bounded as the threads' search is (200 characters, the statement
  timeout, the workspace's search slots), with a minute of its own:
  #{Aveline.Search.Rules.per_minute()} searches a person, since a page
  that searches as its reader types asks several times a second.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Chat.Archive.Store, as: Archive
  alias Aveline.Chat.{Limiter, Member, People, Refusal, Scope, Store, Wire}
  alias Aveline.Chat.ThreadSearch.Slots
  alias Aveline.Docs.SearchRules
  alias Aveline.Search.Rules

  @type answer :: {:ok, Jason.OrderedObject.t()} | {:error, Refusal.t()}

  @doc """
  `GET search?q=&in=&state=&from=&prefix=&exact=&offset=`: `{results,
  matched, count, counts: {docs, threads, skills}, offset, next, read}`.
  `results`, twenty at most from `offset`, best first, docs, threads and
  skills together (`Rules.merge/6`: the words in order as typed, a title or a
  question, every word in one place, the most matches, the newest);
  `next`, the offset of the page after, or null. A thread is its list
  row with what matched (`Wire.found_json/2`), `kind: "thread"`,
  `message_count` (how many of its messages match), `message_matched`
  (`all`: each holds every word; `any`: only some) and
  `found_messages`, its best two (`{id, author, at_ms, aside, text,
  parts}`: the words around the match, `parts` plain, marked, plain,
  ...; never HTML). A doc is what the docs search answers, with `kind:
  "doc"`. A skill (`kind: "skill"`) is its `name`, `description`, the
  `commit` of the sync that last wrote it, `matched_in` (`name`,
  `description`, `body`), `name_parts` (the name with its matching
  words marked; null when it holds none), `description_parts` (the words around the
  match in what it is for; null when it holds none) and `snippets` of
  its text, each under its heading. Skills are read by whoever may
  read the Skills page (`Aveline.Skills.Rules.may/2`: any member), and
  left out of a search that asks whose messages (`from`) or which tags:
  `read.skills_out` says which (`from`, `tag`), null when they were
  read. `matched`: `all` (every word), `any` (no result held every
  word) or `near` (the words as typed found nothing: they were read as
  the nearest ones the workspace's texts hold; `exact=1` asks for the
  words as typed, never the nearest). `read` says what was searched:
  `q` the words (as read, when `near`: stems, to ask `matches` with),
  `near` those words as a person writes them (null unless `near`),
  `maybe` another reading that holds every word when the words as
  typed found only some (offered, never taken), which kinds, which
  threads, and whose messages.
  """
  @spec search_json(Scope.t(), Member.t(), map(), integer()) :: answer()
  def search_json(scope, %Member{user_id: user_id, role: role}, params, now_ms) do
    with {:ok, asked} <- Rules.parse(params),
         :ok <- if(asked.q, do: :ok, else: {:error, {:search, :empty}}),
         :ok <- may_search(user_id) do
      {from, people} = whose(scope, asked.from, Store.role_holders(scope))
      # The skills are read by whoever may read the Skills page.
      skills? = Aveline.Skills.Rules.may(role, :read) == :ok and Rules.skills_out(asked) == nil
      sides = fn q, prefix -> sides(scope, user_id, q, %{asked | prefix: prefix}, from, people, skills?) end
      owner? = role == :owner

      render = fn docs, threads, skills ->
        merged = Rules.merge(docs, threads, skills, asked.kinds, Rules.results(), asked.offset)

        results =
          Enum.map(merged.found, fn
            {:doc, doc} -> doc_json(doc)
            {:skill, skill} -> skill_json(skill)
            {:thread, thread} -> thread_json(thread, :people, &Wire.listed_json(&1, now_ms, owner?, record: &2))
          end)

        {merged, results}
      end

      with {:ok, {docs, threads, skills}} <- sides.(asked.q, asked.prefix),
           {:ok, read} <-
             or_near(
               scope,
               asked.q,
               {docs, threads, skills},
               sides,
               if(params["exact"] in ["1", "true"], do: :exact, else: people)
             ) do
        {q, nearest, maybe, {merged, results}} =
          case read do
            :typed ->
              {asked.q, nil, nil, render.(docs, threads, skills)}

            {:near, q, nearest, {d, t, s}} ->
              {q, nearest, nil, render.(d, t, s)}

            {:maybe, nearest, {d, t, s}} ->
              {asked.q, nil, near_words(nearest, elem(render.(d, t, s), 1)), render.(docs, threads, skills)}
          end

        {:ok,
         ok([
           {"results", results},
           {"matched", if(nearest, do: "near", else: merged.matched)},
           {"count", merged.count},
           {"counts",
            object([
              {"docs", merged.counts.docs},
              {"threads", merged.counts.threads},
              {"skills", merged.counts.skills}
            ])},
           {"offset", asked.offset},
           {"next",
            if(merged.count > asked.offset + length(results) and results != [], do: asked.offset + length(results))},
           {"read",
            read_json(
              q,
              nearest && near_words(nearest, results),
              maybe,
              asked,
              from,
              people,
              tags_unknown(scope, asked.tags)
            )}
         ])}
      end
    end
  end

  # Whose messages, and the people a name is looked for among: those who
  # hold a role here, and, for a name none of them has, someone who
  # wrote here and has since left.
  defp whose(scope, written, people) do
    case Rules.whose(written, people) do
      :nobody ->
        case Store.once_wrote(scope, written) do
          nil -> {:nobody, people}
          {id, _username} = gone -> {{:user, id}, [gone | people]}
        end

      from ->
        {from, people}
    end
  end

  # A person's minute of searches, counted apart from the thread list's
  # and the docs': a page that searches as its reader types asks often.
  defp may_search(user_id) do
    case Limiter.allow([{"search:user:" <> user_id <> ":minute", Rules.per_minute(), 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:search_limited, max(retry_after_s, 1), Rules.per_minute()}}
    end
  end

  # The sides of one search. A search of one author's messages reads no
  # doc and no skill (neither is something a person said); one of a name
  # no one here has finds nothing. `skills?`: the skills are read.
  defp sides(scope, user_id, q, asked, from, people, skills?) do
    none = %{matched: "any", count: 0, found: []}

    with {:ok, threads} <-
           if(from == :nobody or asked.tags != [],
             do: {:ok, none},
             else:
               People.searched(
                 Slots.bounded(scope, fn ->
                   threads(scope, :people, user_id, q,
                     which: asked.which,
                     prefix: asked.prefix,
                     limit: asked.offset + Rules.results(),
                     from: from,
                     named: if(from == nil, do: Rules.named(q, people))
                   )
                 end)
               )
           ),
         {:ok, docs} <-
           if(from != nil,
             do: {:ok, none},
             else:
               scope
               |> Aveline.Docs.Search.run(q, asked.tags,
                 prefix: asked.prefix,
                 order: :together,
                 limit: asked.offset + Rules.results()
               )
               |> People.searched()
               |> case do
                 {:ok, d} ->
                   # A doc found by every word holds them in one place.
                   found = d.results |> in_order(q, asked.prefix) |> Enum.map(&Map.put(&1, :whole, d.matched == "all"))
                   {:ok, %{matched: d.matched, count: d.count, found: found}}

                 error ->
                   error
               end
           ),
         {:ok, skills} <-
           if(skills?,
             do: scope |> skills_side(q, asked.prefix, asked.offset + Rules.results()) |> People.searched(),
             else: {:ok, none}
           ) do
      {:ok, {docs, threads, skills}}
    end
  end

  @doc """
  The skills' side of a search, as `Rules.merge/6` takes it: `{:ok,
  %{matched, count, found, strong, loose}}`, or what a bounded search
  answers when it cannot. People's search of everything and an agent's
  search of the skills (`Aveline.Skills.search_json/3`) rank by the one
  rule.
  """
  @spec skills_side(Scope.t(), String.t(), boolean(), pos_integer()) ::
          {:ok, map()} | {:error, :busy | :slow | :unreadable}
  def skills_side(%Scope{} = scope, q, prefix, limit) do
    case Aveline.Skills.Search.run(scope, q, prefix: prefix, limit: limit) do
      {:ok, s} ->
        # A skill found by every word holds them in one place.
        side = fn s ->
          found =
            s.results
            |> named_in_order(q, prefix)
            # In the any-word answer, one that holds them all in its
            # text stands above what holds some of them. Not one
            # that is there for its name: a name that holds one word
            # adds nothing to a text that holds them all, and the
            # thread titled for three of the words comes first.
            |> Enum.map(&Map.put(&1, :whole, &1.every and (s.matched == "all" or not &1.titled)))

          %{matched: s.matched, count: s.count, found: found}
        end

        # `strong`: one of them holds every word in its name and what
        # it is for; when none does, `loose` is the any-word answer
        # (`Rules.merge/6`).
        {:ok, s |> side.() |> Map.merge(%{strong: s.strong, loose: s[:loose] && side.(s.loose)})}

      error ->
        error
    end
  end

  # A skill's name is its title: `archiving-threads` holds "archiving
  # threads" in order.
  defp named_in_order(skills, q, prefix) do
    case Rules.in_order(q, prefix) do
      nil ->
        skills

      words ->
        Enum.map(
          skills,
          &Map.put(&1, :in_order, String.contains?(Rules.plain(String.replace(&1.name, "-", " ")), words))
        )
    end
  end

  # All that is known of a doc's order of words is its title.
  defp in_order(docs, q, prefix) do
    case Rules.in_order(q, prefix) do
      nil ->
        docs

      words ->
        Enum.map(docs, &Map.put(&1, :in_order, String.contains?(Rules.plain(&1.title), words)))
    end
  end

  # A search of plain words no text holds all of. Each word no text
  # here holds (and that is no one's name) has a nearest one a text
  # does hold (`Rules.near/2`), and the search is run once more with
  # those. What the words as typed found is never given up for it
  # (`trail logo` is not read as `train logo` while `logo` finds
  # something): `:typed`, or `{:maybe, ...}` when the other reading
  # holds every word, for the answer to offer. Only when the words as
  # typed found nothing at all is the other reading the answer:
  # `{:near, q, nearest, {docs, threads, skills}}`.
  defp or_near(_scope, _q, _found, _sides, :exact), do: {:ok, :typed}

  defp or_near(scope, q, {docs, threads, skills}, sides, people) do
    if every?(docs) or every?(threads) or every?(skills) or String.match?(q, ~r/"|(^|\s)-/u) do
      {:ok, :typed}
    else
      names = MapSet.new(people, fn {_id, username} -> String.downcase(username) end)

      stems =
        for {word, stem} <- Store.MessageSearch.stems(q),
            do: {word, if(MapSet.member?(names, String.downcase(word)), do: "", else: stem)}

      letters = stems |> Enum.map(fn {_word, stem} -> String.first(stem) end) |> Enum.reject(&is_nil/1) |> Enum.uniq()

      with {:ok, vocabulary} <-
             People.searched(Slots.bounded(scope, fn -> Store.MessageSearch.vocabulary(scope, :people, letters) end)) do
        nearest =
          Enum.map(stems, fn {word, stem} -> {word, if(stem != "", do: Rules.near([word, stem], vocabulary))} end)

        if Enum.any?(nearest, fn {_word, near} -> near end) do
          read = Enum.map_join(nearest, " ", fn {word, near} -> near || word end)
          # Nothing as typed: no result, or none but by a person's name
          # (every other word is one no text holds).
          nothing? =
            (docs.count == 0 and threads.count == 0 and skills.count == 0) or
              Enum.all?(Enum.zip(stems, nearest), fn {{_word, stem}, {_w, near}} -> stem == "" or near != nil end)

          with {:ok, {near_docs, near_threads, near_skills} = near} <- sides.(read, false) do
            cond do
              nothing? and (near_docs.count > 0 or near_threads.count > 0 or near_skills.count > 0) ->
                {:ok, {:near, read, nearest, near}}

              not nothing? and (every?(near_docs) or every?(near_threads) or every?(near_skills)) ->
                {:ok, {:maybe, nearest, near}}

              true ->
                {:ok, :typed}
            end
          end
        else
          {:ok, :typed}
        end
      end
    end
  end

  defp every?(side), do: side.count > 0 and side.matched == "all"

  # The search as it was read, in words a person would write: each
  # stem as the results show it marked (`handl` is `handles`).
  defp near_words(nearest, results) do
    marked = results |> marked_parts() |> Enum.flat_map(&Rules.marked_words/1) |> Enum.uniq()
    Enum.map_join(nearest, " ", fn {word, near} -> if near, do: Rules.written(near, marked), else: word end)
  end

  defp marked_parts(%Jason.OrderedObject{values: values}) do
    Enum.flat_map(values, fn
      {key, [text | _] = parts} when is_binary(text) -> if String.ends_with?(key, "parts"), do: [parts], else: []
      {_key, value} -> marked_parts(value)
    end)
  end

  defp marked_parts(list) when is_list(list), do: Enum.flat_map(list, &marked_parts/1)
  defp marked_parts(_other), do: []

  @doc """
  The threads a search finds, loaded for a door to render, inside
  `Slots.bounded/2`: `%{matched, count, found: [%{thread_id, titled,
  matches, messages, at_ms, shipped, found, row, record, best: [%{id,
  parts, message}]}]}`. `view` and `reader` say who reads (`:people`
  and the person's id; `:deployer` or `:builder` and nil); `opts`:
  `which`, `prefix`, `from`, `named`, and `row` (the list row's own
  options).
  """
  @spec threads(Scope.t(), Store.MessageSearch.view(), String.t() | nil, String.t(), keyword()) :: map()
  def threads(scope, view, reader, q, opts) do
    w = SearchRules.words(q, prefix: Keyword.get(opts, :prefix, false))

    asked = %{
      w: w,
      which: Keyword.get(opts, :which, :all),
      from: opts[:from],
      named: opts[:named],
      version: Rules.version(q),
      alts: Rules.alternates(q),
      in_order: Rules.in_order(q, Keyword.get(opts, :prefix, false))
    }

    result = Store.MessageSearch.run(scope, view, asked, Keyword.get(opts, :limit, Rules.results()))
    ids = Enum.map(result.found, & &1.thread_id)
    marked = Store.ThreadSearch.marked(scope, ids, w, result.all?)
    rows = Map.new(Store.Threads.listed(scope, reader, ids, Keyword.get(opts, :row, [])), &{&1.thread.id, &1})
    records = Archive.records(scope, ids)
    messages = Store.Messages.by_ids(scope, for(f <- result.found, b <- f.best, do: b.id))

    %{
      matched: result.matched,
      count: result.count,
      found:
        for f <- result.found, row = Map.get(rows, f.thread_id), found = Map.get(marked, f.thread_id) do
          f
          |> Map.put(:row, row)
          |> Map.put(:record, {Map.get(records, f.thread_id)})
          |> Map.put(:found, %{found | matched_in: found.matched_in ++ matched_more(f)})
          |> Map.put(:best, for(b <- f.best, m = Map.get(messages, b.id), do: Map.put(b, :message, m)))
        end
    }
  end

  defp matched_more(f), do: if(f.messages > 0, do: ["message"], else: []) ++ if(f.shipped, do: ["release"], else: [])

  @doc """
  A found thread as JSON: its list row (`row_json`, given the row and
  its record) with what matched, then `kind`, `message_count` and `found_messages`,
  `messages`, as `reader` (`:people`, `:agent`) reads a message.
  """
  @spec thread_json(map(), :people | :agent, (map(), {map() | nil} -> Jason.OrderedObject.t())) ::
          Jason.OrderedObject.t()
  def thread_json(thread, reader, row_json) do
    %Jason.OrderedObject{values: values} = Wire.found_json(row_json.(thread.row, thread.record), thread.found)

    object(
      [{"kind", "thread"}] ++
        values ++
        [
          {"message_count", thread.messages},
          {"message_matched", thread.message_matched},
          {"found_messages", Enum.map(thread.best, &Wire.found_message_json(&1.message, &1.parts, reader))}
        ]
    )
  end

  defp skill_json(skill) do
    %Jason.OrderedObject{values: values} = Aveline.Skills.Json.found_json(skill)
    object([{"kind", "skill"} | values])
  end

  defp doc_json(doc) do
    %Jason.OrderedObject{values: values} = Aveline.Docs.Json.found(doc)
    object([{"kind", "doc"} | values])
  end

  # The tags asked for that the workspace does not have.
  defp tags_unknown(_scope, []), do: []

  defp tags_unknown(scope, tags) do
    known = Aveline.Docs.Store.Tags.tag_slugs(scope)
    Enum.reject(tags, &MapSet.member?(known, &1))
  end

  defp read_json(q, near, maybe, asked, from, people, tags_unknown) do
    object([
      {"q", q},
      {"near", near},
      {"maybe", maybe},
      {"in", Atom.to_string(asked.kinds)},
      {"state", Atom.to_string(asked.which)},
      {"tags", asked.tags},
      {"tags_unknown", tags_unknown},
      {"skills_out", (out = Rules.skills_out(asked)) && Atom.to_string(out)},
      {"from",
       case from do
         nil ->
           nil

         :nobody ->
           object([{"written", asked.from}, {"kind", nil}, {"id", nil}, {"name", nil}])

         {:user, id} ->
           object([{"written", asked.from}, {"kind", "user"}, {"id", id}, {"name", name(people, id)}])

         {:agent, kind} ->
           object([{"written", asked.from}, {"kind", "agent"}, {"id", nil}, {"name", Atom.to_string(kind)}])
       end}
    ])
  end

  defp name(people, id), do: Enum.find_value(people, fn {i, username} -> if i == id, do: username end)

  @doc """
  `GET threads/:id/matches?q=&from=&prefix=`: `{thread_id, ids,
  matched, words}`: the ids of the thread's messages the search
  matches, oldest first (500 at most), for a page that steps through
  them, and the words marked in them, lowercase, for it to mark. `q`
  and `from` as the search reads them (typed forms too; `in:` and `is:`
  say nothing here; after a search that answered `near`, its
  `read.q`). The messages that hold every word, or, when none does,
  those that hold any (`matched` says which): the ones the search
  counted for the thread.
  """
  @spec matches_json(Scope.t(), Member.t(), term(), map()) :: answer()
  def matches_json(scope, %Member{user_id: user_id}, raw_thread, params) do
    with {:ok, thread_id} <- Aveline.Chat.Commands.parse_id(raw_thread),
         %{} = thread <- Store.Threads.thread(scope, thread_id) || {:error, :not_found},
         {:ok, asked} <- Rules.parse(params),
         :ok <- if(asked.q, do: :ok, else: {:error, {:search, :empty}}),
         :ok <- may_search(user_id) do
      {from, people} = whose(scope, asked.from, Store.role_holders(scope))

      search = %{
        w: SearchRules.words(asked.q, prefix: asked.prefix),
        which: :all,
        from: if(from == :nobody, do: nil, else: from),
        named: if(from == nil, do: Rules.named(asked.q, people)),
        version: nil,
        alts: Rules.alternates(asked.q),
        in_order: nil
      }

      with {:ok, found} <-
             if(from == :nobody,
               do: {:ok, %{matched: "all", ids: [], words: []}},
               else:
                 People.searched(
                   Slots.bounded(scope, fn ->
                     Store.MessageSearch.in_thread(scope, :people, thread.id, search)
                   end)
                 )
             ) do
        {:ok, ok([{"thread_id", thread.id}, {"ids", found.ids}, {"matched", found.matched}, {"words", found.words}])}
      end
    end
  end
end
