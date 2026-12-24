defmodule Aveline.Chat.People do
  @moduledoc """
  The chat's doors for people (lifted from the Workshop's
  `Workshop.Handlers.People`; docs/api.md), under
  `/papi/workspaces/<slug>`:

      GET    /                       the threads, unread counts (?archived=1|all)
      POST   /threads                a new thread and its first message
      GET    /threads/:id?before=    a thread, its messages paged back
      POST   /threads/:id/messages   a message (text, images)
      POST   /threads/:id/title      {title}
      POST   /threads/:id/pin, /unpin  the reader's own pin
      POST   /threads/:id/archive
      POST   /threads/:id/unarchive
      POST   /threads/:id/read       {message_id}
      POST   /threads/:id/forms/:form_id/answer {answers}
      POST   /threads/:id/archive-card            "Archive?": a checking card
      POST   /threads/:id/archive-cards/:card_id/answer {answer: archive|keep, at}
      POST   /threads/:id/record     {summary, questions}, an archived thread's
      POST   /threads/:id/grids/:message_id/review {items, comment}
      POST   /messages/:id/answer    {answer: approve|decline}, an owner only
      POST   /messages/:id/react     {reaction}
      GET    /files/:id              an image
      GET    /bell?before=           the bell's entries and its count
      POST   /bell/read              {items: [{subject, at_ms}]}
      GET    /members                (Aveline.Workspaces.MemberDoors: the people, roles, joined, invited by)

  The workspace door has already let only a member of this workspace in
  (`AvelineWeb.Plugs.WorkspaceDoor`): everyone else met the unknown
  answer before a byte of the body was read. Each function takes the
  workspace (`Aveline.Chat.Scope`) and the member (`Aveline.Chat.Member`:
  the session's account and its role here, never anything the request
  says), and every id the request names is looked up inside this
  workspace alone: another workspace's id is "not there", the same
  answer as an id that names nothing.

  Each door is `parse -> load -> decide -> write -> render`: the pure
  steps are `Aveline.Chat.Commands` (and `Aveline.Cards.Commands`,
  `Aveline.Chat.Uploads`, `Aveline.Chat.Forms.Rules`), deciding on typed
  facts (`Aveline.Chat.Facts`); this module loads and writes through the
  stores. Each answers `{:ok, json_text}` (or `{:ok, data}` where noted)
  or `{:error, reason}`: a refusal as data, said by
  `Aveline.Chat.Refusal.render/1` in the controller.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Cards.Commands, as: CardCommands
  alias Aveline.Chat.Archive.Card, as: ArchiveCard
  alias Aveline.Chat.Archive.Rules, as: ArchiveRules
  alias Aveline.Chat.Archive.Store, as: Archive
  alias Aveline.Chat.Bell.Page, as: BellPage
  alias Aveline.Chat.Bell.Rules, as: BellRules
  alias Aveline.Chat.Forms.Rules, as: FormRules
  alias Aveline.Chat.Forms.Store, as: Forms
  alias Aveline.Chat.Reviews.Review
  alias Aveline.Chat.Reviews.Rules, as: ReviewRules
  alias Aveline.Chat.Reviews.Store, as: Reviews
  alias Aveline.Chat.ThreadSearch.Rules, as: SearchRules
  alias Aveline.Chat.{Commands, Facts, Limiter, Member, Refusal, Rules, Scope, Store, Uploads, Wire}
  alias Aveline.Workspaces.MemberDoors

  @typedoc "A door's answer: the JSON, or a refusal as data."
  @type answer :: {:ok, String.t()} | {:error, Refusal.t()}

  @doc "Messages a page of a thread holds."
  @spec page_size() :: pos_integer()
  def page_size, do: 50
  @spec per_minute() :: pos_integer()
  def per_minute, do: 30
  @spec per_hour() :: pos_integer()
  def per_hour, do: 600
  @doc "Threads a page of the list holds."
  @spec list_page_size() :: pos_integer()
  def list_page_size, do: 30
  @doc "What one account may do a minute besides posting: rename, archive, mark read, answer."
  @spec acts_per_minute() :: pos_integer()
  def acts_per_minute, do: 120
  @doc "Uploads (multipart posts) one account may start a minute."
  @spec uploads_per_minute() :: pos_integer()
  def uploads_per_minute, do: 20
  @doc "Images one account may fetch a minute."
  @spec files_per_minute() :: pos_integer()
  def files_per_minute, do: 120

  defp role_name(role), do: Aveline.Workspaces.Rules.role_name(role)

  # ---------- The list ----------

  @doc """
  A page of the list and the cursor of the next (nil: the last page). With
  `pin?` (every owner, the agent), every thread with a card waiting for an
  owner comes first on the first page, archived or not, and on no other
  page; the rest are the threads not archived, newest activity first.
  `reader` is the account counting unread (nil: the agent).
  """
  @spec list_page(Scope.t(), String.t() | nil, boolean(), tuple() | nil, keyword()) :: {[map()], tuple() | nil}
  def list_page(scope, reader, pin?, before, opts \\ []) do
    pinned_page(scope, reader, pin?, before, fn r, b, l -> Store.Threads.threads(scope, r, b, l, opts) end)
  end

  # The first page: the reader's own pins first (within them, the ones
  # whose card waits for an owner lead, then the rest by activity), then
  # the other threads whose card waits for an owner (`pin?`), then the
  # rest. The waiting cards are one block on the first page only.
  defp pinned_page(scope, reader, pin?, before, fetch, archived? \\ false) do
    waiting = if pin?, do: Store.Threads.pending_threads(scope, reader), else: []
    page = fetch.(reader, before, list_page_size() + 1)
    more? = length(page) > list_page_size()
    page = Enum.take(page, list_page_size())
    next = next_cursor(more?, page)
    waiting_ids = Enum.map(waiting, & &1.thread.id)
    rest = Enum.reject(page, &(&1.thread.id in waiting_ids))

    shown =
      if before == nil do
        {mine, others} =
          Enum.split_with(waiting, &(&1[:pinned] == true and (archived? or not &1.thread.archived)))

        {pins, unpinned} = Enum.split_with(rest, &(&1[:pinned] == true))
        mine ++ pins ++ Enum.map(others, &unpinned_here/1) ++ unpinned
      else
        rest
      end

    {shown, next}
  end

  # A waiting card's thread pinned but outside the filter does not wear
  # its pin here.
  defp unpinned_here(%{pinned: true} = listed), do: %{listed | pinned: false}
  defp unpinned_here(listed), do: listed

  defp next_cursor(true, [_ | _] = page) do
    last = List.last(page)

    case last[:pinned] do
      nil -> {last.order_us, last.thread.id}
      pinned -> {if(pinned, do: 1, else: 0), last.order_us, last.thread.id}
    end
  end

  defp next_cursor(_, _), do: nil

  defp more_json(nil), do: nil
  defp more_json(cursor), do: Commands.cursor_to_string(cursor)

  @doc """
  `GET /?before=`: `{role, me, shortcuts, threads, more, people, skills,
  workspace}`, a page of the list; `more` is the next page's cursor or
  null; `people` everyone here now, as `GET /members` says them. Every
  owner's first page leads with the threads whose card waits for an owner
  (`needs_you`). `workspace` (`{id, slug, name, role}`) is v2's: the
  workspace overview.
  """
  @spec threads_json(Scope.t(), Member.t(), map(), String.t() | nil, integer()) :: answer()
  def threads_json(scope, %Member{user_id: user_id, role: role}, workspace, before, now_ms) do
    owner? = role == :owner
    {shown, next} = list_page(scope, user_id, owner?, Commands.parse_cursor(before))

    {:ok,
     ok([
       {"role", role_name(role)},
       {"me", user_id},
       {"shortcuts", shortcuts_json(role)},
       {"threads", listed(scope, shown, now_ms, owner?)},
       {"more", more_json(next)},
       {"people", people_json(scope)},
       skills_count(scope),
       {"workspace", workspace}
     ])}
  end

  @doc """
  `GET /?archived=1&before=`: the same shape, of the archived threads only,
  newest activity first.
  """
  @spec archived_json(Scope.t(), Member.t(), map(), String.t() | nil, integer()) :: answer()
  def archived_json(scope, %Member{user_id: user_id, role: role}, workspace, before, now_ms) do
    owner? = role == :owner

    page =
      Store.Threads.threads(scope, user_id, Commands.parse_cursor(before), list_page_size() + 1, archived: true)

    more? = length(page) > list_page_size()
    page = Enum.take(page, list_page_size())

    {:ok,
     ok([
       {"role", role_name(role)},
       {"me", user_id},
       {"shortcuts", shortcuts_json(role)},
       {"archived", true},
       {"threads", listed(scope, page, now_ms, owner?)},
       {"more", more_json(next_cursor(more?, page))},
       {"people", people_json(scope)},
       skills_count(scope),
       {"workspace", workspace}
     ])}
  end

  @doc """
  `GET /?archived=all&before=`: the open threads and the archived ones
  together in one keyset page, the owners' pins first on the first page.
  """
  @spec all_json(Scope.t(), Member.t(), map(), String.t() | nil, integer()) :: answer()
  def all_json(scope, %Member{user_id: user_id, role: role}, workspace, before, now_ms) do
    owner? = role == :owner

    {shown, next} =
      pinned_page(
        scope,
        user_id,
        owner?,
        Commands.parse_cursor(before),
        fn r, b, l -> Store.Threads.threads(scope, r, b, l, archived: :all) end,
        true
      )

    {:ok,
     ok([
       {"role", role_name(role)},
       {"me", user_id},
       {"shortcuts", shortcuts_json(role)},
       {"archived", "all"},
       {"threads", listed(scope, shown, now_ms, owner?)},
       {"more", more_json(next)},
       {"people", people_json(scope)},
       skills_count(scope),
       {"workspace", workspace}
     ])}
  end

  # Load: a thread of this workspace by the path's id, else not there.
  defp find_thread(scope, raw) do
    with {:ok, id} <- Commands.parse_id(raw), do: found(Store.Threads.thread(scope, id))
  end

  @doc """
  `GET /agent-searches/:id`: `{search}`, one agent's search as its
  thread shows it (the Search Desk's banner reads it: who searched,
  when, where, how many it found then).
  """
  @spec agent_search_json(Scope.t(), term()) :: answer()
  def agent_search_json(scope, raw_id) do
    with {:ok, id} <- Commands.parse_id(raw_id),
         {:ok, line} <- found(Aveline.Chat.SearchLines.line(scope, id)) do
      {:ok, ok([{"search", Wire.search_event_json(line)}])}
    end
  end

  # The agents' searches a page of a thread's messages covers
  # (`Aveline.Chat.SearchLines.lines/4`), as people's wire carries them.
  defp search_events(scope, thread_id, page) do
    {first, last} = if page == [], do: {nil, nil}, else: {hd(page).id, List.last(page).id}
    scope |> Aveline.Chat.SearchLines.lines(thread_id, first, last) |> Enum.map(&Wire.search_event_json/1)
  end

  # Load: a message of this workspace by the path's id, else not there.
  defp find_message(scope, raw) do
    with {:ok, id} <- Commands.parse_id(raw), do: found(Store.Messages.message(scope, id))
  end

  defp found(nil), do: {:error, :not_found}
  defp found(row), do: {:ok, row}

  @doc """
  `GET /threads/:id?before=&around=&after=`: `{role, me, thread,
  shortcuts, messages, doc_events, more, newer, people, reactions,
  pinned}`, the newest page (or the page before message `before`),
  oldest first, with the quiet doc lines its span covers. `more`: older
  messages are left; `newer`: newer ones are.

  `around=ID` is the page around a message of the thread (one a search
  found): the #{25} up to and with it and the #{25} after it; a thread
  with no such message is not there (404). From such a page a reader
  goes on with `before=` (its first message) and `after=ID`: the page
  after message `ID`, oldest first. `around` wins over `after`, `after`
  over `before`.
  """
  @spec thread_json(Scope.t(), Member.t(), term(), String.t() | nil, integer(), map()) :: answer()
  def thread_json(scope, %Member{user_id: user_id, role: role}, raw_id, before, now_ms, at \\ %{}) do
    with {:ok, thread} <- find_thread(scope, raw_id),
         {:ok, {page, more?, newer?, from, to}} <- thread_page(scope, thread.id, Commands.parse_before(before), at) do
      # The quiet doc lines the page's span covers: those after its first
      # message (from the thread's start when it has no older page) and
      # before the next page's first (to the end on the newest page).
      events = Aveline.Docs.Links.events(scope, thread.id, from, to)

      {:ok,
       ok([
         {"role", role_name(role)},
         {"me", user_id},
         # `unread`: what the reader has not read of it, so a page that
         # opens it away from its end (at a message a search found) can
         # count them under the pane without reading them.
         {"thread",
          Wire.thread_json(thread, Store.Reads.unread(scope, user_id, thread.id), now_ms,
            starter: may_move?(user_id, role, thread)
          )},
         {"shortcuts", shortcuts_json(role)},
         {"messages", Enum.map(page, &Wire.message_json(&1, nil))},
         {"doc_events", Enum.map(events, &Wire.doc_event_json/1)},
         {"more", more?},
         {"newer", newer?},
         {"people", people_json(scope)},
         {"reactions", Wire.reaction_kinds_json()},
         {"pinned", Store.Threads.pinned?(scope, user_id, thread.id)},
         {"search_events", search_events(scope, thread.id, page)},
         # The thread's record (docs/api.md, "The archive card"): null
         # while it was never archived and holds no summary.
         {"record", Wire.record_json(Archive.record(scope, thread.id))}
       ])}
    end
  end

  # A thread's page: its messages, whether older and newer ones are
  # left, and the span of its doc lines: from the message they come
  # after (0: the thread's start) to the one they stop before (nil: the
  # page reaches the newest).
  defp thread_page(scope, thread_id, before, at) do
    around = Commands.parse_before(at[:around])
    later = Commands.parse_before(at[:after])
    from = fn page, older? -> if older? and page != [], do: hd(page).id, else: 0 end
    to = fn page, newer? -> if newer? and page != [], do: List.last(page).id + 1 end

    cond do
      around > 0 ->
        case Store.Messages.around(scope, thread_id, around, around_half()) do
          nil ->
            {:error, :not_found}

          %{messages: page, older: older?, newer: newer?} ->
            {:ok, {page, older?, newer?, from.(page, older?), to.(page, newer?)}}
        end

      later > 0 ->
        {page, newer?} = Store.Messages.later(scope, thread_id, later, page_size())
        {:ok, {page, true, newer?, if(page == [], do: later + 1, else: hd(page).id), to.(page, newer?)}}

      true ->
        page = Store.Messages.messages(scope, thread_id, before, page_size() + 1)
        more? = length(page) > page_size()
        page = if more?, do: Enum.drop(page, 1), else: page
        {:ok, {page, more?, before > 0, from.(page, more?), if(before > 0, do: before)}}
    end
  end

  @doc "How many messages `around=` answers with on each side of the one asked for."
  @spec around_half() :: pos_integer()
  def around_half, do: 25

  @doc "Whether the reader may move this thread between agents: its starter, or an owner."
  @spec may_move?(String.t(), Aveline.Workspaces.Rules.role(), map()) :: boolean()
  def may_move?(user_id, role, thread),
    do: role == :owner or (thread.created_by != nil and thread.created_by == user_id)

  # How many skills the workspace holds (docs/api.md, "Skills").
  defp skills_count(scope), do: {"skills", Aveline.Skills.Store.count(scope)}

  # A page's rows. An archived thread's row says its `record` (what its
  # row shows: the summary, the questions, the releases, when); an open
  # one's has no such field.
  defp listed(scope, rows, now_ms, owner?) do
    records = Archive.records(scope, for(%{thread: %{archived: true, id: id}} <- rows, do: id))

    Enum.map(rows, fn row ->
      record = if row.thread.archived, do: {Map.get(records, row.thread.id)}
      Wire.listed_json(row, now_ms, owner?, record: record)
    end)
  end

  @doc """
  `GET /threads?q=&archived=&prefix=`: the threads a search finds, best
  first, twenty at most, in one page: `{threads, matched, count, in}`.
  Each is its list row with its `record` (null: none) and what matched
  (`Wire.found_json/2`). `archived` as the list reads it (none: the open
  ones; `1`; `all`); `in` says which was searched. Over a thread's title
  and its record's summary and questions, never a message's words. The
  docs search's bounds: sixty a minute a person (429 `search_limited`),
  200 characters, the statement timeout (429 `search_slow`), the node's
  search slots (429 `search_busy`).
  """
  @spec search_json(Scope.t(), Member.t(), map(), integer()) :: answer()
  def search_json(scope, %Member{user_id: user_id, role: role}, params, now_ms) do
    owner? = role == :owner

    with {:ok, asked} <- SearchRules.parse(params),
         :ok <- if(asked.q, do: :ok, else: {:error, {:search, :empty}}),
         :ok <- may_search("user:" <> user_id),
         {:ok, {result, rows, records}} <-
           searched(
             Aveline.Chat.ThreadSearch.Slots.bounded(scope, fn ->
               result = Store.ThreadSearch.run(scope, :people, asked.q, asked.which, prefix: asked.prefix)
               ids = Enum.map(result.found, & &1.thread_id)
               {result, Store.Threads.listed(scope, user_id, ids, []), Archive.records(scope, ids)}
             end)
           ) do
      {:ok,
       ok([
         {"threads",
          found_rows(result.found, rows, fn row ->
            Wire.listed_json(row, now_ms, owner?, record: {Map.get(records, row.thread.id)})
          end)},
         {"matched", result.matched},
         {"count", result.count},
         {"in", Atom.to_string(asked.which)}
       ])}
    end
  end

  @doc "A caller's minute of thread searches (`key`: `user:ID` or `agent:ID`), or the refusal."
  @spec may_search(String.t()) :: :ok | {:error, Refusal.t()}
  def may_search(key) do
    case Limiter.allow([{"thread_search:" <> key <> ":minute", SearchRules.per_minute(), 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:search_limited, max(retry_after_s, 1)}}
    end
  end

  @doc "A bounded search's value, or why it has none, as a refusal."
  @spec searched({:ok, term()} | {:error, :slow | :busy | :unreadable}) :: {:ok, term()} | {:error, Refusal.t()}
  def searched({:ok, value}), do: {:ok, value}
  def searched({:error, :slow}), do: {:error, :search_slow}
  def searched({:error, :busy}), do: {:error, :search_busy}
  def searched({:error, :unreadable}), do: {:error, {:search, :unreadable}}

  @doc """
  The found threads as JSON, in the search's order: each one's list row
  (`row_json`) with what matched. A thread found but not listed (gone
  between the two reads) is left out.
  """
  @spec found_rows([SearchRules.Found.t()], [map()], (map() -> Jason.OrderedObject.t())) :: [Jason.OrderedObject.t()]
  def found_rows(found, rows, row_json) do
    by_id = Map.new(rows, &{&1.thread.id, &1})

    for f <- found, row = Map.get(by_id, f.thread_id), do: Wire.found_json(row_json.(row), f)
  end

  defp people_json(scope) do
    Enum.map(Aveline.Workspaces.Members.list(scope), &MemberDoors.member_json/1)
  end

  @doc "The composer's chips for a role: `[{label, action}]`, `action` `send`, `attach` or `archive`."
  @spec shortcuts_json(Aveline.Workspaces.Rules.role()) :: [Jason.OrderedObject.t()]
  def shortcuts_json(role) do
    Enum.map(Rules.shortcuts(role), fn
      {:send, words} -> object([{"label", words}, {"action", "send"}])
      {:archive, label} -> object([{"label", label}, {"action", "archive"}])
      {:attach, label} -> object([{"label", label}, {"action", "attach"}])
    end)
  end

  # ---------- Limits ----------

  @doc "The account's minute and hour of posts."
  @spec buckets(String.t()) :: [{String.t(), pos_integer(), pos_integer()}]
  def buckets(user_id) do
    [
      {"chat:" <> user_id <> ":minute", per_minute(), 60},
      {"chat:" <> user_id <> ":hour", per_hour(), 3600}
    ]
  end

  # Spend from the buckets (IO: the limiter), or the reason to answer.
  defp allow(buckets) do
    case Limiter.allow(buckets) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:rate_limited, max(retry_after_s, 1)}}
    end
  end

  defp acts(user_id), do: allow([{"chat_act:" <> user_id <> ":minute", acts_per_minute(), 60}])

  @doc """
  Spend one of the account's minute of acts (rename, archive, mark read,
  answer; the docs', queries' and builders' writes share it): `:ok`, or
  the reason, `{:rate_limited, s}`.
  """
  @spec acting(String.t()) :: :ok | {:error, {:rate_limited, pos_integer()}}
  def acting(user_id), do: acts(user_id)

  # Rename and archive: the thread's maker or an owner (one act).
  defp manage(scope, %Member{user_id: user_id, role: role}, raw_id) do
    with :ok <- acts(user_id),
         {:ok, thread} <- find_thread(scope, raw_id),
         :ok <- Commands.may_manage(user_id, role, Facts.thread(thread)),
         do: {:ok, thread}
  end

  # ---------- Posting ----------

  @doc """
  `POST /threads/:id/forms/:form_id/answer {answers}`: a person's answers
  to an agent's open form, once a form: any member, one act of their
  minute; a person's text message carries them (its words a summary), so
  the agent's `wait` hears them with this person's role and id. 409
  `closed` once answered or withdrawn. `{message, answer}`.
  """
  @spec answer_form_json(Scope.t(), Member.t(), term(), term(), term()) :: answer()
  def answer_form_json(scope, %Member{user_id: user_id}, raw_thread, raw_form, body) do
    with {:ok, thread} <- find_thread(scope, raw_thread),
         {:ok, form_id} <- Commands.parse_id(raw_form),
         {:ok, form} <- found(Forms.get(scope, form_id)),
         true <- form.thread_id == thread.id || {:error, :not_found},
         :ok <- acts(user_id),
         asked = Aveline.Chat.Forms.Form.from_row(form),
         {:ok, answers} <- FormRules.check_answers(asked, Commands.answers_field(body)) do
      draft = %{
        thread_id: thread.id,
        user_id: user_id,
        kind: "text",
        body: FormRules.answer_words(asked, answers),
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: [],
        tags: []
      }

      post = fn -> Store.Messages.post_budgeted(scope, draft, &Rules.budget(&1, 0)) end

      with {:ok, _form, said} <- answered(Forms.record_answer(scope, form.id, answers, post)) do
        said = Store.Messages.message(scope, said.id) || said
        asked = Store.Messages.message(scope, form.message_id)
        Store.Reads.mark_read(scope, user_id, thread.id, said.id)
        announce_message(scope, thread, said, nil)

        if asked,
          do: Store.Broadcasts.announce(scope, {:thread, thread.id, "card", Wire.message_json(asked, nil)})

        Store.Broadcasts.announce(scope, :inbox)

        {:ok,
         ok([
           {"message", asked && Wire.message_json(asked, nil)},
           {"answer", Wire.message_json(said, nil)}
         ])}
      end
    end
  end

  # ---------- The archive card ----------

  # A person's text message, as a chip or a button sends its words.
  defp said_draft(thread_id, user_id, words) do
    %{
      thread_id: thread_id,
      user_id: user_id,
      kind: "text",
      body: words,
      replies: [],
      card: nil,
      answer_of: nil,
      uploads: [],
      tags: []
    }
  end

  defp say(scope, thread_id, user_id, words),
    do: Store.Messages.post_budgeted(scope, said_draft(thread_id, user_id, words), &Rules.budget(&1, 0))

  # A card's own message, as it is now, to every open page of the thread.
  defp announce_card(_scope, _thread_id, nil), do: :ok

  defp announce_card(scope, thread_id, message_id) do
    case Store.Messages.message(scope, message_id) do
      nil -> :ok
      message -> Store.Broadcasts.announce(scope, {:thread, thread_id, "card", Wire.message_json(message, nil)})
    end
  end

  @doc "A thread's record as it is now, to every open page of the thread (`record`: `{thread_id, record}`)."
  @spec announce_record(Scope.t(), integer()) :: :ok
  def announce_record(scope, thread_id) do
    Store.Broadcasts.announce(
      scope,
      {:thread, thread_id, "record",
       object([{"thread_id", thread_id}, {"record", Wire.record_json(Archive.record(scope, thread_id))}])}
    )
  end

  @doc """
  `POST /threads/:id/archive-card`: "Archive?", from any member: their
  message (those words) with a card on it, checking, which the agent
  hears as a line of kind `archive_request` and answers. One live card a
  thread: 409 `archive_open` names the one there (`card_id`,
  `message_id`). 409 `archived` on an archived thread. `{message}`.

  The card is never an approval: nothing here writes or reads a card's
  `approval_state`.
  """
  @spec archive_ask_json(Scope.t(), Member.t(), term()) :: answer()
  def archive_ask_json(scope, %Member{user_id: user_id}, raw_thread) do
    with {:ok, thread} <- find_thread(scope, raw_thread),
         :ok <- acts(user_id),
         :ok <- still_open(thread),
         {:ok, _card, said} <-
           asked_archive(
             Archive.request(scope, thread.id, user_id, fn ->
               say(scope, thread.id, user_id, ArchiveRules.request_words())
             end)
           ) do
      said = Store.Messages.message(scope, said.id) || said
      Store.Reads.mark_read(scope, user_id, thread.id, said.id)
      announce_message(scope, thread, said, nil)
      Store.Broadcasts.announce(scope, :inbox)
      {:ok, ok([{"message", Wire.message_json(said, nil)}])}
    end
  end

  defp still_open(%{archived: true}), do: {:error, {:archive, :thread_archived}}
  defp still_open(_thread), do: :ok

  defp asked_archive({:ok, card, said}), do: {:ok, card, said}
  defp asked_archive({:error, {:live, card}}), do: {:error, {:archive, {:live, card.id, card.message_id}}}
  defp asked_archive({:error, :archived}), do: {:error, {:archive, :thread_archived}}
  defp asked_archive({:error, {:over_budget, _} = over}), do: {:error, over}

  @doc """
  `POST /threads/:id/archive-cards/:card_id/answer {answer, at}`: a
  person's tap on the thread's archive card. `archive` (Archive, Archive
  anyway, or Archive without a summary once no agent has answered for ten
  minutes) is for whoever may archive the thread (its maker and every
  owner); `keep` (Not yet, Keep open, Cancel) is theirs and the asker's;
  anyone else is told it is not there. `at` is the message the card stood
  on when the page drew it: a card the agent changed since is 409
  `changed`, so nobody archives on words they did not see. A closed card
  is 409 `closed` (a second tap, or another person's first).

  An archive closes the card, archives the thread and keeps its record in
  one transaction. The tap is a person's text message (the button's
  words), which the agent hears as a line of kind `archive_answer`.
  `{message, answer}`: the card's message and the tap's.
  """
  @spec archive_answer_json(Scope.t(), Member.t(), term(), term(), term(), integer()) :: answer()
  def archive_answer_json(scope, %Member{user_id: user_id, role: role}, raw_thread, raw_card, body, now_ms) do
    with {:ok, thread} <- find_thread(scope, raw_thread),
         {:ok, card_id} <- Commands.parse_id(raw_card),
         {:ok, card} <- found(Archive.get(scope, card_id)),
         true <- card.thread_id == thread.id || {:error, :not_found},
         :ok <- acts(user_id),
         {:ok, action} <- ArchiveRules.parse_answer(body),
         caller = {:person, user_id, Rules.may_manage?(user_id, role, thread.created_by)},
         # Asked once before anything is written (a stranger to the card
         # learns nothing more), and again on the row the write holds.
         {:ok, _effect} <- archive_decided(ArchiveRules.decide(ArchiveCard.from_row(card), action, caller, now_ms)) do
      at = body["at"]

      decide = fn held ->
        with {:ok, effect} <-
               archive_decided(ArchiveRules.decide(ArchiveCard.from_row(held), action, caller, now_ms)),
             true <- held.message_id == at || {:error, {:archive, :changed}},
             do: {:ok, effect, ArchiveRules.tap_words(ArchiveCard.state(held.state), action)}
      end

      case Archive.answer(scope, card.id, {user_id, role_name(role)}, decide, &say(scope, thread.id, user_id, &1)) do
        {:ok, closed, said, effect} ->
          said = Store.Messages.message(scope, said.id) || said
          Store.Reads.mark_read(scope, user_id, thread.id, said.id)
          announce_message(scope, thread, said, nil)
          announce_card(scope, thread.id, closed.message_id)
          with {:archive, _} <- effect, do: announce_archived(scope, thread)
          Store.Broadcasts.announce(scope, :inbox)
          on = Store.Messages.message(scope, closed.message_id)

          {:ok,
           ok([
             {"message", on && Wire.message_json(on, nil)},
             {"answer", Wire.message_json(said, nil)}
           ])}

        {:error, reason} ->
          {:error, reason}
      end
    end
  end

  defp archive_decided({:ok, effect}), do: {:ok, effect}
  defp archive_decided({:error, :not_found}), do: {:error, :not_found}
  defp archive_decided({:error, reason}) when reason in [:closed, :checking], do: {:error, {:archive, reason}}

  # What an archive says, by the bar's button or by a card's tap: out of
  # every list, the status gone, and the record to the open pages.
  defp announce_archived(scope, thread) do
    Store.Broadcasts.announce(scope, {:lobby, object([{"thread_id", thread.id}, {"kind", "archived"}])})

    if Facts.thread(thread).status? do
      cleared = object([{"thread_id", thread.id}, {"status", nil}, {"kind", "status"}])
      Store.Broadcasts.announce(scope, {:thread, thread.id, "status", cleared})
      Store.Broadcasts.announce(scope, {:lobby, cleared})
    end

    announce_record(scope, thread.id)
  end

  @doc """
  `POST /threads/:id/record {summary, questions, at}`: an archived thread's
  summary and questions rewritten by whoever may archive it (its maker,
  an owner; anyone else: not there). An empty summary is none. `at` is
  the `written.at_ms` of the record the page drew (null: none written):
  one written since is 409 `record_changed`, so of two people editing
  the second to save is told and shown the other's. 409 `not_archived`
  on an open thread. Said to every open page of the
  thread (`record`). `{record}`.
  """
  @spec record_json(Scope.t(), Member.t(), term(), term()) :: answer()
  def record_json(scope, %Member{user_id: user_id, role: role} = me, raw_thread, body) do
    with {:ok, thread} <- manage(scope, me, raw_thread),
         {:ok, edit} <- ArchiveRules.parse_edit(body),
         :ok <- edited(Archive.edit(scope, thread.id, edit, {user_id, role_name(role)})) do
      announce_record(scope, thread.id)
      # The lists that show archived threads draw its row from its record:
      # they are told as they are when a thread is archived (the lobby's
      # `archived`, which a page takes any number of times), and read again.
      announce_archived(scope, thread)
      {:ok, ok([{"record", Wire.record_json(Archive.record(scope, thread.id))}])}
    end
  end

  defp edited(:ok), do: :ok
  defp edited({:error, :not_archived}), do: {:error, {:archive, :not_archived}}
  defp edited({:error, :changed}), do: {:error, {:archive, :record_changed}}

  defp answered({:ok, form, said}), do: {:ok, form, said}
  defp answered({:error, :closed}), do: {:error, {:conflict, :answers_closed}}
  defp answered({:error, :not_found}), do: {:error, :not_found}
  defp answered({:error, {:over_budget, _} = over}), do: {:error, over}

  @doc """
  `POST /threads/:id/grids/:message_id/review {items, comment}`: a
  person's review of a mock grid (`Aveline.Chat.Reviews.Rules`): the
  cells they picked, a note on any, one comment. Any member, as posting a
  message is: it spends the account's minute and hour of posts and its
  day's budget, and is one text message of theirs in the grid's thread
  (its words a plain copy), so the thread's agent hears it with this
  person's role and id. It is never an approval. A message that is not a
  grid of this thread (another thread's, another workspace's, none) is
  not there. An archived thread takes it as it takes a message. A
  `draft_id` this person already sent a review from writes nothing: the
  same review again is answered with its message, any other is refused
  (409 `draft_sent`). `{message}`.
  """
  @spec review_grid_json(Scope.t(), Member.t(), term(), term(), term()) :: answer()
  def review_grid_json(scope, %Member{user_id: user_id}, raw_thread, raw_message, body) do
    with {:ok, thread} <- find_thread(scope, raw_thread),
         {:ok, message_id} <- Commands.parse_id(raw_message),
         target = Review.target(Store.Messages.message(scope, message_id)),
         {:ok, grid} <- ReviewRules.grid(target, thread.id),
         :ok <- allow(buckets(user_id)),
         {:ok, review} <- ReviewRules.check(body, message_id, grid) do
      draft = %{
        thread_id: thread.id,
        user_id: user_id,
        kind: "text",
        body: ReviewRules.words(review),
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: [],
        tags: []
      }

      post = fn -> Store.Messages.post_budgeted(scope, draft, &Rules.budget(&1, 0)) end

      # A draft sent before (a retry, a second tab): the very same review
      # is answered with the message that stands, and nothing is posted,
      # announced or spent again; anything else under that id is refused.
      case Reviews.sent(scope, user_id, review.draft_id) do
        nil ->
          case Reviews.record(scope, user_id, review, post) do
            {:ok, said} ->
              said = Store.Messages.message(scope, said.id) || said
              Store.Reads.mark_read(scope, user_id, thread.id, said.id)
              announce_message(scope, thread, said, nil)
              Store.Broadcasts.announce(scope, :inbox)
              {:ok, ok([{"message", Wire.message_json(said, nil)}])}

            {:error, :repeat} ->
              review_repeat(scope, thread.id, review, Reviews.sent(scope, user_id, review.draft_id))

            {:error, _} = refused ->
              refused
          end

        message_id ->
          review_repeat(scope, thread.id, review, message_id)
      end
    end
  end

  # The draft's id has a review already: the rules say whether this
  # request is that review (then its message is the answer) or another
  # (refused: nothing is dropped in silence).
  defp review_repeat(scope, thread_id, review, message_id) do
    said = message_id && Store.Messages.message(scope, message_id)

    with :ok <- ReviewRules.repeat(review, thread_id, said) do
      {:ok, ok([{"message", Wire.message_json(said, nil)}])}
    end
  end

  @doc """
  `POST /threads` (`thread` nil: a new thread, titled `title` or from the
  words) and `POST /threads/:id/messages`: `{message, thread}`. The words
  (may be empty with an image), up to four images (`files`: their bytes),
  by the session's account.

  A message that tags a member (`Aveline.Chat.Rules.tags/2`, against the
  members now) is an aside: stored with whom it tags, shown to people,
  and never the agent's (no inbox wake-up; the agent's reads leave it
  out). A new thread whose first message is an aside, given no title, is
  titled `Aveline.Chat.Rules.aside_title/0`, never from its words. A new
  thread is owned by the agent the starter's routing choice names
  (`Aveline.Agents.Builders.route_for/3`: their builder, or the deployer).
  """
  @spec post_json(Scope.t(), Member.t(), term(), String.t(), String.t() | nil, String.t() | nil, [binary()], integer()) ::
          answer()
  def post_json(scope, %Member{user_id: user_id, role: role}, thread, text, title, client_ref, files, now_ms) do
    with {:ok, existing} <- existing_thread(scope, thread),
         # The cheap refusals first: the minute's and hour's posts are spent
         # before any image is looked at.
         :ok <- allow(buckets(user_id)),
         {:ok, uploads} <- Uploads.check_images(files, :person),
         {:ok, text} <- Rules.check_text(text, uploads != []),
         bytes = Uploads.bytes(uploads),
         # A first look, so a refused post makes no empty thread; the real
         # check is the write's own, under the account's lock.
         :ok <- Rules.budget(Store.Messages.usage(scope, user_id), bytes),
         new = Commands.decide_post(text, uploads, title, Store.role_holders(scope)),
         # The images go where the instance keeps them (the bucket, first:
         # a failed put refuses the post before any row is written).
         {:ok, thread, message} <-
           Aveline.Files.keep(Aveline.Settings.files(), scope, new.uploads, fn uploads ->
             # A new thread is owned by the agent the person's routing choice
             # names (their builder, or the deployer): docs/agents.md, "Routing".
             thread =
               existing ||
                 Store.Threads.create_thread(
                   scope,
                   new.title,
                   user_id,
                   new.named?,
                   Aveline.Agents.Builders.route_for(scope, user_id, now_ms)
                 )

             draft = %{
               thread_id: thread.id,
               user_id: user_id,
               kind: "text",
               body: new.text,
               replies: [],
               card: nil,
               answer_of: nil,
               uploads: uploads,
               tags: new.tags
             }

             with {:ok, message} <- Store.Messages.post_budgeted(scope, draft, &Rules.budget(&1, bytes)),
                  do: {:ok, thread, message}
           end) do
      client_ref = Commands.clean_client_ref(client_ref)
      Store.Reads.mark_read(scope, user_id, thread.id, message.id)
      announce_message(scope, thread, message, client_ref)
      # An aside never wakes the agent: it is not the agent's to read.
      if not new.aside?, do: Store.Broadcasts.announce(scope, :inbox)
      thread = Store.Threads.thread(scope, thread.id) || thread

      {:ok,
       ok([
         {"message", Wire.message_json(message, client_ref)},
         {"thread", Wire.thread_json(thread, 0, now_ms, starter: may_move?(user_id, role, thread))}
       ])}
    end
  end

  defp existing_thread(_scope, nil), do: {:ok, nil}
  defp existing_thread(scope, raw), do: find_thread(scope, raw)

  @doc "The files' sizes on disk, before a byte is read (the controller asks it): a person's four."
  @spec sizes([non_neg_integer()]) :: :ok | {:error, Refusal.t()}
  def sizes(sizes), do: Uploads.check_sizes(sizes, :person)

  @doc """
  A new message, said on its thread's channel and on every member's lobby
  of this workspace (`{thread_id, title, message_id, at_ms, kind,
  author_id, tagged, preview}`: enough for a list to count it unread and
  order itself; `tagged`, the ids an aside tags, for whose bell it rings).
  """
  @spec announce_message(Scope.t(), map(), map(), String.t() | nil) :: :ok
  def announce_message(scope, thread, message, client_ref) do
    Store.Broadcasts.announce(scope, {:thread, thread.id, "message", Wire.message_json(message, client_ref)})

    preview =
      case Wire.preview_of(message) do
        nil -> nil
        p -> Wire.preview_json(p)
      end

    Store.Broadcasts.announce(
      scope,
      {:lobby,
       object([
         {"thread_id", thread.id},
         {"title", thread.title},
         {"message_id", message.id},
         {"at_ms", message.inserted_ms},
         {"kind", message.kind},
         {"author_id", author_id(message.author)},
         {"tagged", message |> Map.get(:tags, []) |> Enum.map(& &1.user_id)},
         {"preview", preview}
       ])}
    )
  end

  defp author_id(:agent), do: nil
  defp author_id(%{user_id: id}), do: id

  # ---------- Acts ----------

  @doc "`POST /threads/:id/title {title}`: `{thread}`. `body` is the decoded JSON body."
  @spec rename_json(Scope.t(), Member.t(), term(), term(), integer()) :: answer()
  def rename_json(scope, me, raw_id, body, now_ms) do
    with {:ok, thread} <- manage(scope, me, raw_id),
         {:ok, title} <- Commands.parse_title(body),
         :ok <- renamed(Store.Threads.rename_thread(scope, thread.id, title)) do
      thread = %{thread | title: title}
      Store.Broadcasts.announce(scope, {:thread, thread.id, "thread", Wire.thread_json(thread, 0, now_ms)})

      Store.Broadcasts.announce(
        scope,
        {:lobby, object([{"thread_id", thread.id}, {"title", title}, {"kind", "thread"}])}
      )

      {:ok, ok([{"thread", Wire.thread_json(thread, 0, now_ms)}])}
    end
  end

  defp renamed(:ok), do: :ok
  defp renamed(:fixed), do: {:error, {:invalid, :title, :fixed}}

  @doc """
  `POST /threads/:id/pin` and `/unpin` (`pin?`): the reader's own pin on a
  thread, on or off, idempotent. Said only to the reader's own lobby
  channels (`pinned`). `{thread_id, pinned}`.
  """
  @spec pin_json(Scope.t(), Member.t(), term(), boolean()) :: answer()
  def pin_json(scope, %Member{user_id: user_id}, raw_id, pin?) do
    with :ok <- acts(user_id),
         {:ok, thread} <- find_thread(scope, raw_id) do
      Store.Threads.set_pin(scope, user_id, thread.id, pin?)
      payload = [{"thread_id", thread.id}, {"pinned", pin?}]
      Store.Broadcasts.announce(scope, {:reader, user_id, "pinned", object(payload)})
      {:ok, ok(payload)}
    end
  end

  @doc "`POST /threads/:id/archive`: out of the list for everyone (its address still opens it)."
  @spec archive_json(Scope.t(), Member.t(), term()) :: answer()
  def archive_json(scope, %Member{user_id: user_id} = me, raw_id) do
    with {:ok, thread} <- manage(scope, me, raw_id) do
      Store.Threads.archive_thread(scope, thread.id)

      # An archived thread is no work in hand: its status goes, said as the
      # agent's `idle` is.
      if Facts.thread(thread).status?, do: Store.Threads.set_status(scope, thread.id, nil)

      # Its archive card, if one waits, closes with it (nobody's tap; no
      # record is written: this button keeps none). The agent that wrote
      # or owes the card is told, by a message of the archiver's that it
      # hears as `archive_answer` (outcome `archived_from_bar`). A thread
      # with no live card says nothing, as before.
      case Archive.close_live(scope, thread.id, fn -> say(scope, thread.id, user_id, ArchiveRules.bar_words()) end) do
        nil ->
          :ok

        {card, said} ->
          if said do
            said = Store.Messages.message(scope, said.id) || said
            Store.Reads.mark_read(scope, user_id, thread.id, said.id)
            announce_message(scope, thread, said, nil)
            Store.Broadcasts.announce(scope, :inbox)
          end

          announce_card(scope, thread.id, card.message_id)
      end

      announce_archived(scope, thread)
      {:ok, ok([])}
    end
  end

  @doc "`POST /threads/:id/unarchive`: back into everyone's list. `{thread}`."
  @spec unarchive_json(Scope.t(), Member.t(), term(), integer()) :: answer()
  def unarchive_json(scope, me, raw_id, now_ms) do
    with {:ok, thread} <- manage(scope, me, raw_id) do
      Store.Threads.unarchive_thread(scope, thread.id)
      # Its record stays (the summary and the questions); who archived it
      # goes, as it is not archived.
      Archive.unarchived(scope, thread.id)
      Store.Broadcasts.announce(scope, {:lobby, object([{"thread_id", thread.id}, {"kind", "unarchived"}])})
      announce_record(scope, thread.id)
      {:ok, ok([{"thread", Wire.thread_json(%{thread | archived: false}, 0, now_ms)}])}
    end
  end

  @doc "`POST /threads/:id/read {message_id}`: the reader's mark moves forward (never back)."
  @spec read_json(Scope.t(), Member.t(), term(), term()) :: answer()
  def read_json(scope, %Member{user_id: user_id}, raw_id, body) do
    with :ok <- acts(user_id),
         {:ok, thread} <- find_thread(scope, raw_id),
         {:ok, message_id} <- Commands.parse_read(body) do
      case Commands.decide_read(Facts.thread(thread), message_id) do
        :mark ->
          Store.Reads.mark_read(scope, user_id, thread.id, message_id)
          tell_read(scope, user_id, [thread.id])

        :skip ->
          :ok
      end

      {:ok, ok([])}
    end
  end

  @doc """
  `POST /messages/:id/answer {answer}`: an owner (any of them) answers a
  pending card, `approve` or `decline`, once (`Aveline.Cards.Rules`). A
  member is answered 404, as is a card that is not this workspace's; a
  card already answered is 409, and a card the agent withdrew is 409
  "That card was withdrawn.". The answer is stored with the answering
  owner's account, their role at that moment and the moment, and written
  as a row of its own (`answer`) so the agent's inbox reads it. `{card}`.
  """
  @spec answer_json(Scope.t(), Member.t(), term(), term()) :: answer()
  def answer_json(scope, %Member{user_id: user_id, role: role}, raw_id, body) do
    with :ok <- CardCommands.owner_only(role),
         :ok <- acts(user_id),
         {:ok, card_message} <- find_message(scope, raw_id),
         {:ok, card} <- CardCommands.card(Facts.message(card_message)),
         {:ok, answer} <- CardCommands.parse_answer(body),
         {:ok, {:answer, state, _role}} <- CardCommands.decide(card, {:answer, answer.action}, {:person, role}),
         :ok <- write_answer(scope, card_message.id, Atom.to_string(state), user_id) do
      id = card_message.id

      answer_row =
        Store.Messages.post(scope, %{
          thread_id: card_message.thread_id,
          user_id: user_id,
          kind: "answer",
          body: answer.words,
          replies: [],
          card: nil,
          answer_of: id,
          uploads: []
        })

      Store.Reads.mark_read(scope, user_id, card_message.thread_id, answer_row.id)
      answered = Store.Messages.message(scope, id) || card_message
      Store.Broadcasts.announce(scope, {:thread, card_message.thread_id, "card", Wire.message_json(answered, nil)})

      case Store.Threads.thread(scope, card_message.thread_id) do
        nil -> :ok
        thread -> announce_message(scope, thread, answer_row, nil)
      end

      Store.Broadcasts.announce(scope, :inbox)
      {:ok, ok([{"card", Wire.message_json(answered, nil)}])}
    end
  end

  # The write is guarded (`WHERE approval_state = 'pending'`); one that lost
  # a race reads the card again to say why.
  defp write_answer(scope, id, state, user_id) do
    if Store.Cards.answer(scope, id, state, user_id) do
      :ok
    else
      now = Store.Messages.message(scope, id)
      {:error, CardCommands.lost_answer(now && Facts.message(now))}
    end
  end

  @doc """
  `POST /messages/:id/react {reaction}`: the reader's reaction of that kind
  on the message, on, or off when it is already there. Any member, on a
  text or a card of this workspace; any other message is 404; a kind
  outside `Aveline.Chat.Rules.reactions/0` is 422. Nothing reaches the
  agent. `{message_id, reactions}`.
  """
  @spec react_json(Scope.t(), Member.t(), term(), term()) :: answer()
  def react_json(scope, %Member{user_id: user_id}, raw_id, body) do
    with :ok <- acts(user_id),
         {:ok, message} <- find_message(scope, raw_id),
         fact = Facts.message(message),
         {:ok, reaction} <- Commands.parse_reaction(fact, body) do
      id = message.id
      Store.Reactions.toggle_reaction(scope, id, user_id, reaction)
      now = Store.Messages.message(scope, id) || message
      reactions = Wire.reactions_json(Map.get(now, :reactions, []))
      payload = [{"message_id", id}, {"reactions", reactions}]
      Store.Broadcasts.announce(scope, {:thread, message.thread_id, "reactions", object(payload)})

      # The author's bell asks its count again, wherever they are.
      case Commands.reaction_note(fact, user_id) do
        {:note, author} ->
          Store.Broadcasts.announce(scope, {:reader, author, "note", object([{"thread_ids", [message.thread_id]}])})

        :none ->
          :ok
      end

      {:ok, ok(payload)}
    end
  end

  # ---------- The bell ----------

  @doc "Entries a page of the bell holds."
  @spec bell_page_size() :: pos_integer()
  def bell_page_size, do: 20

  @doc """
  `GET /bell?before=`: the bell's entries for the reader in this
  workspace, newest first, twenty a page, each older than `before` (epoch
  ms; none: the newest, and every unread agent event with them), and how
  many things have news: `{unread, items, more}`. A `before` that is not a bounded whole number names nothing.
  """
  @spec bell_json(Scope.t(), Member.t(), String.t() | nil) :: answer()
  def bell_json(scope, %Member{user_id: user_id}, before) do
    {items, more?} =
      case Commands.bell_before(before) do
        {:ok, ms} ->
          threads =
            scope
            |> Store.Bell.bell_notes(user_id, BellRules.clamp_ms(ms), bell_page_size() + 1)
            |> Enum.map(&BellRules.note(&1, Scope.page_base(scope)))

          # Builders added, asked for, answered and removed ring it too.
          agents =
            Aveline.Agents.MyAgentDoors.bell_items(scope, user_id, BellRules.clamp_ms(ms), bell_page_size() + 1)

          BellPage.of(threads, agents, bell_page_size(), ms == 0)

        :error ->
          {[], false}
      end

    {:ok,
     ok([
       {"unread", bell_unread(scope, user_id)},
       {"items", Enum.map(items, &bell_item_json/1)},
       {"more", more?}
     ])}
  end

  defp bell_item_json(note) do
    object([
      {"kind", note.kind},
      {"subject", note.subject},
      {"note", note.note},
      {"by", (by = Map.get(note, :by)) && object([{"id", by.id}, {"name", by.name}])},
      {"line", note.line},
      {"excerpt", note.excerpt},
      {"sub", note.sub},
      {"path", note.path},
      {"latest_ms", note.latest_ms},
      {"unread", note.unread},
      {"card", note.card}
    ])
  end

  @doc """
  `POST /bell/read {items: [{subject, at_ms}]}`: each thread read up to
  its `at_ms`. At most fifty; one act. The reader's other tabs hear `read`
  on the lobby. `{unread}`.
  """
  @spec bell_read_json(Scope.t(), Member.t(), term()) :: answer()
  def bell_read_json(scope, %Member{user_id: user_id}, body) do
    with :ok <- acts(user_id),
         {:ok, %Commands.BellRead{threads: threads, agent_event: event}} <- Commands.parse_bell_read(body) do
      if event, do: Aveline.Agents.Builders.mark(scope, user_id, event)
      Enum.each(threads, fn {id, at_ms} -> Store.Bell.bell_mark(scope, user_id, id, BellRules.clamp_ms(at_ms)) end)

      ids = threads |> Enum.map(&elem(&1, 0)) |> Enum.uniq()
      if event || ids != [], do: tell_read(scope, user_id, ids)

      {:ok, ok([{"unread", bell_unread(scope, user_id)}])}
    end
  end

  @doc """
  The bell's count for a member here: the threads with news and the unread
  agent events. The one definition: the bell says it, and the switcher of
  another workspace (`Aveline.Chat.News`).
  """
  @spec bell_unread(Scope.t(), String.t()) :: non_neg_integer()
  def bell_unread(scope, user_id),
    do: Store.Bell.bell_unread(scope, user_id) + Aveline.Agents.Builders.bell_unread(scope, user_id)

  # The reader's own lobby channels (every tab, every machine) hear that
  # these threads were read, so each bell asks its count again.
  defp tell_read(scope, user_id, thread_ids),
    do: Store.Broadcasts.announce(scope, {:reader, user_id, "read", object([{"thread_ids", thread_ids}])})

  # ---------- Files and uploads ----------

  @doc "`GET /files/:id`: an image of this workspace. `{:ok, stored}` with its bytes."
  @spec file(Scope.t(), Member.t(), term()) :: {:ok, map()} | {:error, Refusal.t()}
  def file(scope, %Member{user_id: user_id}, raw_id) do
    with {:ok, id} <- Commands.parse_id(raw_id),
         # Each answer is up to 6 MB read into memory: a minute's worth per
         # account.
         :ok <- allow([{"chat_file:" <> user_id <> ":minute", files_per_minute(), 60}]),
         {:ok, stored} <- found(Store.Files.image(scope, id)),
         do: {:ok, Aveline.Files.load(Aveline.Settings.files(), stored)}
  end

  @doc """
  Before an upload's body is read: one of the member's minute's uploads,
  so a flood of large bodies is refused before it costs memory.
  """
  @spec upload_admit(Member.t()) :: {:ok, String.t()} | {:error, Refusal.t()}
  def upload_admit(%Member{user_id: user_id}) do
    with :ok <- allow([{"chat_upload:" <> user_id <> ":minute", uploads_per_minute(), 60}]), do: {:ok, user_id}
  end

  @doc "Distinct threads' titles, read once each (the agent's lines name them)."
  @spec titles(Scope.t(), [map()]) :: %{integer() => String.t()}
  def titles(scope, messages) do
    messages
    |> Enum.map(& &1.thread_id)
    |> Enum.uniq()
    |> Enum.flat_map(fn id ->
      case Store.Threads.thread(scope, id) do
        nil -> []
        t -> [{id, t.title}]
      end
    end)
    |> Map.new()
  end
end
