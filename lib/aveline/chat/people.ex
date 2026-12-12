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

  Each function answers `{:ok, json_text}` (or `{:ok, data}` where noted)
  or `{:error, error}` (`Aveline.Chat.Json`).
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1, invalid: 1]

  alias Aveline.Cards.Rules, as: Cards
  alias Aveline.Chat.Bell.Rules, as: BellRules
  alias Aveline.Chat.Forms.Rules, as: FormRules
  alias Aveline.Chat.Forms.Store, as: Forms
  alias Aveline.Chat.{Image, Json, Limiter, Member, Rules, Scope, Store, Text, Wire}

  @type answer :: Json.answer()

  @doc "Messages a page of a thread holds."
  @spec page_size() :: pos_integer()
  def page_size, do: 50
  @spec per_minute() :: pos_integer()
  def per_minute, do: 30
  @spec per_hour() :: pos_integer()
  def per_hour, do: 600
  @spec limited_message() :: String.t()
  def limited_message, do: "That's a lot at once. Try again in a minute."
  @spec too_many_images_message() :: String.t()
  def too_many_images_message, do: "Up to 4 images."
  @spec too_many_agent_images_message() :: String.t()
  def too_many_agent_images_message, do: "Up to 10 images."
  @spec big_image_message() :: String.t()
  def big_image_message, do: "Each image is 6 MB at most."
  @spec heavy_message_message() :: String.t()
  def heavy_message_message, do: "The images on one message are 24 MB at most."
  @spec not_an_image_message() :: String.t()
  def not_an_image_message, do: "PNG, JPEG, WebP or GIF only."
  @spec answered_message() :: String.t()
  def answered_message, do: "Already answered."
  @doc "Threads a page of the list holds."
  @spec list_page_size() :: pos_integer()
  def list_page_size, do: 30
  @doc "What one account may do a minute besides posting: rename, archive, mark read, answer."
  @spec acts_per_minute() :: pos_integer()
  def acts_per_minute, do: 120
  @doc "Uploads (multipart posts) one account may start a minute."
  @spec uploads_per_minute() :: pos_integer()
  def uploads_per_minute, do: 20
  @spec busy_message() :: String.t()
  def busy_message, do: "One upload at a time. Try again in a moment."
  @doc "Images one account may fetch a minute."
  @spec files_per_minute() :: pos_integer()
  def files_per_minute, do: 120

  defp enter(%Member{user_id: user_id, role: role}), do: {:ok, {user_id, role}}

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

  @doc """
  A page cursor on the wire: `<order_us>_<id>` (the agent's), or
  `<pinned 0|1>_<order_us>_<id>` (a person's, whose pins lead).
  """
  @spec cursor_to_string(tuple()) :: String.t()
  def cursor_to_string({us, id}), do: "#{us}_#{id}"
  def cursor_to_string({p, us, id}), do: "#{p}_#{us}_#{id}"

  @doc "A cursor from the wire; anything else is the first page (nil)."
  @spec parse_cursor(term()) :: tuple() | nil
  def parse_cursor(raw) when is_binary(raw) do
    case Text.split(raw, "_") do
      [us, id] ->
        with {:ok, us} <- Rules.parse_bounded(us),
             {:ok, id} when id > 0 <- Rules.parse_bounded(id) do
          {us, id}
        else
          _ -> nil
        end

      [p, us, id] when p in ["0", "1"] ->
        with {:ok, us} <- Rules.parse_bounded(us),
             {:ok, id} when id > 0 <- Rules.parse_bounded(id) do
          {String.to_integer(p), us, id}
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end

  def parse_cursor(_), do: nil

  defp more_json(nil), do: nil
  defp more_json(cursor), do: cursor_to_string(cursor)

  @doc """
  `GET /?before=`: `{role, me, shortcuts, threads, more, people, skills,
  workspace}`, a page of the list; `more` is the next page's cursor or
  null; `people` the members a message may tag (`[{id, name}]`). Every
  owner's first page leads with the threads whose card waits for an owner
  (`needs_you`). `workspace` (`{id, slug, name, role}`) is v2's: the
  workspace overview.
  """
  @spec threads_json(Scope.t(), Member.t(), map(), String.t() | nil, integer()) :: answer()
  def threads_json(scope, me, workspace, before, now_ms) do
    with {:ok, {user_id, role}} <- enter(me) do
      owner? = role == :owner
      {shown, next} = list_page(scope, user_id, owner?, parse_cursor(before))

      {:ok,
       ok([
         {"role", role_name(role)},
         {"me", user_id},
         {"shortcuts", shortcuts_json(role)},
         {"threads", listed(shown, now_ms, owner?)},
         {"more", more_json(next)},
         {"people", people_json(scope)},
         skills_count(),
         {"workspace", workspace}
       ])}
    end
  end

  @doc """
  `GET /?archived=1&before=`: the same shape, of the archived threads only,
  newest activity first.
  """
  @spec archived_json(Scope.t(), Member.t(), map(), String.t() | nil, integer()) :: answer()
  def archived_json(scope, me, workspace, before, now_ms) do
    with {:ok, {user_id, role}} <- enter(me) do
      owner? = role == :owner
      page = Store.Threads.threads(scope, user_id, parse_cursor(before), list_page_size() + 1, archived: true)
      more? = length(page) > list_page_size()
      page = Enum.take(page, list_page_size())

      {:ok,
       ok([
         {"role", role_name(role)},
         {"me", user_id},
         {"shortcuts", shortcuts_json(role)},
         {"archived", true},
         {"threads", listed(page, now_ms, owner?)},
         {"more", more_json(next_cursor(more?, page))},
         {"people", people_json(scope)},
         skills_count(),
         {"workspace", workspace}
       ])}
    end
  end

  @doc """
  `GET /?archived=all&before=`: the open threads and the archived ones
  together in one keyset page, the owners' pins first on the first page.
  """
  @spec all_json(Scope.t(), Member.t(), map(), String.t() | nil, integer()) :: answer()
  def all_json(scope, me, workspace, before, now_ms) do
    with {:ok, {user_id, role}} <- enter(me) do
      owner? = role == :owner

      {shown, next} =
        pinned_page(
          scope,
          user_id,
          owner?,
          parse_cursor(before),
          fn r, b, l -> Store.Threads.threads(scope, r, b, l, archived: :all) end,
          true
        )

      {:ok,
       ok([
         {"role", role_name(role)},
         {"me", user_id},
         {"shortcuts", shortcuts_json(role)},
         {"archived", "all"},
         {"threads", listed(shown, now_ms, owner?)},
         {"more", more_json(next)},
         {"people", people_json(scope)},
         skills_count(),
         {"workspace", workspace}
       ])}
    end
  end

  defp parse_id(raw) do
    case Rules.parse_bounded(raw) do
      {:ok, id} when id > 0 -> {:ok, id}
      _ -> {:error, Rules.not_found()}
    end
  end

  defp find_thread(scope, raw) do
    with {:ok, id} <- parse_id(raw) do
      case Store.Threads.thread(scope, id) do
        nil -> {:error, Rules.not_found()}
        thread -> {:ok, thread}
      end
    end
  end

  @doc """
  `GET /threads/:id?before=`: `{role, me, thread, shortcuts, messages,
  doc_events, more, people, reactions, pinned}`, the newest page (or the
  page before message `before`), oldest first, with the quiet doc lines
  its span covers.
  """
  @spec thread_json(Scope.t(), Member.t(), term(), String.t() | nil, integer()) :: answer()
  def thread_json(scope, me, raw_id, before, now_ms) do
    with {:ok, {user_id, role}} <- enter(me),
         {:ok, thread} <- find_thread(scope, raw_id) do
      before =
        case before && Rules.parse_bounded(before) do
          {:ok, n} -> n
          _ -> 0
        end

      page = Store.Messages.messages(scope, thread.id, before, page_size() + 1)
      more? = length(page) > page_size()
      page = if more?, do: Enum.drop(page, 1), else: page

      # The quiet doc lines the page's span covers: those after its first
      # message (from the thread's start when it has no older page) and
      # before the next page's first (to the end on the newest page).
      events =
        Aveline.Docs.Links.events(
          scope,
          thread.id,
          if(more? and page != [], do: hd(page).id, else: 0),
          if(before > 0, do: before, else: nil)
        )

      {:ok,
       ok([
         {"role", role_name(role)},
         {"me", user_id},
         {"thread", Wire.thread_json(thread, 0, now_ms, starter: may_move?(user_id, role, thread))},
         {"shortcuts", shortcuts_json(role)},
         {"messages", Enum.map(page, &Wire.message_json(&1, nil))},
         {"doc_events", Enum.map(events, &Wire.doc_event_json/1)},
         {"more", more?},
         {"people", people_json(scope)},
         {"reactions", Wire.reaction_kinds_json()},
         {"pinned", Store.Threads.pinned?(scope, user_id, thread.id)}
       ])}
    end
  end

  @doc "Whether the reader may move this thread between agents: its starter, or an owner."
  @spec may_move?(String.t(), Aveline.Workspaces.Rules.role(), map()) :: boolean()
  def may_move?(user_id, role, thread),
    do: role == :owner or (thread.created_by != nil and thread.created_by == user_id)

  # Skills come later (the brief's decision 6): none to show.
  defp skills_count, do: {"skills", 0}

  defp listed(rows, now_ms, owner?), do: Enum.map(rows, &Wire.listed_json(&1, now_ms, owner?))

  defp people_json(scope) do
    Enum.map(Store.role_holders(scope), fn {id, name} -> object([{"id", id}, {"name", name}]) end)
  end

  @doc "The composer's chips for a role: `[{label, action}]`, `action` `send` or `attach`."
  @spec shortcuts_json(Aveline.Workspaces.Rules.role()) :: [Jason.OrderedObject.t()]
  def shortcuts_json(role) do
    Enum.map(Rules.shortcuts(role), fn
      {:send, words} -> object([{"label", words}, {"action", "send"}])
      {:attach, label} -> object([{"label", label}, {"action", "attach"}])
    end)
  end

  # ---------- Images ----------

  @doc """
  The files' sizes, before a byte of them is read: at most four, each at
  most 6 MB, 24 MB together.
  """
  @spec check_sizes([non_neg_integer()]) :: :ok | {:error, String.t()}
  def check_sizes(sizes), do: check_sizes_up_to(sizes, Rules.max_images(), too_many_images_message())

  @doc "`check_sizes/1` with another count (the agent's ten) and its sentence; every byte cap the same."
  @spec check_sizes_up_to([non_neg_integer()], pos_integer(), String.t()) :: :ok | {:error, String.t()}
  def check_sizes_up_to(sizes, most, too_many) do
    cond do
      length(sizes) > most -> {:error, too_many}
      Enum.any?(sizes, &(&1 > Rules.max_image_bytes())) -> {:error, big_image_message()}
      Enum.sum(sizes) > Rules.max_message_image_bytes() -> {:error, heavy_message_message()}
      true -> :ok
    end
  end

  @doc "`check_sizes/1` for the controller, as the API's error."
  @spec sizes_json([non_neg_integer()]) :: :ok | {:error, Json.error()}
  def sizes_json(sizes) do
    case check_sizes(sizes) do
      :ok -> :ok
      {:error, sentence} -> {:error, invalid(sentence)}
    end
  end

  @doc """
  Check every file: at most four, each at most 6 MB (24 MB together), each
  a PNG, JPEG, WebP or GIF by its bytes. Refused whole.
  """
  @spec check_images([binary()]) :: {:ok, [map()]} | {:error, String.t()}
  def check_images(files), do: check_images_up_to(files, Rules.max_images(), too_many_images_message())

  @doc "`check_images/1` with another count (the agent's ten) and its sentence."
  @spec check_images_up_to([binary()], pos_integer(), String.t()) :: {:ok, [map()]} | {:error, String.t()}
  def check_images_up_to(files, most, too_many) do
    with :ok <- check_sizes_up_to(Enum.map(files, &byte_size/1), most, too_many) do
      Enum.reduce_while(files, {:ok, []}, fn bytes, {:ok, acc} ->
        case Image.sniff(bytes) do
          {:ok, s} -> {:cont, {:ok, [Map.put(s, :bytes, bytes) | acc]}}
          :error -> {:halt, {:error, not_an_image_message()}}
        end
      end)
      |> case do
        {:ok, uploads} -> {:ok, Enum.reverse(uploads)}
        error -> error
      end
    end
  end

  @doc "The bytes a message's images take."
  @spec upload_bytes([map()]) :: non_neg_integer()
  def upload_bytes(uploads), do: Enum.reduce(uploads, 0, &(&2 + byte_size(&1.bytes)))

  # ---------- Budgets ----------

  @doc "The account's minute and hour of posts."
  @spec buckets(String.t()) :: [{String.t(), pos_integer(), pos_integer()}]
  def buckets(user_id) do
    [
      {"chat:" <> user_id <> ":minute", per_minute(), 60},
      {"chat:" <> user_id <> ":hour", per_hour(), 3600}
    ]
  end

  @doc "A refusal from the limiter as the API's error."
  @spec limited({:refused, String.t(), integer()}) :: Json.error()
  def limited({:refused, _key, retry_after_s}),
    do: {:limited, "rate_limited", limited_message(), max(retry_after_s, 1)}

  defp allow(buckets) do
    case Limiter.allow(buckets) do
      :ok -> :ok
      refused -> {:error, limited(refused)}
    end
  end

  @doc "Spend one of the account's minute of acts (`:ok`, or the 429 to answer)."
  @spec acting(String.t()) :: :ok | {:error, Json.error()}
  def acting(user_id), do: allow([{"chat_act:" <> user_id <> ":minute", acts_per_minute(), 60}])

  @doc "A day's or the store's budget spent: the sentence, an hour to wait."
  @spec over_budget(String.t()) :: Json.error()
  def over_budget(sentence), do: {:limited, "workshop_budget", sentence, 3600}

  # Rename and archive: the thread's maker or an owner; anyone else is
  # told it is not there.
  defp manage(scope, me, raw_id) do
    with {:ok, {user_id, role}} <- enter(me),
         :ok <- acting(user_id),
         {:ok, thread} <- find_thread(scope, raw_id) do
      if Rules.may_manage?(user_id, role, thread.created_by),
        do: {:ok, thread},
        else: {:error, Rules.not_found()}
    end
  end

  @doc """
  The optimistic id a client sends with a message, echoed on its copy: a
  ref (`Aveline.Chat.Rules.check_ref/1`) of at most 40 bytes, else nil.
  """
  @spec clean_client_ref(term()) :: String.t() | nil
  def clean_client_ref(ref) when is_binary(ref) do
    case Rules.check_ref(ref) do
      {:ok, r} when r != "" and byte_size(r) <= 40 -> r
      _ -> nil
    end
  end

  def clean_client_ref(_), do: nil

  # ---------- Posting ----------

  @doc """
  `POST /threads/:id/forms/:form_id/answer {answers}`: a person's answers
  to an agent's open form, once a form: any member, one act of their
  minute; a person's text message carries them (its words a summary), so
  the agent's `wait` hears them with this person's role and id. 409
  `closed` once answered or withdrawn. `{message, answer}`.
  """
  @spec answer_form_json(Scope.t(), Member.t(), term(), term(), term()) :: answer()
  def answer_form_json(scope, me, raw_thread, raw_form, body) do
    with {:ok, {user_id, _role}} <- enter(me),
         {:ok, thread} <- find_thread(scope, raw_thread),
         {:ok, form_id} <- parse_id(raw_form),
         %{} = form <- Forms.get(scope, form_id) || {:error, Rules.not_found()},
         true <- form.thread_id == thread.id || {:error, Rules.not_found()},
         :ok <- acting(user_id),
         {:ok, answers} <- validated(FormRules.check_answers(form, answers_field(body))) do
      draft = %{
        thread_id: thread.id,
        user_id: user_id,
        kind: "text",
        body: FormRules.answer_words(form, answers),
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: [],
        tags: []
      }

      post = fn -> Store.Messages.post_budgeted(scope, draft, &Rules.budget(&1, 0)) end

      case Forms.record_answer(scope, form.id, answers, post) do
        {:ok, _form, said} ->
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

        {:error, :closed} ->
          {:error, {:conflict, "closed", "These questions are answered or withdrawn already."}}

        {:error, :not_found} ->
          {:error, Rules.not_found()}

        {:error, sentence} when is_binary(sentence) ->
          {:error, over_budget(sentence)}
      end
    end
  end

  defp answers_field(%{} = body), do: body["answers"]
  defp answers_field(_), do: nil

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
  def post_json(scope, me, thread, text, title, client_ref, files, now_ms) do
    with {:ok, {user_id, role}} <- enter(me),
         {:ok, existing} <- existing_thread(scope, thread),
         # The cheap refusals first: the minute's and hour's posts are spent
         # before any image is looked at.
         :ok <- allow(buckets(user_id)),
         :ok <- validated(check_sizes(Enum.map(files, &byte_size/1))),
         {:ok, uploads} <- validated(check_images(files)),
         {:ok, text} <- validated(Rules.check_text(text, uploads != [])),
         bytes = upload_bytes(uploads),
         # A first look, so a refused post makes no empty thread; the real
         # check is the write's own, under the account's lock.
         :ok <- budgeted(Rules.budget(Store.Messages.usage(scope, user_id), bytes)) do
      tags = Rules.tags(text, Store.role_holders(scope))
      aside? = tags != []

      # A title the person typed names the thread (the agent will not
      # rename it); one made from the words is a default.
      named = title && Rules.check_title(title)
      title_for = named || if(aside?, do: Rules.aside_title(), else: Rules.title_from(text))

      # A new thread is owned by the agent the person's routing choice
      # names (their builder, or the deployer): docs/agents.md, "Routing".
      thread =
        existing ||
          Store.Threads.create_thread(
            scope,
            title_for,
            user_id,
            named != nil,
            Aveline.Agents.Builders.route_for(scope, user_id, now_ms)
          )

      draft = %{
        thread_id: thread.id,
        user_id: user_id,
        kind: "text",
        body: text,
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: uploads,
        tags: tags
      }

      case Store.Messages.post_budgeted(scope, draft, &Rules.budget(&1, bytes)) do
        {:ok, message} ->
          client_ref = clean_client_ref(client_ref)
          Store.Reads.mark_read(scope, user_id, thread.id, message.id)
          announce_message(scope, thread, message, client_ref)
          # An aside never wakes the agent: it is not the agent's to read.
          if not aside?, do: Store.Broadcasts.announce(scope, :inbox)
          thread = Store.Threads.thread(scope, thread.id) || thread

          {:ok,
           ok([
             {"message", Wire.message_json(message, client_ref)},
             {"thread", Wire.thread_json(thread, 0, now_ms, starter: may_move?(user_id, role, thread))}
           ])}

        {:error, sentence} ->
          {:error, over_budget(sentence)}
      end
    end
  end

  defp existing_thread(_scope, nil), do: {:ok, nil}
  defp existing_thread(scope, raw), do: find_thread(scope, raw)

  defp validated(:ok), do: :ok
  defp validated({:ok, value}), do: {:ok, value}
  defp validated({:error, sentence}), do: {:error, invalid(sentence)}

  defp budgeted(:ok), do: :ok
  defp budgeted({:error, sentence}), do: {:error, over_budget(sentence)}

  @doc """
  A new message, said on its thread's channel and on every member's lobby
  of this workspace (`{thread_id, title, message_id, at_ms, kind,
  author_id, preview}`: enough for a list to count it unread and order
  itself).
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
         {:ok, title} <- field(body, "title", &is_binary/1),
         title when is_binary(title) <- Rules.check_title(title) || {:error, invalid(Rules.title_refusal(title))},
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
  defp renamed(:fixed), do: {:error, invalid("This thread keeps its name.")}

  @doc """
  `POST /threads/:id/pin` and `/unpin` (`pin?`): the reader's own pin on a
  thread, on or off, idempotent. Said only to the reader's own lobby
  channels (`pinned`). `{thread_id, pinned}`.
  """
  @spec pin_json(Scope.t(), Member.t(), term(), boolean()) :: answer()
  def pin_json(scope, me, raw_id, pin?) do
    with {:ok, {user_id, _}} <- enter(me),
         :ok <- acting(user_id),
         {:ok, thread} <- find_thread(scope, raw_id) do
      Store.Threads.set_pin(scope, user_id, thread.id, pin?)
      payload = [{"thread_id", thread.id}, {"pinned", pin?}]
      Store.Broadcasts.announce(scope, {:reader, user_id, "pinned", object(payload)})
      {:ok, ok(payload)}
    end
  end

  @doc "`POST /threads/:id/archive`: out of the list for everyone (its address still opens it)."
  @spec archive_json(Scope.t(), Member.t(), term()) :: answer()
  def archive_json(scope, me, raw_id) do
    with {:ok, thread} <- manage(scope, me, raw_id) do
      Store.Threads.archive_thread(scope, thread.id)
      Store.Broadcasts.announce(scope, {:lobby, object([{"thread_id", thread.id}, {"kind", "archived"}])})

      # An archived thread is no work in hand: its status goes, said as the
      # agent's `idle` is.
      if thread.status do
        Store.Threads.set_status(scope, thread.id, nil)
        cleared = object([{"thread_id", thread.id}, {"status", nil}, {"kind", "status"}])
        Store.Broadcasts.announce(scope, {:thread, thread.id, "status", cleared})
        Store.Broadcasts.announce(scope, {:lobby, cleared})
      end

      {:ok, ok([])}
    end
  end

  @doc "`POST /threads/:id/unarchive`: back into everyone's list. `{thread}`."
  @spec unarchive_json(Scope.t(), Member.t(), term(), integer()) :: answer()
  def unarchive_json(scope, me, raw_id, now_ms) do
    with {:ok, thread} <- manage(scope, me, raw_id) do
      Store.Threads.unarchive_thread(scope, thread.id)
      Store.Broadcasts.announce(scope, {:lobby, object([{"thread_id", thread.id}, {"kind", "unarchived"}])})
      {:ok, ok([{"thread", Wire.thread_json(%{thread | archived: false}, 0, now_ms)}])}
    end
  end

  @doc "`POST /threads/:id/read {message_id}`: the reader's mark moves forward (never back)."
  @spec read_json(Scope.t(), Member.t(), term(), term()) :: answer()
  def read_json(scope, me, raw_id, body) do
    with {:ok, {user_id, _}} <- enter(me),
         :ok <- acting(user_id),
         {:ok, thread} <- find_thread(scope, raw_id),
         {:ok, message_id} <- field(body, "message_id", &is_integer/1) do
      if message_id > 0 and message_id <= thread.last_message_id do
        Store.Reads.mark_read(scope, user_id, thread.id, message_id)
        tell_read(scope, user_id, [thread.id])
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
  def answer_json(scope, me, raw_id, body) do
    with {:ok, {user_id, role}} <- enter(me),
         :ok <- owner_or_unknown(role),
         :ok <- acting(user_id),
         {:ok, id} <- parse_id(raw_id),
         {:ok, card_message} <- found(Store.Messages.message(scope, id)),
         {:ok, card} <- a_card(card_message),
         {:ok, answer} <- field(body, "answer", &is_binary/1),
         {:ok, {action, words}} <- answer_action(answer),
         {:ok, {:answer, state, _role}} <- card_decision(card, action, role),
         :ok <- write_answer(scope, id, Atom.to_string(state), user_id) do
      answer_row =
        Store.Messages.post(scope, %{
          thread_id: card_message.thread_id,
          user_id: user_id,
          kind: "answer",
          body: words,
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

  # A member never learns a card door is there (the Workshop's
  # `enter_as_owner`): asked before anything else is read.
  defp owner_or_unknown(:owner), do: :ok
  defp owner_or_unknown(:member), do: {:error, Rules.not_found()}

  defp card_decision(card, action, role) do
    case Cards.decide(Cards.from_row(card), {:answer, action}, {:person, role}) do
      {:ok, effect} -> {:ok, effect}
      {:error, refusal} -> {:error, card_refusal(refusal)}
    end
  end

  @doc "A card refusal (`Aveline.Cards.Rules.refusal/0`) as the API's error."
  @spec card_refusal(Cards.refusal()) :: Json.error()
  def card_refusal(:not_found), do: Rules.not_found()
  def card_refusal(:answered), do: {:conflict, "answered", answered_message()}
  def card_refusal(:withdrawn), do: {:conflict, "withdrawn", Rules.withdrawn_message()}
  def card_refusal(:not_pending), do: {:conflict, "not_pending", "Only a card still waiting is withdrawn."}
  def card_refusal(:not_approved), do: {:conflict, "not_approved", "Only an approved card is spent."}
  def card_refusal(:spent), do: {:conflict, "spent", "That card is already spent: a card is used once."}
  def card_refusal(:ref_taken), do: {:conflict, "ref_taken", "A card already has that ref."}

  def card_refusal(:deployer_only),
    do:
      {:forbidden, "deployer_only",
       "Only the deploying agent may do that. A builder hands its work over (POST handover)."}

  @doc """
  `POST /messages/:id/react {reaction}`: the reader's reaction of that kind
  on the message, on, or off when it is already there. Any member, on a
  text or a card of this workspace; any other message is 404; a kind
  outside `Aveline.Chat.Rules.reactions/0` is 422. Nothing reaches the
  agent. `{message_id, reactions}`.
  """
  @spec react_json(Scope.t(), Member.t(), term(), term()) :: answer()
  def react_json(scope, me, raw_id, body) do
    with {:ok, {user_id, _}} <- enter(me),
         :ok <- acting(user_id),
         {:ok, id} <- parse_id(raw_id),
         {:ok, message} <- found(Store.Messages.message(scope, id)),
         :ok <- reactable(message.kind),
         {:ok, reaction} <- field(body, "reaction", &is_binary/1),
         :ok <- known_reaction(reaction) do
      Store.Reactions.toggle_reaction(scope, id, user_id, reaction)
      now = Store.Messages.message(scope, id) || message
      reactions = Wire.reactions_json(Map.get(now, :reactions, []))
      payload = [{"message_id", id}, {"reactions", reactions}]
      Store.Broadcasts.announce(scope, {:thread, message.thread_id, "reactions", object(payload)})

      # The author's bell asks its count again, wherever they are: never
      # for their own reaction, never on the agent's words or a card.
      case {message.kind, message.author} do
        {"text", %{user_id: author}} when author != user_id ->
          Store.Broadcasts.announce(scope, {:reader, author, "note", object([{"thread_ids", [message.thread_id]}])})

        _ ->
          :ok
      end

      {:ok, ok(payload)}
    end
  end

  defp reactable(kind) do
    if Rules.reactable?(kind), do: :ok, else: {:error, Rules.not_found()}
  end

  defp known_reaction(reaction) do
    if Rules.reaction?(reaction), do: :ok, else: {:error, invalid("That is not one of the reactions.")}
  end

  defp found(nil), do: {:error, Rules.not_found()}
  defp found(message), do: {:ok, message}

  defp a_card(%{kind: "approval", card: %{} = card}), do: {:ok, card}
  defp a_card(_), do: {:error, Rules.not_found()}

  defp answer_action("approve"), do: {:ok, {:approve, "Ship it"}}
  defp answer_action("decline"), do: {:ok, {:decline, "Not yet"}}
  defp answer_action(_), do: {:error, invalid("Approve or decline.")}

  defp write_answer(scope, id, state, user_id) do
    if Store.Cards.answer(scope, id, state, user_id) do
      :ok
    else
      # Lost a race: to the agent's withdrawal, to another owner's tap, or
      # to the answerer's own role being taken (the card is still pending:
      # for them it is not there, as for a member).
      case Store.Messages.message(scope, id) do
        %{card: %{state: "withdrawn"}} -> {:error, card_refusal(:withdrawn)}
        %{card: %{state: "pending"}} -> {:error, Rules.not_found()}
        _ -> {:error, card_refusal(:answered)}
      end
    end
  end

  @doc """
  A field of a JSON body, of the type `ok?` accepts; anything else
  (missing, another type, a body that is not an object) is "That is not a
  request.".
  """
  @spec field(term(), String.t(), (term() -> boolean())) :: {:ok, term()} | {:error, Json.error()}
  def field(%{} = body, key, ok?) do
    case Map.fetch(body, key) do
      {:ok, value} -> if ok?.(value), do: {:ok, value}, else: not_a_request()
      :error -> not_a_request()
    end
  end

  def field(_body, _key, _ok?), do: not_a_request()

  defp not_a_request, do: {:error, invalid("That is not a request.")}

  # ---------- The bell ----------

  @doc "Entries a page of the bell holds."
  @spec bell_page_size() :: pos_integer()
  def bell_page_size, do: 20

  @doc "Entries one `POST /bell/read` may name."
  @spec bell_read_most() :: pos_integer()
  def bell_read_most, do: 50

  @doc """
  `GET /bell?before=`: the bell's entries for the reader in this
  workspace, newest first, twenty a page, each older than `before` (epoch
  ms; none: the newest), and how many threads have news: `{unread, items,
  more}`. A `before` that is not a bounded whole number names nothing.
  """
  @spec bell_json(Scope.t(), Member.t(), String.t() | nil) :: answer()
  def bell_json(scope, me, before) do
    with {:ok, {user_id, _}} <- enter(me) do
      items =
        case before_ms(before) do
          {:ok, ms} ->
            threads =
              scope
              |> Store.Bell.bell_notes(user_id, BellRules.clamp_ms(ms), bell_page_size() + 1)
              |> Enum.map(&BellRules.note(&1, Scope.page_base(scope)))

            # Builders added, asked for, answered and removed ring it too.
            agents =
              Aveline.Agents.MyAgentDoors.bell_items(scope, user_id, BellRules.clamp_ms(ms), bell_page_size() + 1)

            Enum.sort_by(threads ++ agents, & &1.latest_ms, :desc)

          :error ->
            []
        end

      {:ok,
       ok([
         {"unread", bell_unread(scope, user_id)},
         {"items", items |> Enum.take(bell_page_size()) |> Enum.map(&bell_item_json/1)},
         {"more", length(items) > bell_page_size()}
       ])}
    end
  end

  defp before_ms(nil), do: {:ok, 0}
  defp before_ms(raw), do: Rules.parse_bounded(raw)

  defp bell_item_json(note) do
    object([
      {"kind", note.kind},
      {"subject", note.subject},
      {"note", note.note},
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
  def bell_read_json(scope, me, body) do
    with {:ok, {user_id, _}} <- enter(me),
         :ok <- acting(user_id),
         {:ok, items} <- field(body, "items", &(is_list(&1) and length(&1) <= bell_read_most())),
         {:ok, marks} <- bell_marks(items) do
      threads = for {subject, at_ms} <- marks, {:ok, id} <- [Rules.parse_bounded(subject)], do: {id, at_ms}

      agent_events =
        for {"agent:" <> raw, _at_ms} <- marks, {:ok, id} <- [Rules.parse_bounded(raw)], id > 0, do: id

      if agent_events != [], do: Aveline.Agents.Builders.mark(scope, user_id, Enum.max(agent_events))
      Enum.each(threads, fn {id, at_ms} -> Store.Bell.bell_mark(scope, user_id, id, BellRules.clamp_ms(at_ms)) end)

      case threads |> Enum.map(&elem(&1, 0)) |> Enum.uniq() do
        [] -> :ok
        ids -> tell_read(scope, user_id, ids)
      end

      {:ok, ok([{"unread", bell_unread(scope, user_id)}])}
    end
  end

  # The bell's count: the threads with news and the unread agent events.
  defp bell_unread(scope, user_id),
    do: Store.Bell.bell_unread(scope, user_id) + Aveline.Agents.Builders.bell_unread(scope, user_id)

  defp bell_marks(items) do
    marks =
      Enum.map(items, fn
        %{"subject" => subject, "at_ms" => at_ms} when is_binary(subject) and is_integer(at_ms) -> {subject, at_ms}
        _ -> nil
      end)

    if Enum.member?(marks, nil), do: not_a_request(), else: {:ok, marks}
  end

  # The reader's own lobby channels (every tab, every machine) hear that
  # these threads were read, so each bell asks its count again.
  defp tell_read(scope, user_id, thread_ids),
    do: Store.Broadcasts.announce(scope, {:reader, user_id, "read", object([{"thread_ids", thread_ids}])})

  # ---------- Files and uploads ----------

  @doc "`GET /files/:id`: an image of this workspace. `{:ok, stored}` with its bytes."
  @spec file(Scope.t(), Member.t(), term()) :: {:ok, map()} | {:error, Json.error()}
  def file(scope, me, raw_id) do
    with {:ok, {user_id, _}} <- enter(me),
         {:ok, id} <- parse_id(raw_id),
         # Each answer is up to 6 MB read into memory: a minute's worth per
         # account.
         :ok <- allow([{"chat_file:" <> user_id <> ":minute", files_per_minute(), 60}]) do
      case Store.Files.image(scope, id) do
        nil -> {:error, Rules.not_found()}
        stored -> {:ok, stored}
      end
    end
  end

  @doc """
  Before an upload's body is read: one of the member's minute's uploads,
  so a flood of large bodies is refused before it costs memory.
  """
  @spec upload_admit(Member.t()) :: {:ok, String.t()} | {:error, Json.error()}
  def upload_admit(me) do
    with {:ok, {user_id, _}} <- enter(me),
         :ok <- allow([{"chat_upload:" <> user_id <> ":minute", uploads_per_minute(), 60}]) do
      {:ok, user_id}
    end
  end

  @doc "The answer when this account (or this machine) already reads as many uploads as it may at once."
  @spec upload_busy() :: Json.error()
  def upload_busy, do: {:limited, "upload_busy", busy_message(), 2}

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
