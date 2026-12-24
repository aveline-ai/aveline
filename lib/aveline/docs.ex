defmodule Aveline.Docs do
  @moduledoc """
  A workspace's docs' doors (lifted from the Workshop's
  `Workshop.Handlers.Docs`; docs/api.md, "Docs"), the same for people and
  agents: people under `/papi/workspaces/<slug>` (any member; anybody else
  met the unknown answer at the workspace door), agents under
  `/api/workspaces/<slug>/agent` (both kinds). Every doc and tag write is
  open to all of them; each version records who made it (a person and
  their role then, or an agent and the person behind it), when, and why.
  Every slug a request names is looked up in this workspace alone.

      GET  docs?q=&tag=&before=&counts=  the list (the orientation first)
      GET  docs/:slug?v=                 a doc, current or one version
      GET  docs/:slug/history?before=    its versions, newest first
      POST docs                          a new doc
      POST docs/:slug                    a new version (the whole doc), from `base`
      POST docs/:slug/edit               a new version by exact-text edits, from `base`
      POST docs/:slug/restore            a new version with an old one's words
      POST docs/:slug/move               its tag of one scope replaced (people)
      POST docs/:slug/delete, /undelete  a new version, deleted or not
      POST docs/:slug/pin, /unpin; doc-views/:slug/pin, /unpin  (people) one's own pin
      GET  doc-tags; POST doc-tags; POST doc-tags/:slug; POST doc-tags/:slug/delete
      GET  orientation                   (agents) the orientation

  Each door is `parse -> load -> decide -> write -> render`: the parse and
  decide steps are `Aveline.Docs.Commands` (pure), the render
  `Aveline.Docs.Json` (pure); a write's decision runs inside the store's
  transaction on the locked current version (`Store.next/6`). A door
  answers the JSON or a refusal as data (`Aveline.Docs.Refusal`, which the
  controller renders).

  An agent's answer carrying a doc's words has `note`
  (`Aveline.Docs.Rules.note/0`). Nothing rings a bell for a doc; a write is
  said on the lobby (`{kind: "doc", slug, version}`) so an open page can
  say a newer version exists.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{AgentCommands, Facts, Limiter, People, Scope, Wire}
  alias Aveline.Chat.Store, as: ChatStore
  alias Aveline.Docs.{Commands, Json, Links, Pins, Refusal, Search, Store, Tallies, Version, Views}
  alias Aveline.Docs.Rules, as: Docs
  alias Aveline.Docs.Store.Tags

  @typedoc "A door's answer: the JSON, or a refusal as data (`Aveline.Docs.Refusal.render/1` says it)."
  @type answer :: {:ok, String.t()} | {:error, Refusal.t()}

  @typedoc "Who is asking: a member (by role) or an agent the agent door let in."
  @type who :: {:person, String.t(), Aveline.Workspaces.Rules.role()} | {:agent, Agent.t()}

  # ---------- Who is asking ----------

  # Every shape named: an agent of any other kind fails closed (no clause).
  defp actor({:person, user_id, role}), do: {:user, user_id, Aveline.Workspaces.Rules.role_name(role)}
  defp actor({:agent, %Agent{} = agent}), do: {:agent, agent}

  defp kind({:person, _, _}), do: :person
  defp kind({:agent, _}), do: :agent

  defp note({:agent, _}), do: [{"note", Docs.note()}]
  defp note(_), do: []

  # An agent's search that went badly says so in one line
  # (`Aveline.Search.Hint`); a later page of one says nothing.
  defp hint({:agent, _}, place, matched, found, nil),
    do: Aveline.Search.Hint.field(place, %{matched: matched, found: found})

  defp hint(_who, _place, _matched, _found, _cursor), do: []

  # A write's limits: a person's minute of acts before it; every writer's
  # day of doc versions inside the write (`cap/1`, counted in Postgres).
  defp may_write({:person, user_id, _}), do: acting(user_id)
  defp may_write({:agent, _}), do: :ok

  # An account's minute of acts (the chat's bucket): `{:rate_limited, s}`.
  defp acting(user_id), do: People.acting(user_id)

  defp cap({:person, _, _}), do: Docs.person_day()
  defp cap({:agent, %{kind: "builder"}}), do: Docs.builder_day()
  defp cap({:agent, _}), do: Docs.deployer_day()

  # A tag or view write: a minute's budget for each writer, people and agents.
  defp may_tag(who) do
    case Limiter.allow([{"doc_tag:" <> writer_key(who) <> ":minute", Docs.tag_writes_per_minute(), 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:rate_limited, max(retry_after_s, 1)}}
    end
  end

  defp writer_key({:person, id, _}), do: "user:" <> id
  defp writer_key({:agent, %Agent{id: id}}), do: "agent:#{id}"

  defp request(%{} = body), do: {:ok, body}
  defp request(_), do: {:error, :not_a_request}

  defp written(scope, {:ok, doc}, who) do
    ChatStore.Broadcasts.announce(scope, {:lobby, Json.said(doc)})
    {:ok, ok(note(who) ++ [{"doc", Json.doc(doc)}])}
  end

  defp written(_scope, {:error, reason}, _who), do: {:error, reason}

  # A tag or a view written: the open pages hear that, not which.
  defp told(scope), do: ChatStore.Broadcasts.announce(scope, {:lobby, %{"kind" => "docs"}})

  # ---------- Reads ----------

  @doc """
  `GET docs?q=&tag=&before=`: `{docs, more}`; the orientation first on the
  first page. With `counts=1`, `count` and `total` too (docs/api.md,
  "Counts").
  """
  @spec list_json(Scope.t(), who(), term()) :: answer()
  def list_json(scope, who, params) do
    if params["view"] not in [nil, ""],
      do: view_list_json(scope, who, params),
      else: plain_list_json(scope, who, params)
  end

  defp plain_list_json(scope, who, params) do
    with {:ok, list} <- Commands.parse_list(params) do
      # A count is of every doc, the orientation made if no one read it yet.
      if list.counts, do: Store.ensure_orientation(scope)

      if list.q,
        do: with(:ok <- may_search(who), do: search_json(scope, who, list)),
        else: browse_json(scope, who, list)
    end
  end

  # A search (docs/workshop.md, "Searching the docs"): its best docs in
  # one page (`more` is null; a cursor past it finds nothing), each with
  # where it matched, its matched questions and snippets; `answers` (the
  # docs whose questions match, each with its best question) kept for
  # clients before 0.14.2; `matched` says whether every word or any word.
  defp search_json(scope, who, list) do
    with {:ok, %{matched: matched, count: count, results: results}} <-
           searched(Search.run(scope, list.q, list.tags, prefix: list.prefix)) do
      results = if list.cursor, do: [], else: results

      tally =
        if list.counts,
          do: Tallies.tried(fn -> {count, Tallies.total(scope, Tallies.everything())} end)

      {:ok,
       ok(
         note(who) ++
           [
             {"docs", Enum.map(results, &Json.found/1)},
             {"more", nil},
             {"answers", Json.answers(results)},
             {"matched", matched}
           ] ++
           hint(who, :docs, matched, count, list.cursor) ++
           pinned_docs(scope, who, list.cursor == nil) ++ Json.counts(tally)
       )}
    end
  end

  # ---------- One's own pins ----------

  # The docs a person pinned, all of them, with the first page of any list
  # of theirs: what the page leads with or marks, there as it first paints.
  # An agent has no pins and hears nothing of them (no clause but these).
  defp pinned_docs(scope, {:person, user_id, _}, true),
    do: Json.pins(scope |> Pins.docs(user_id) |> Enum.map(&Json.item/1))

  defp pinned_docs(_scope, {:person, _, _}, false), do: Json.pins(nil)
  defp pinned_docs(_scope, {:agent, _}, _first?), do: Json.pins(nil)

  defp pinned_views(scope, {:person, user_id, _}), do: Json.pins(Pins.views(scope, user_id))
  defp pinned_views(_scope, {:agent, _}), do: Json.pins(nil)

  defp pinned?(scope, {:person, user_id, _}, doc), do: [{"pinned", Pins.doc?(scope, user_id, doc.base_id)}]
  defp pinned?(_scope, {:agent, _}, _doc), do: []

  @doc """
  `POST docs/:slug/pin` and `/unpin` (`pin?`; people): one's own pin on a
  doc, idempotent. A deleted doc cannot be pinned. `{kind, slug, pinned,
  doc}` (`doc`: its row, when pinned), said to the person's own lobby
  channels alone (`doc_pinned`).
  """
  @spec pin_doc_json(Scope.t(), who(), term(), boolean()) :: answer()
  def pin_doc_json(scope, {:person, user_id, _}, slug, pin?) do
    with :ok <- acting(user_id),
         {:ok, doc} <- find(scope, slug, nil),
         :ok <- if(pin? and doc.deleted, do: {:error, {:conflict, :deleted}}, else: :ok),
         :ok <- Pins.set_doc(scope, user_id, doc.base_id, pin?) do
      pressed(scope, user_id, Json.pressed(:doc, doc.slug, pin?, if(pin?, do: doc)))
    end
  end

  @doc "`POST doc-views/:slug/pin` and `/unpin` (people): one's own pin on a view, as a doc's (`doc` null)."
  @spec pin_view_json(Scope.t(), who(), term(), boolean()) :: answer()
  def pin_view_json(scope, {:person, user_id, _}, slug, pin?) do
    with :ok <- acting(user_id),
         {:ok, view} <- find_view(scope, slug),
         :ok <- Pins.set_view(scope, user_id, view.slug, pin?) do
      pressed(scope, user_id, Json.pressed(:view, view.slug, pin?, nil))
    end
  end

  defp pressed(scope, user_id, fields) do
    ChatStore.Broadcasts.announce(scope, {:reader, user_id, "doc_pinned", object(fields)})
    {:ok, ok(fields)}
  end

  # A caller's minute of searches (people and both kinds of agent): the
  # page's box waits for a pause in the typing before it asks.
  defp may_search(who) do
    case Limiter.allow([{"doc_search:" <> writer_key(who) <> ":minute", Search.per_minute(), 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:search_limited, max(retry_after_s, 1)}}
    end
  end

  defp searched({:ok, value}), do: {:ok, value}
  defp searched({:error, :slow}), do: {:error, :search_slow}
  defp searched({:error, :busy}), do: {:error, :search_busy}
  defp searched({:error, :unreadable}), do: {:error, {:invalid, :search, :unreadable}}

  # A view's or a board's statements with a search: bounded as a search
  # is (a slot, one transaction, the statement timeout, one budget for
  # them all); without one, as before.
  defp searching(nil, fun), do: {:ok, fun.(fn -> :ok end)}

  defp searching(_q, fun) do
    deadline = Search.deadline()

    Search.bounded(fn ->
      fun.(fn -> Search.deadline!(deadline) end)
    end)
    |> searched()
  end

  @doc """
  `GET doc-questions?q=&offset=` (docs/workshop.md, "Searching the
  docs"): with `q`, the questions alone that match it, best first, at
  most 20: `{questions: [{question, parts, slug, title}], matched}`;
  without, every question by doc, by title, 50 docs a page: `{docs:
  [{slug, title, questions}], more}` (`more` the next `offset`).
  """
  @spec question_search_json(Scope.t(), who(), term()) :: answer()
  def question_search_json(scope, who, params) do
    with {:ok, q} <- Aveline.Docs.SearchRules.query(params["q"]),
         {:ok, offset} <- Commands.offset(params["offset"]) do
      if q do
        with :ok <- may_search(who) do
          question_search(scope, who, q, params)
        end
      else
        page = Search.question_list(scope, offset)

        {:ok,
         ok(
           note(who) ++
             [
               {"docs",
                Enum.map(page.docs, fn d ->
                  object([{"slug", d.slug}, {"title", d.title}, {"questions", d.questions}])
                end)},
               {"more", if(page.more, do: Integer.to_string(page.more))}
             ]
         )}
      end
    end
  end

  defp question_search(scope, who, q, params) do
    prefix = [prefix: Commands.prefix?(params)]

    with {:ok, docs} <- searched(Search.questions(scope, q, prefix)),
         {:ok, %{matched: matched, questions: qs}} <- with_threads(scope, who, q, prefix, docs) do
      {:ok,
       ok(
         note(who) ++
           [{"questions", Enum.map(qs, &Json.question/1)}, {"matched", matched}] ++
           hint(who, :questions, matched, length(qs), nil)
       )}
    end
  end

  # An agent is answered from the questions threads answer too (a
  # thread's record: docs/agents.md, "The archive card"), among the docs'
  # by how well each matches (`ThreadSearch.Rules.merge/3`); only threads
  # it may read. A person's Docs page asks for the docs' alone.
  defp with_threads(scope, {:agent, _}, q, prefix, docs) do
    case Aveline.Chat.ThreadSearch.Slots.bounded(scope, fn -> ChatStore.ThreadSearch.questions(scope, q, prefix) end) do
      {:ok, threads} -> {:ok, Aveline.Chat.ThreadSearch.Rules.merge(docs, threads)}
      {:error, :slow} -> {:error, :threads_slow}
      other -> searched(other)
    end
  end

  defp with_threads(_scope, {:person, _, _}, _q, _prefix, docs), do: {:ok, docs}

  # The list without a search: newest first, the orientation pinned
  # first on the first page of an unfiltered list.
  defp browse_json(scope, who, list) do
    Store.ensure_orientation(scope)
    page = Store.list(scope, list.tags, list.cursor, Docs.page() + 1)
    more? = length(page) > Docs.page()
    page = Enum.take(page, Docs.page())

    first =
      if list.cursor == nil and list.tags == [],
        do: List.wrap(Store.orientation(scope)),
        else: []

    tally =
      if list.counts,
        do:
          Tallies.tried(fn ->
            {Store.view_count(scope, %{tags: [list.tags]}), Tallies.total(scope, Tallies.everything())}
          end)

    {:ok,
     ok(
       note(who) ++
         [
           {"docs", Enum.map(first ++ page, &Json.item/1)},
           {"more", if(more?, do: cursor_of(List.last(page)))},
           {"answers", []}
         ] ++ pinned_docs(scope, who, list.cursor == nil) ++ Json.counts(tally)
     )}
  end

  defp cursor_of(doc), do: "#{doc.at_ms}_#{doc.id}"

  # ---------- Views ----------

  @board_page 20
  # At most this many tag columns on a board (and then "none").
  @board_columns 50
  # A column asked for with `rows=` has this many docs at most (its first
  # page and four more), and the columns that many past their first pages.
  @board_rows 220
  @board_more 1000

  # `GET docs?view=&column=&offset=&q=&tag=`: the docs a saved view shows,
  # its order, paged by offset; `column` (a tag of its scope, or `none`)
  # narrows to one column of its board. `{docs, more, view, count}` (`view`
  # as it is now: what its reader says the docs are of); with
  # `counts=1`, `total` (the view's own) too.
  defp view_list_json(scope, who, params) do
    with {:ok, view} <- find_view(scope, params["view"]),
         {:ok, q} <- Aveline.Docs.SearchRules.query(params["q"]),
         {:ok, tags} <- Commands.tag_filter(params["tag"]),
         {:ok, column} <- Commands.column(view, params["column"]),
         {:ok, offset} <- Commands.offset(params["offset"]),
         :ok <- if(q, do: may_search(who), else: :ok) do
      o = %{
        q: q,
        tags: [view.tags, tags],
        edited_days: view.edited_days,
        sort: view.sort,
        column: column
      }

      # A column's list pages on its own: its count, never the view's.
      tally? = Commands.counts?(params) and column == nil
      if tally?, do: Store.ensure_orientation(scope)

      read =
        searching(q, fn deadline! ->
          page = Store.view_list(scope, Map.merge(o, %{limit: Docs.page() + 1, offset: offset}))
          deadline!.()

          if tally?,
            do: {page, Json.counts(Tallies.tried(fn -> {Store.view_count(scope, o), Tallies.total(scope, view)} end))},
            else: {page, [{"count", Store.view_count(scope, o)}]}
        end)

      with {:ok, {page, counts}} <- read do
        {:ok,
         ok(
           note(who) ++
             [
               {"docs", page |> Enum.take(Docs.page()) |> Enum.map(&Json.item/1)},
               {"more", if(length(page) > Docs.page(), do: Integer.to_string(offset + Docs.page()))},
               {"view", Json.view(view)}
             ] ++ pinned_docs(scope, who, offset == 0 and column == nil) ++ counts
         )}
      end
    end
  end

  defp find_view(scope, slug) do
    case Docs.view_slug?(slug) && Views.get(scope, slug) do
      %{} = v -> {:ok, v}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  `GET docs/board?view=&q=&tag=&rows=`: a view's board: a column a tag of its
  scope (the tags' order) and a trailing `none`, each `{tag, description,
  color, count, docs, more}` with its first 20 docs, or as many as `rows`
  (`<tag>:<n>`, with commas) asks of it, so an open board is read again as
  far as it is shown; a column pages on its own (`GET
  docs?view=&column=&offset=`). A column sent whole says how many docs it
  sends, whatever was written while the board was read.
  """
  @spec board_json(Scope.t(), who(), term()) :: answer()
  def board_json(scope, who, params) do
    with {:ok, view} <- find_view(scope, params["view"]),
         {:ok, q} <- Aveline.Docs.SearchRules.query(params["q"]),
         {:ok, tags} <- Commands.tag_filter(params["tag"]),
         {:ok, rows} <- Commands.board_rows(params["rows"]),
         :ok <- if(view.group_by, do: :ok, else: {:error, {:invalid, :board, :no_group}}),
         :ok <- if(q, do: may_search(who), else: :ok) do
      base = %{
        q: q,
        tags: [view.tags, tags],
        edited_days: view.edited_days,
        sort: view.sort
      }

      scoped =
        Tags.tags(scope)
        |> Enum.filter(&(Docs.scope(&1.slug) == view.group_by))

      # A board's columns are capped: a list query each, and one grouped
      # count for them all.
      shown = Enum.take(scoped, @board_columns)

      columns =
        Enum.map(shown, fn t -> {t.slug, t.description, t.color, {:tag, t.slug}} end) ++
          [{"none", "No #{view.group_by} tag", "grey", {:none, view.group_by}}]

      limits = limits(Enum.map(columns, &elem(&1, 0)), rows)

      read =
        searching(q, fn deadline! ->
          counts = Store.view_counts(scope, base, view.group_by)

          pages =
            Enum.zip_with(columns, limits, fn {_, _, _, column}, limit ->
              deadline!.()

              Store.view_list(
                scope,
                Map.merge(base, %{column: column, limit: limit + 1, offset: 0})
              )
            end)

          {counts, pages}
        end)

      with {:ok, {counts, pages}} <- read do
        board(who, view, scoped, columns, counts, Enum.zip(pages, limits))
      end
    end
  end

  # How many docs each column is read to: what was asked of it, while there
  # is room past the first pages.
  defp limits(slugs, rows) do
    {limits, _room} =
      Enum.map_reduce(slugs, @board_more, fn slug, room ->
        more = rows |> Map.get(slug, 0) |> min(@board_rows) |> Kernel.-(@board_page) |> max(0) |> min(room)
        {@board_page + more, room - more}
      end)

    limits
  end

  defp board(who, view, scoped, columns, counts, pages) do
    json =
      Enum.zip(columns, pages)
      |> Enum.map(fn {{slug, description, color, _column}, {page, limit}} ->
        object([
          {"tag", slug},
          {"description", description},
          {"color", color},
          {"count", column_count(page, limit, Map.get(counts, slug, 0))},
          {"docs", page |> Enum.take(limit) |> Enum.map(&Json.item/1)},
          {"more", if(length(page) > limit, do: Integer.to_string(limit))}
        ])
      end)

    {:ok,
     ok(
       note(who) ++
         [{"view", Json.view(view)}, {"columns", json}, {"tags_in_scope", length(scoped)}]
     )}
  end

  # The counts and each column are statements of their own, so a doc written
  # between them is in one and not the other. A column here whole is its own
  # count; of a longer one, no fewer than were read.
  defp column_count(page, limit, _counted) when length(page) <= limit, do: length(page)
  defp column_count(page, _limit, counted), do: max(counted, length(page))

  @doc """
  `GET doc-views`: `{views, total}`, in the order they were made, each with
  its `count`; `total`, every doc (both left out when they could not be had).
  """
  @spec views_json(Scope.t(), who()) :: answer()
  def views_json(scope, who) do
    Store.ensure_orientation(scope)
    all = Views.all(scope)

    {:ok,
     ok(
       note(who) ++
         case Tallies.tried(fn -> Tallies.views(scope, all) end) do
           nil ->
             [{"views", Enum.map(all, &Json.listed_view(&1, nil))}]

           {total, counts} ->
             [{"views", Enum.map(all, &Json.listed_view(&1, Map.get(counts, &1.slug, 0)))}, {"total", total}]
         end ++ pinned_views(scope, who)
     )}
  end

  @doc "`POST doc-views {name, tags?, edited_days?, group_by?, sort?, layout?}`: a new view. `{view}`."
  @spec create_view_json(Scope.t(), who(), term()) :: answer()
  def create_view_json(scope, who, body) do
    with {:ok, body} <- request(body),
         :ok <- may_tag(who),
         {:ok, f} <- Docs.check_view(body, Tags.tag_slugs(scope)),
         {:ok, v} <- Views.create(scope, f, actor(who)) do
      told(scope)
      {:ok, ok(note(who) ++ [{"view", Json.view(v)}])}
    end
  end

  @doc "`POST doc-views/:slug {...}`: a view changed (a field left out keeps its value). `{view}`."
  @spec update_view_json(Scope.t(), who(), term(), term()) :: answer()
  def update_view_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_tag(who),
         {:ok, view} <- find_view(scope, slug),
         known = Tags.tag_slugs(scope) |> MapSet.union(MapSet.new(view.tags)),
         {:ok, f} <- Docs.check_view(body, known, Map.from_struct(view)),
         {:ok, v} <- Views.update(scope, slug, f, actor(who)) do
      told(scope)
      {:ok, ok(note(who) ++ [{"view", Json.view(v)}])}
    end
  end

  @doc "`POST doc-views/:slug/delete`: the view gone (the docs stay). `{}`."
  @spec delete_view_json(Scope.t(), who(), term()) :: answer()
  def delete_view_json(scope, who, slug) do
    with :ok <- may_tag(who),
         true <- Docs.view_slug?(slug) || {:error, :not_found},
         :ok <- Views.delete(scope, slug) do
      told(scope)
      {:ok, ok(note(who))}
    end
  end

  # ---------- A doc ----------

  @doc """
  `GET docs/:slug?v=`: `{doc}`, the current version or the one asked
  (read-only). With `section=` (docs/workshop.md, "Searching the docs"):
  `{section: {slug, title, version, heading, level, text}}`, that section
  alone (its heading line and what is under it, subsections included).
  """
  @spec get_json(Scope.t(), who(), term(), term(), term()) :: answer()
  def get_json(scope, who, slug, v, section \\ nil)

  def get_json(scope, who, slug, v, section) when section not in [nil, ""] do
    with {:ok, section} <- Commands.section(section),
         :ok <- Store.ensure_orientation(scope),
         {:ok, doc} <- find(scope, slug, v) do
      case Aveline.Docs.Sections.find(doc.body, section) do
        {:ok, s} -> {:ok, ok(note(who) ++ [{"section", Json.section(doc, s)}])}
        {:error, []} -> {:error, {:invalid, :section, :no_headings}}
        {:error, headings} -> {:error, {:invalid, :section, {:none, headings}}}
      end
    end
  end

  def get_json(scope, who, slug, v, _section) do
    with :ok <- Store.ensure_orientation(scope),
         {:ok, doc} <- find(scope, slug, v) do
      {:ok, ok(note(who) ++ [{"doc", Json.doc(doc, extra(scope, who, doc, v))}])}
    end
  end

  defp extra(scope, who, doc, v),
    do: mentions(scope, who, doc, v) ++ body_links(scope, who, doc) ++ pinned?(scope, who, doc)

  # Where a doc is mentioned, on people's read of its current version
  # (docs/workshop.md, "Docs in the chat"): one indexed read.
  defp mentions(scope, {:person, _, _}, doc, v) when v in [nil, ""],
    do: [{"mentions", Enum.map(Links.mentions(scope, doc.slug), &Json.mention/1)}]

  defp mentions(_scope, _, _, _), do: []

  # The docs, views and queries a doc's text references, as they are now
  # (docs/workshop.md, "Docs in the chat"): people's alone; an agent reads
  # the words as written.
  defp body_links(scope, {:person, _, _}, doc) do
    pairs = Aveline.Chat.Rules.links(doc.body)

    [
      {"links",
       pairs
       |> Links.of(Links.resolve(scope, pairs))
       |> Enum.map(&Wire.link_json/1)}
    ]
  end

  defp body_links(_scope, _agent, _doc), do: []

  @doc """
  `GET doc-links`: what a reference may name, for the composer's picker
  (docs/workshop.md, "Docs in the chat"): `{docs: [{slug, title}], views:
  [{slug, name}], queries: [{name, description}]}`, current and undeleted,
  docs newest first (at most 500).
  """
  @spec links_json(Scope.t(), who()) :: answer()
  def links_json(scope, who) do
    Store.ensure_orientation(scope)

    {:ok,
     ok(
       note(who) ++
         [
           {"docs", Enum.map(Store.titles(scope, 500), &object([{"slug", &1.slug}, {"title", &1.title}]))},
           {"views",
            Enum.map(
              Views.all(scope),
              &object([{"slug", &1.slug}, {"name", &1.name}])
            )},
           {"queries",
            scope
            |> Aveline.Queries.Store.list(Aveline.Queries.Rules.page())
            |> Enum.reject(& &1.deleted)
            |> Enum.map(&object([{"name", &1.name}, {"description", &1.description}]))}
         ]
     )}
  end

  defp find(scope, slug, v) when v in [nil, ""] do
    case Docs.slug?(slug) && Store.current(scope, slug) do
      %Version{} = doc -> {:ok, doc}
      _ -> {:error, :not_found}
    end
  end

  defp find(scope, slug, v) do
    with true <- Docs.slug?(slug),
         {:ok, n} <- Commands.version_number(v),
         %Version{} = doc <- Store.version(scope, slug, n) do
      {:ok, doc}
    else
      _ -> {:error, :not_found}
    end
  end

  @doc "`GET docs/:slug/history?before=`: `{doc: {slug, title, latest}, versions, more}`, newest first."
  @spec history_json(Scope.t(), who(), term(), term()) :: answer()
  def history_json(scope, who, slug, before) do
    with {:ok, current} <- find(scope, slug, nil) do
      before =
        case before && Commands.version_number(before) do
          {:ok, n} -> n
          _ -> 0
        end

      page = Store.history(scope, slug, before, Docs.history_page() + 1)
      more? = length(page) > Docs.history_page()
      page = Enum.take(page, Docs.history_page())

      {:ok,
       ok(
         note(who) ++
           [
             {"doc", Json.history_head(current, pinned?(scope, who, current))},
             {"versions", Enum.map(page, &Json.version/1)},
             {"more", if(more?, do: List.last(page).version)}
           ]
       )}
    end
  end

  @doc "`GET orientation` (agents): `{note, doc}`."
  @spec orientation_json(Scope.t(), who()) :: answer()
  def orientation_json(scope, who) do
    {:ok, ok(note(who) ++ [{"doc", Json.doc(Store.orientation(scope))}])}
  end

  # ---------- Writes ----------

  @doc "`POST docs {title, body, summary?, tags?, why}`: version 1 of a new doc. `{doc}`."
  @spec create_json(Scope.t(), who(), term()) :: answer()
  def create_json(scope, who, body) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_create(body, kind(who), Tags.tag_slugs(scope)),
         {:ok, thread} <- line_thread(scope, who, command.thread) do
      scope
      |> Store.create(Commands.new_doc(command), actor(who), cap(who))
      |> then(&lined(scope, &1, who, thread, :created))
      |> then(&written(scope, &1, who))
    end
  end

  # ---------- A doc's change in a thread ----------

  # The thread an agent's doc write is recorded against (`thread`, the
  # same thread `send` may write in: the deployer any, a builder its own;
  # 403 otherwise, before anything is written), or nil. The command's
  # parse refused a person's.
  defp line_thread(_scope, _who, nil), do: {:ok, nil}

  defp line_thread(scope, {:agent, agent}, id) when is_integer(id) do
    with %{} = thread <- ChatStore.Threads.agent_thread(scope, id) || {:error, :not_found},
         :ok <- owns(agent, thread) do
      {:ok, thread}
    end
  end

  # The chat's rule (a builder writes in its own threads), its refusal as
  # this area's reason.
  defp owns(agent, thread) do
    case AgentCommands.owns(Facts.agent(agent), Facts.thread(thread)) do
      :ok -> :ok
      {:error, :not_your_thread} -> {:error, {:forbidden, :not_your_thread}}
    end
  end

  # After a write, its quiet line in the thread (no bell, no unread, no
  # Telegram, nobody's `wait`): said on the thread's channel alone.
  defp lined(scope, {:ok, doc} = written, {:agent, agent}, %{} = thread, change) do
    event = Links.record_event(scope, thread.id, doc.slug, Atom.to_string(change), doc.why, agent)
    ChatStore.Broadcasts.announce(scope, {:thread, thread.id, "doc_event", Wire.doc_event_json(event)})
    written
  end

  defp lined(_scope, written, _who, _thread, _change), do: written

  @doc """
  `POST docs/:slug {base, body, title?, summary?, tags?, why}`: the next
  version, the whole doc (a field left out keeps its value). 409 `changed`
  (with `current`) when `base` is not the latest version.
  """
  @spec save_json(Scope.t(), who(), term(), term()) :: answer()
  def save_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_save(body, kind(who), Tags.tag_slugs(scope)),
         {:ok, thread} <- line_thread(scope, who, command.thread) do
      next(
        scope,
        who,
        slug,
        command.base,
        &Commands.decide_save(command, &1),
        {thread, Commands.change_of(command.fields)}
      )
    end
  end

  @doc """
  `POST docs/:slug/questions {add | remove, why, base?}`: the next version
  with a question added (at the end) or removed (docs/workshop.md,
  "Questions a doc answers"). `{doc}`.
  """
  @spec questions_json(Scope.t(), who(), term(), term()) :: answer()
  def questions_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_question(body, kind(who)),
         {:ok, thread} <- line_thread(scope, who, command.thread) do
      next(scope, who, slug, command.base, &Commands.decide_question(command, &1), {thread, :updated})
    end
  end

  @doc """
  `POST docs/:slug/edit {base, why, edits: [{replace, with}]}`: the next
  version by exact-text edits on the body, in order, each matching
  exactly once (422 with the count otherwise).
  """
  @spec edit_json(Scope.t(), who(), term(), term()) :: answer()
  def edit_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_edit(body, kind(who)),
         {:ok, thread} <- line_thread(scope, who, command.thread) do
      next(scope, who, slug, command.base, &Commands.decide_edit(command, &1), {thread, :updated})
    end
  end

  @doc """
  `POST docs/:slug/restore {version, why}`: the next version with an old
  version's title, summary, body, tags and questions (a tag since deleted is left
  off). `{doc}`.
  """
  @spec restore_json(Scope.t(), who(), term(), term()) :: answer()
  def restore_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_restore(body),
         %Version{} = old <- (Docs.slug?(slug) && Store.version(scope, slug, command.version)) || {:error, :not_found} do
      # The tags still there are read inside the write, under the tags' lock.
      next(scope, who, slug, nil, &Commands.decide_restore(command, old, &1, Tags.tag_slugs(scope)))
    end
  end

  @doc """
  `POST docs/:slug/move {from, to}` (people): the next version with the
  doc's tag of one scope replaced (null: none), as a board's card is
  moved; decided on the current version under its lock, so every other tag
  and every word stays as it is then. 409 `moved` when its tag of that
  scope is no longer `from`. `{doc}`.
  """
  @spec move_json(Scope.t(), who(), term(), term()) :: answer()
  def move_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_move(body) do
      next(scope, who, slug, nil, &Commands.decide_move(command, &1))
    end
  end

  @doc "`POST docs/:slug/delete {why}` and `/undelete`: a version, deleted or back. Never the orientation."
  @spec delete_json(Scope.t(), who(), term(), term(), boolean()) :: answer()
  def delete_json(scope, who, slug, body, deleted?) do
    with {:ok, body} <- request(body),
         :ok <- may_write(who),
         {:ok, command} <- Commands.parse_delete(body, deleted?) do
      next(scope, who, slug, nil, &Commands.decide_delete(command, &1))
    end
  end

  # The write: the decision runs on the locked current version inside the
  # store's transaction; its quiet line and the lobby's word after.
  defp next(scope, who, slug, base, decide, line \\ {nil, nil}) do
    {thread, change} = line

    with true <- Docs.slug?(slug) || {:error, :not_found} do
      case Store.next(scope, slug, base, actor(who), cap(who), decide) do
        {:ok, doc} -> written(scope, lined(scope, {:ok, doc}, who, thread, change), who)
        {:error, reason} -> {:error, reason}
      end
    end
  end

  # ---------- Tags ----------

  @doc "`GET doc-tags`: `{tags}`, each `{slug, description, color, count}`."
  @spec tags_json(Scope.t(), who()) :: answer()
  def tags_json(scope, who) do
    {:ok, ok(note(who) ++ [{"tags", Enum.map(Tags.tags(scope), &Json.tag/1)}])}
  end

  @doc "`POST doc-tags {slug, description, color, position?}`: a new tag. `{tag}`."
  @spec create_tag_json(Scope.t(), who(), term()) :: answer()
  def create_tag_json(scope, who, body) do
    with {:ok, body} <- request(body),
         :ok <- may_tag(who),
         {:ok, t} <- Commands.parse_new_tag(body),
         {:ok, tag} <- Tags.create_tag(scope, t.slug, t.description, t.color, actor(who), t.position) do
      told(scope)
      {:ok, ok(note(who) ++ [{"tag", Json.tag(tag)}])}
    end
  end

  @doc """
  `POST doc-tags/:slug {slug?, description?, color?, position?}`: a tag
  changed (`position` null: back to by name; left out: kept). A new
  slug is written on every doc's current version (past versions keep the
  old). `{tag}`.
  """
  @spec update_tag_json(Scope.t(), who(), term(), term()) :: answer()
  def update_tag_json(scope, who, slug, body) do
    with {:ok, body} <- request(body),
         :ok <- may_tag(who),
         %{} = tag <- Tags.tag(scope, slug) || {:error, :not_found},
         {:ok, t} <- Commands.parse_tag_change(body, tag),
         {:ok, tag} <- Tags.update_tag(scope, slug, t.slug, t.description, t.color, t.position, actor(who)) do
      told(scope)
      {:ok, ok(note(who) ++ [{"tag", Json.tag(tag)}])}
    end
  end

  @doc "`POST doc-tags/:slug/delete`: the tag gone, taken off every doc's current version. `{}`."
  @spec delete_tag_json(Scope.t(), who(), term()) :: answer()
  def delete_tag_json(scope, who, slug) do
    with :ok <- may_tag(who),
         :ok <- Tags.delete_tag(scope, slug) do
      told(scope)
      {:ok, ok(note(who))}
    end
  end
end
