defmodule Aveline.Search do
  @moduledoc """
  The one search over docs, threads and messages (docs/api.md,
  "Searching everything"), and what a page needs to open a thread at a
  message it found. Each door is parse, load, decide, render: the rules
  are `Aveline.Search.Rules` (pure), the statements
  `Aveline.Chat.Store.MessageSearch`, `Aveline.Chat.Store.ThreadSearch`
  and `Aveline.Docs.Search`.

      GET search?q=&in=&state=&from=&prefix=      people: docs and threads together
      GET threads/:id/matches?q=&from=            people: a thread's matching messages, in order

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
  `GET search?q=&in=&state=&from=&prefix=&exact=`: `{results, matched, count,
  counts: {docs, threads}, read}`. `results`, twenty at most, best
  first, docs and threads together: a match in a title (or a question)
  first, then the most matches, then the newest. A thread is its list
  row with what matched (`Wire.found_json/2`), `kind: "thread"`,
  `message_count` (how many of its messages match) and `found_messages`, its
  best two (`{id, author, at_ms, aside, text, parts}`: the words around
  the match, `parts` plain, marked, plain, ...; never HTML). A doc is
  what the docs search answers, with `kind: "doc"`. `matched`: `all`
  (every word), `any` (no result held every word) or `near` (none held
  any: the words were read as the nearest ones the workspace's texts
  hold; `exact=1` asks for the words as typed, never the nearest).
  `read` says what was searched: `q` the words (as read, when
  `near`: stems, to ask `matches` with), `near` those words as a person
  writes them (null unless `near`), which kinds, which threads, and
  whose messages.
  """
  @spec search_json(Scope.t(), Member.t(), map(), integer()) :: answer()
  def search_json(scope, %Member{user_id: user_id, role: role}, params, now_ms) do
    with {:ok, asked} <- Rules.parse(params),
         :ok <- if(asked.q, do: :ok, else: {:error, {:search, :empty}}),
         :ok <- may_search(user_id) do
      people = Store.role_holders(scope)
      from = Rules.whose(asked.from, people)
      sides = fn q, prefix -> sides(scope, user_id, q, %{asked | prefix: prefix}, from, people) end

      with {:ok, {docs, threads}} <- sides.(asked.q, asked.prefix),
           {:ok, {q, nearest, docs, threads}} <-
             or_near(
               scope,
               asked.q,
               docs,
               threads,
               sides,
               if(params["exact"] in ["1", "true"], do: :exact, else: people)
             ) do
        merged = Rules.merge(docs, threads, asked.kinds)
        owner? = role == :owner

        results =
          Enum.map(merged.found, fn
            {:doc, doc} -> doc_json(doc)
            {:thread, thread} -> thread_json(thread, :people, &Wire.listed_json(&1, now_ms, owner?, record: &2))
          end)

        {:ok,
         ok([
           {"results", results},
           {"matched", if(nearest, do: "near", else: merged.matched)},
           {"count", merged.count},
           {"counts", object([{"docs", merged.counts.docs}, {"threads", merged.counts.threads}])},
           {"read", read_json(q, nearest && near_words(nearest, results), asked, from, people)}
         ])}
      end
    end
  end

  # A person's minute of searches, counted apart from the thread list's
  # and the docs': a page that searches as its reader types asks often.
  defp may_search(user_id) do
    case Limiter.allow([{"search:user:" <> user_id <> ":minute", Rules.per_minute(), 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:search_limited, max(retry_after_s, 1)}}
    end
  end

  # Both sides of one search. A search of one author's messages reads no
  # doc (a doc is not something a person said); one of a name no one
  # here has finds nothing.
  defp sides(scope, user_id, q, asked, from, people) do
    none = %{matched: "any", count: 0, found: []}

    with {:ok, threads} <-
           if(from == :nobody,
             do: {:ok, none},
             else:
               People.searched(
                 Slots.bounded(scope, fn ->
                   threads(scope, :people, user_id, q,
                     which: asked.which,
                     prefix: asked.prefix,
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
               |> Aveline.Docs.Search.run(q, [], prefix: asked.prefix, order: :together)
               |> People.searched()
               |> case do
                 {:ok, d} -> {:ok, %{matched: d.matched, count: d.count, found: d.results}}
                 error -> error
               end
           ) do
      {:ok, {docs, threads}}
    end
  end

  # A search of plain words no text holds all of: each word no text
  # here holds (and that is no one's name) is read as the nearest one a
  # text does hold (`Rules.near/2`), and the search runs once more. What
  # that finds is the answer when it holds every word; else the first
  # answer stands.
  defp or_near(_scope, q, docs, threads, _sides, :exact), do: {:ok, {q, nil, docs, threads}}

  defp or_near(scope, q, docs, threads, sides, people) do
    if every?(docs) or every?(threads) or String.match?(q, ~r/"|(^|\s)-/u) do
      {:ok, {q, nil, docs, threads}}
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

          with {:ok, {near_docs, near_threads}} <- sides.(read, false) do
            if every?(near_docs) or every?(near_threads),
              do: {:ok, {read, nearest, near_docs, near_threads}},
              else: {:ok, {q, nil, docs, threads}}
          end
        else
          {:ok, {q, nil, docs, threads}}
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
      version: Rules.version(q)
    }

    result = Store.MessageSearch.run(scope, view, asked)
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
          {"found_messages", Enum.map(thread.best, &Wire.found_message_json(&1.message, &1.parts, reader))}
        ]
    )
  end

  defp doc_json(doc) do
    %Jason.OrderedObject{values: values} = Aveline.Docs.Json.found(doc)
    object([{"kind", "doc"} | values])
  end

  defp read_json(q, near, asked, from, people) do
    object([
      {"q", q},
      {"near", near},
      {"in", Atom.to_string(asked.kinds)},
      {"state", Atom.to_string(asked.which)},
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
  `GET threads/:id/matches?q=&from=`: `{thread_id, ids,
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
      people = Store.role_holders(scope)
      from = Rules.whose(asked.from, people)

      search = %{
        w: SearchRules.words(asked.q),
        which: :all,
        from: if(from == :nobody, do: nil, else: from),
        named: if(from == nil, do: Rules.named(asked.q, people)),
        version: nil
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
