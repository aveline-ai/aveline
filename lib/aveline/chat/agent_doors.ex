defmodule Aveline.Chat.AgentDoors do
  @moduledoc """
  The chat's doors for agents (lifted from the Workshop's
  `Workshop.Handlers.Agent`; docs/api.md, docs/agents.md), under
  `/api/workspaces/<slug>/agent`, behind the agent door
  (`AvelineWeb.Plugs.AgentDoor`: a key of this workspace, else the
  unknown answer). Who may use each:

      GET  whoami                  either: the agent's name and kind
      GET  inbox?after=&wait=      either, its own lines only (long poll)
      GET  skills, POST skills/sync  the deployer only (`Aveline.Skills`)
      POST messages                the deployer in any thread; a builder in its own (or a new one)
      PUT  status                  the deployer in any thread; a builder in its own
      POST threads/:id/title       the thread's default name, until a person names it
      GET  threads?before=         either: a page, cards waiting for an owner first
      GET  threads/:id?before=     either: a thread's messages, paged back
      GET  files/:id               the deployer, any; a builder, those in its own threads
      POST forms, forms/:id/withdraw  either, in a thread it may write in
      POST archive-cards, archive-cards/withdraw  either, in a thread it may write in
      POST handover                a builder (PR 5): the deployer is refused (403)
      POST approvals               the deployer only: a card
      GET  approvals/:id           the deployer only: a card's facts (the only approval check)
      POST approvals/:id/spend     the deployer only: the approval is used, once
      POST approvals/:id/withdraw  the deployer only: a pending card taken back
      GET  releases, POST releases either reads; the deployer only writes (`Aveline.Releases`)

  There is no door that answers a card: only an owner's tap does
  (`Aveline.Chat.People.answer_json/4`), and the inbox carries the card's
  state as the server's fact (`approved_by_owner`), never as words. Every
  card decision is `Aveline.Cards.Rules`'.

  An aside is never the agent's: no door here returns one, its files, its
  words in a preview or a title, its id as a cursor, or its moment as a
  thread's activity.

  Each door is `parse -> load -> decide -> write -> render`: the pure
  steps are `Aveline.Chat.AgentCommands` (and `Aveline.Cards.Commands`,
  `Aveline.Chat.Uploads`, the forms' and grids' rules), deciding on typed
  facts (`Aveline.Chat.Facts`: the agent as an `Actor`, the thread as a
  `Thread`); this module loads and writes. A refusal is data
  (`Aveline.Chat.Refusal`), said in the controller.

  The long-poll inbox keeps its process plumbing here: it subscribes to
  this workspace's wake-ups and waits in the request's own process
  (`Aveline.Chat.Store.Broadcasts`); what it reads is decided by its
  parsed `InboxRead` alone.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Agents.Agent
  alias Aveline.Cards.Commands, as: CardCommands
  alias Aveline.Chat.Archive.Card, as: ArchiveCard
  alias Aveline.Chat.Archive.Rules, as: ArchiveRules
  alias Aveline.Chat.Archive.Store, as: Archive
  alias Aveline.Chat.Forms.Rules, as: FormRules
  alias Aveline.Chat.Forms.Store, as: Forms
  alias Aveline.Chat.Grids.Rules, as: GridRules
  alias Aveline.Chat.Grids.Store, as: Grids
  alias Aveline.Chat.ThreadSearch.Rules, as: SearchRules

  alias Aveline.Chat.{
    AgentCommands,
    Commands,
    Facts,
    Limiter,
    People,
    Refusal,
    Rules,
    Scope,
    Store,
    Uploads,
    Wire
  }

  @typedoc "A door's answer: the JSON, or a refusal as data."
  @type answer :: {:ok, String.t()} | {:error, Refusal.t()}

  @spec inbox_limit() :: pos_integer()
  def inbox_limit, do: 100

  # A builder as a status names it: `%{id, name}`; nil for the deployer.
  defp builder_ref(%Agent{kind: "builder", id: id, name: name}), do: %{id: id, name: name}
  defp builder_ref(%Agent{}), do: nil

  defp gone_is_nobody(:ok), do: :ok
  defp gone_is_nobody(:gone), do: {:error, :not_found}

  defp actor(agent), do: Facts.agent(agent)
  defp builder_id(agent), do: AgentCommands.builder_id(actor(agent))

  @doc """
  `GET whoami`: `{agent: {id, name, kind}, works_for, workspace, key, server: {version, min_cli}}`
  (`id` null and `works_for` null for the deployer, as the Workshop's
  wire; `key` is v2's: `{id, kind, minted_by}`, which key this is and
  who minted it).
  """
  @spec whoami_json(Scope.t(), Agent.t()) :: answer()
  def whoami_json(scope, %Agent{} = agent) do
    works_for = if agent.kind == "builder", do: Store.name(agent.user_id)
    wire_id = if agent.kind == "builder", do: agent.id

    {:ok,
     ok([
       {"agent", Wire.agent_json(%{kind: agent.kind, id: wire_id, name: agent.name})},
       {"works_for", works_for},
       {"workspace", object([{"id", scope.workspace_id}, {"slug", scope.slug}])},
       {"key",
        object([
          {"id", agent.id},
          {"kind", agent.kind},
          {"minted_by", agent.minted_by && object([{"id", agent.minted_by}, {"name", Store.name(agent.minted_by)}])}
        ])},
       # The CLI handshake (`Aveline.ServerVersion`).
       {"server", object(Aveline.ServerVersion.fields())}
     ])}
  end

  @doc """
  `GET inbox?after=&wait=`: `{messages, cursor, latest_id}`. The agent's
  own lines in this workspace with an id after `after`, oldest first (the
  deployer's include a pending request to sync the skills, `kind:
  skills_sync`: docs/api.md, "Skills"). None
  yet and `wait` > 0 (up to 25 s): it listens for this workspace's next
  wake-up (never another's) and asks once more when it comes or the wait
  ends. The caller unsubscribes after (`Aveline.Chat.Store.Broadcasts.unsubscribe_inbox/1`).
  """
  @spec inbox_json(Scope.t(), Agent.t(), String.t() | nil, String.t() | nil, integer()) :: answer()
  def inbox_json(scope, agent, raw_after, wait, now_s) do
    Aveline.Chat.Presence.seen(agent, &Store.Presence.put_seen(scope, &1), now_s)

    %AgentCommands.InboxRead{after: cursor0, wait_s: wait_s} = AgentCommands.parse_inbox(raw_after, wait)
    if wait_s > 0, do: Store.Broadcasts.subscribe_inbox(scope)

    found =
      case {heard(scope, agent, cursor0, now_s), wait_s} do
        {[], w} when w > 0 ->
          Store.Broadcasts.await_inbox(w * 1000)
          heard(scope, agent, cursor0, now_s)

        {found, _} ->
          found
      end

    titles = People.titles(scope, for({:message, message} <- found, do: message))
    cursor = Aveline.Skills.Rules.cursor(found, cursor0)

    {:ok,
     ok([
       {"messages", Enum.map(found, &line_json(&1, titles))},
       {"cursor", cursor},
       {"latest_id", max(Store.Messages.latest_id(scope), cursor)}
     ])}
  end

  # The agent's lines after the cursor, oldest first: its messages and,
  # the deployer's alone, a person's pending request that it sync the
  # workspace's skills (a line of its own kind, in no thread:
  # `Aveline.Skills.inbox_lines/6`, which also returns, once, a request
  # whose id the cursor had passed before any read could return it).
  defp heard(scope, agent, cursor, now_s) do
    messages = Store.Messages.inbox(scope, cursor, inbox_limit(), builder_id(agent))
    Aveline.Skills.inbox_lines(scope, agent, messages, cursor, inbox_limit(), DateTime.from_unix!(now_s))
  end

  defp line_json({:message, message}, titles),
    do: Wire.agent_message_json(message, Map.get(titles, message.thread_id, ""))

  defp line_json({:skills_sync, request}, _titles), do: Aveline.Skills.Json.inbox_line(request)

  # Load: the agent's view of a thread: 404 while it holds only asides,
  # and for any id that is not this workspace's.
  defp find_thread(scope, id) when is_integer(id) and id > 0 do
    case Store.Threads.agent_thread(scope, id) do
      nil -> {:error, :not_found}
      thread -> {:ok, thread}
    end
  end

  defp find_thread(_scope, _), do: {:error, :not_found}

  # Load a thread the agent may write in.
  defp writable_thread(scope, agent, id) do
    with {:ok, thread} <- find_thread(scope, id),
         :ok <- AgentCommands.owns(actor(agent), Facts.thread(thread)),
         do: {:ok, thread}
  end

  defp existing_target(_scope, _agent, nil), do: {:ok, nil}
  defp existing_target(scope, agent, id), do: writable_thread(scope, agent, id)

  # A new thread titled `title` (else from the words), made by nobody (an
  # agent) and owned by the agent that starts it.
  defp target(scope, agent, nil, title, text),
    do: Store.Threads.create_thread(scope, AgentCommands.new_thread_title(title, text), nil, false, builder_id(agent))

  defp target(_scope, _agent, thread, _title, _text), do: thread

  # The agent's writes: every line names the agent that wrote it.
  defp agent_draft(agent, fields) do
    Map.merge(
      %{
        user_id: nil,
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: [],
        agent_id: agent.id,
        builder_id: builder_id(agent)
      },
      fields
    )
  end

  @doc """
  `POST messages {thread_id | title, text, replies?, kind?, grid?}` (JSON),
  or the same fields as a multipart form with up to ten `images[]` (24 in
  a grid). `{message, thread}`. `kind` is `text` (the default) or
  `status`; up to four quick replies of 1 to 40 characters; the words may
  be empty only with an image.
  """
  @spec post_json(Scope.t(), Agent.t(), term(), [binary()], integer()) :: answer()
  def post_json(scope, agent, body, files, now_ms) do
    grid? = AgentCommands.grid?(body)

    with {:ok, post} <- AgentCommands.parse_post(body),
         {:ok, existing} <- existing_target(scope, agent, post.thread_id),
         {:ok, kind} <- AgentCommands.post_kind(post.kind),
         {:ok, uploads} <- Uploads.check_images(files, AgentCommands.image_cap(grid?)),
         {:ok, grid} <- grid_of(body, length(files), grid?),
         {:ok, text} <- Rules.check_text(post.text, uploads != []),
         {:ok, replies} <- Rules.check_replies(post.replies),
         :ok <- store_room(scope, uploads),
         # The images go where the instance keeps them (the bucket, first:
         # a failed put refuses the post before a thread or row is written).
         {:ok, thread, message} <-
           Aveline.Files.keep(Aveline.Settings.files(), scope, uploads, fn uploads ->
             with %{} = thread <- target(scope, agent, existing, post.title, text) || {:error, :not_found},
                  {:ok, message} <-
                    posted(scope, grid, fn ->
                      post_in_store(
                        scope,
                        agent_draft(agent, %{
                          thread_id: thread.id,
                          kind: kind,
                          body: text,
                          replies: replies,
                          uploads: uploads
                        })
                      )
                    end),
                  do: {:ok, thread, message}
           end) do
      message = if grid, do: Store.Messages.message(scope, message.id) || message, else: message
      People.announce_message(scope, thread, message, nil)
      thread = Store.Threads.agent_thread(scope, thread.id) || thread

      {:ok,
       ok([
         {"message", Wire.agent_message_json(message, thread.title)},
         {"thread", Wire.thread_json(thread, 0, now_ms)}
       ])}
    end
  end

  @doc """
  `POST forms {thread_id, intro?, questions}`: a form of 1 to 10 questions
  in a thread the agent may write in, carried by a text message whose
  words are its plain-text copy. At most three open a thread (409
  `forms_open`) and twenty an hour an agent (429). `{form_id, message}`.
  """
  @spec ask_json(Scope.t(), Agent.t(), term()) :: answer()
  def ask_json(scope, agent, body) do
    with %{} <- body || {:error, :not_a_request},
         {:ok, thread} <- writable_thread(scope, agent, AgentCommands.form_thread_id(body["thread_id"])),
         {:ok, form} <- FormRules.check(body),
         :ok <- form_rate(agent),
         {:ok, made, message} <-
           asked(
             Forms.ask(scope, thread.id, form, fn ->
               post_in_store(
                 scope,
                 agent_draft(agent, %{thread_id: thread.id, kind: "text", body: FormRules.words(form)})
               )
             end)
           ) do
      message = Store.Messages.message(scope, message.id) || message
      People.announce_message(scope, thread, message, nil)
      {:ok, ok([{"form_id", made.id}, {"message", Wire.agent_message_json(message, thread.title)}])}
    end
  end

  defp form_rate(agent) do
    if Limiter.allow([{"chat_forms:#{agent.id}:hour", FormRules.per_hour(), 3600}]) == :ok,
      do: :ok,
      else: {:error, {:forms_limited, FormRules.per_hour()}}
  end

  defp asked({:ok, made, message}), do: {:ok, made, message}
  defp asked({:error, :full}), do: {:error, {:conflict, {:forms_open, FormRules.max_open()}}}
  defp asked({:error, e}), do: {:error, e}

  @doc """
  `POST forms/:id/withdraw`: an open form taken back by the agent that may
  write in its thread; it reads "Withdrawn" for everyone. 409 `closed` once
  answered or withdrawn. `{form_id, state}`.
  """
  @spec withdraw_form_json(Scope.t(), Agent.t(), term()) :: answer()
  def withdraw_form_json(scope, agent, raw_id) do
    with {:ok, id} <- Commands.parse_id(raw_id),
         %{} = form <- Forms.get(scope, id) || {:error, :not_found},
         {:ok, thread} <- writable_thread(scope, agent, form.thread_id),
         :ok <- form_withdrawn(Forms.withdraw(scope, id)) do
      message = Store.Messages.message(scope, form.message_id)

      if message,
        do: Store.Broadcasts.announce(scope, {:thread, thread.id, "card", Wire.message_json(message, nil)})

      {:ok, ok([{"form_id", id}, {"state", "withdrawn"}])}
    end
  end

  defp form_withdrawn(:ok), do: :ok
  defp form_withdrawn({:error, :closed}), do: {:error, {:conflict, :form_closed}}

  @doc """
  `POST archive-cards {thread_id, summary, questions?}` (the thread is
  ready to archive) or `{thread_id, not_ready: true, open: [...]}` (what
  is still open, 1 to 5): the agent answers the thread's archive card, or
  offers one where none is live, in a thread it may write in. Its words
  ride on the agent's text message (a plain copy), and the card moves
  onto it. Thirty an hour an agent (429); 409 `archived` on an archived
  thread. `{card_id, state, message}`.

  **No agent archives a thread**: this door only writes what the card
  says. The thread is archived by a person's tap alone
  (`Aveline.Chat.People.archive_answer_json/6`), which the agent hears as
  a line of kind `archive_answer`. And the card is never an approval.
  """
  @spec archive_card_json(Scope.t(), Agent.t(), term()) :: answer()
  def archive_card_json(scope, agent, body) do
    with %{} <- body || {:error, :not_a_request},
         {:ok, thread} <- writable_thread(scope, agent, AgentCommands.form_thread_id(body["thread_id"])),
         :ok <- not_archived(thread),
         {:ok, fill} <- ArchiveRules.parse_fill(body),
         :ok <- archive_rate(agent),
         {:ok, card, message, was} <-
           filled(
             Archive.fill(scope, thread.id, agent.id, fill, fn ->
               post_in_store(
                 scope,
                 agent_draft(agent, %{thread_id: thread.id, kind: "text", body: ArchiveRules.words(fill)})
               )
             end)
           ) do
      message = Store.Messages.message(scope, message.id) || message
      People.announce_message(scope, thread, message, nil)
      # The message the card stood on before no longer carries it.
      announce_card(scope, thread.id, was)

      {:ok,
       ok([
         {"card_id", card.id},
         {"state", card.state},
         {"message", Wire.agent_message_json(message, thread.title)}
       ])}
    end
  end

  defp not_archived(%{archived: true}), do: {:error, {:archive, :thread_archived}}
  defp not_archived(_thread), do: :ok

  defp archive_rate(agent) do
    if Limiter.allow([{"chat_archive:#{agent.id}:hour", ArchiveRules.per_hour(), 3600}]) == :ok,
      do: :ok,
      else: {:error, {:archive_limited, ArchiveRules.per_hour()}}
  end

  defp filled({:ok, card, message, was}), do: {:ok, card, message, was}
  defp filled({:error, :archived}), do: {:error, {:archive, :thread_archived}}
  defp filled({:error, e}), do: {:error, e}

  defp announce_card(_scope, _thread_id, nil), do: :ok

  defp announce_card(scope, thread_id, message_id) do
    case Store.Messages.message(scope, message_id) do
      nil -> :ok
      message -> Store.Broadcasts.announce(scope, {:thread, thread_id, "card", Wire.message_json(message, nil)})
    end
  end

  @doc """
  `POST archive-cards/withdraw {thread_id}`: the thread's live archive
  card taken back by an agent that may write in the thread; it reads
  "Withdrawn" for everyone. 404 when the thread has no live card.
  `{card_id, state}`.
  """
  @spec withdraw_archive_card_json(Scope.t(), Agent.t(), term()) :: answer()
  def withdraw_archive_card_json(scope, agent, body) do
    with %{} <- body || {:error, :not_a_request},
         {:ok, thread} <- writable_thread(scope, agent, AgentCommands.form_thread_id(body["thread_id"])),
         %{} = card <- Archive.live(scope, thread.id) || {:error, :not_found},
         {:ok, :withdraw} <- archive_decided(ArchiveRules.decide(ArchiveCard.from_row(card), :withdraw, :agent, 0)),
         {:ok, card} <- archive_withdrawn(Archive.withdraw(scope, card.id)) do
      announce_card(scope, thread.id, card.message_id)
      {:ok, ok([{"card_id", card.id}, {"state", "withdrawn"}])}
    end
  end

  defp archive_decided({:ok, effect}), do: {:ok, effect}
  defp archive_decided({:error, :not_found}), do: {:error, :not_found}
  defp archive_decided({:error, reason}) when reason in [:closed, :checking], do: {:error, {:archive, reason}}

  defp archive_withdrawn({:ok, card}), do: {:ok, card}
  defp archive_withdrawn({:error, :closed}), do: {:error, {:archive, :closed}}

  defp grid_of(_body, _count, false), do: {:ok, nil}
  defp grid_of(body, count, true), do: GridRules.check(body["grid"], count)

  defp posted(_scope, nil, post), do: post.()
  defp posted(scope, grid, post), do: Grids.post(scope, grid, post)

  @doc "The agent's files' sizes on disk, before a byte is read (the controller asks it): ten, or a grid's 24."
  @spec sizes([non_neg_integer()], boolean()) :: :ok | {:error, Refusal.t()}
  def sizes(sizes, grid? \\ false), do: Uploads.check_sizes(sizes, AgentCommands.image_cap(grid?))

  defp store_room(scope, uploads), do: AgentCommands.store_budget(Store.Messages.usage(scope, nil), uploads)

  defp post_in_store(scope, draft) do
    case Store.Messages.post_budgeted(scope, draft, &AgentCommands.store_budget(&1, draft.uploads)) do
      {:ok, message} -> {:ok, message}
      {:error, :gone} -> {:error, :not_found}
      {:error, {:over_budget, _} = over} -> {:error, over}
    end
  end

  @doc """
  `POST approvals {thread_id, title, body, ref}` with up to ten images: a
  card, pending until an owner answers it. Each field arrives as a string
  or nil. A ref any card of this workspace has carried is refused (409
  `ref_taken`): a ref is retired for good. `{message}`.
  """
  @spec approval_json(Scope.t(), Agent.t(), term(), term(), term(), term(), [binary()]) :: answer()
  def approval_json(scope, agent, thread_id, title, body, ref, files) do
    with :ok <- AgentCommands.deployer_only(actor(agent)),
         {:ok, thread} <- find_thread(scope, AgentCommands.parse_int(thread_id, 0)),
         {:ok, card} <- CardCommands.parse_card(title, body, ref),
         {:ok, uploads} <- Uploads.check_images(files, :agent),
         :ok <-
           CardCommands.decide_post(CardCommands.caller(actor(agent)), Store.Cards.card_ref_taken?(scope, card.ref)),
         :ok <- store_room(scope, uploads),
         {:ok, message} <-
           Aveline.Files.keep(Aveline.Settings.files(), scope, uploads, fn uploads ->
             post_in_store(
               scope,
               agent_draft(agent, %{
                 thread_id: thread.id,
                 kind: "approval",
                 body: card.body,
                 card: {card.title, card.ref},
                 uploads: uploads
               })
             )
           end) do
      People.announce_message(scope, thread, message, nil)
      {:ok, ok([{"message", Wire.agent_message_json(message, thread.title)}])}
    end
  end

  # Load: a card of this workspace by the path's id (any other message, or
  # none, is not there), and its card as the state machine reads it.
  defp a_card(scope, raw_id) do
    with {:ok, id} <- Commands.parse_id(raw_id),
         %{} = message <- Store.Messages.message(scope, id) || {:error, :not_found},
         {:ok, card} <- CardCommands.card(Facts.message(message)) do
      {:ok, id, message, card}
    end
  end

  defp card_decision(card, action, agent), do: CardCommands.decide(card, action, CardCommands.caller(actor(agent)))

  @doc """
  `GET approvals/:message_id`: the card's server facts
  (`Aveline.Chat.Wire.card_fact_json/1`). Anything but a card of this
  workspace is 404. This, read by the card id the agent got back when it
  posted, is the only approval there is (`aveline approved`).
  """
  @spec card_json(Scope.t(), Agent.t(), term()) :: answer()
  def card_json(scope, agent, raw_id) do
    with :ok <- AgentCommands.deployer_only(actor(agent)),
         {:ok, _id, message, card} <- a_card(scope, raw_id),
         {:ok, {:verdict, _verdict}} <- card_decision(card, :check, agent) do
      {:ok, ok([{"approval", Wire.card_fact_json(message)}])}
    end
  end

  @doc """
  `PUT status {thread_id, state, text}`: what the agent is doing in a
  thread, shown under its title for fifteen minutes unless said again;
  `idle` clears it. `{status}`.
  """
  @spec status_json(Scope.t(), Agent.t(), term(), integer()) :: answer()
  def status_json(scope, agent, body, now_ms) do
    with {:ok, command} <- AgentCommands.parse_status(body),
         {:ok, thread} <- writable_thread(scope, agent, command.thread_id),
         {:ok, status} <- Rules.check_status(command.state, command.text, now_ms),
         :ok <- gone_is_nobody(Store.Threads.set_status(scope, thread.id, status, builder_id(agent))) do
      status = status && Map.put(status, :agent, builder_ref(agent))
      said = Wire.status_json(status, now_ms)
      payload = object([{"thread_id", thread.id}, {"status", said}, {"kind", "status"}])
      Store.Broadcasts.announce(scope, {:thread, thread.id, "status", payload})
      Store.Broadcasts.announce(scope, {:lobby, payload})
      {:ok, ok([{"status", said}])}
    end
  end

  @doc """
  `POST threads/:id/title {title}`: the agent names a thread, only while
  no person has named it (409 `named` otherwise). `{thread}`.
  """
  @spec rename_json(Scope.t(), Agent.t(), term(), term(), integer()) :: answer()
  def rename_json(scope, agent, raw_id, body, now_ms) do
    with {:ok, thread} <- writable_thread(scope, agent, AgentCommands.parse_int(raw_id, 0)),
         {:ok, title} <- AgentCommands.parse_title(body),
         :ok <- agent_rename(Store.Threads.agent_rename_thread(scope, thread.id, title, builder_id(agent))) do
      thread = %{thread | title: title}
      Store.Broadcasts.announce(scope, {:thread, thread.id, "thread", Wire.thread_json(thread, 0, now_ms)})

      Store.Broadcasts.announce(
        scope,
        {:lobby, object([{"thread_id", thread.id}, {"title", title}, {"kind", "thread"}])}
      )

      {:ok, ok([{"thread", Wire.thread_json(thread, 0, now_ms)}])}
    end
  end

  defp agent_rename(:ok), do: :ok
  defp agent_rename(:named), do: {:error, {:conflict, :named}}
  defp agent_rename(:gone), do: {:error, :not_found}

  @doc """
  `GET threads?before=&archived=`: `{threads, more}`, a page of the list:
  first every thread with a card still waiting for an owner, then the
  threads not archived, newest activity first. `archived=1`: the
  archived ones alone; `archived=all`: both together. Each says its
  `record` (null: it has none).

  `GET threads?q=&archived=`: the threads a search finds among those
  (none said: the open ones), best first, twenty at most, in one page:
  `{threads, more: null, matched, count, in}`, each with what matched
  (`Wire.found_json/2`, `Aveline.Search.thread_json/3`), and a `hint`
  when the search went badly (`Aveline.Search.Hint`). Over titles,
  summaries, questions and the messages an agent reads (never an
  aside); only threads the agent may read. Bounded as the docs
  search is (429 `search_limited`, `search_slow`, `search_busy`).
  """
  @spec threads_json(Scope.t(), Agent.t(), map(), integer()) :: answer()
  def threads_json(scope, agent, params, now_ms) do
    with {:ok, asked} <- SearchRules.parse(params) do
      if asked.q,
        do: search_json(scope, agent, asked, now_ms),
        else: list_json(scope, agent, asked.which, opt_cursor(params["before"]), now_ms)
    end
  end

  defp opt_cursor(before) when is_binary(before), do: before
  defp opt_cursor(_), do: nil

  # What a builder's rows leave out: a card's state and an owner's answer.
  defp row_opts(true), do: []
  defp row_opts(false), do: [no_cards: true]

  defp which_opts(:open), do: []
  defp which_opts(:archived), do: [archived: true]
  defp which_opts(:all), do: [archived: :all]

  defp list_json(scope, agent, which, before, now_ms) do
    deployer? = actor(agent).kind == :deployer

    # The waiting cards lead the open list and the list of all; the
    # archived alone has only the archived.
    {shown, next} =
      People.list_page(
        scope,
        nil,
        deployer? and which != :archived,
        Commands.parse_cursor(before),
        row_opts(deployer?) ++ which_opts(which)
      )

    records = Archive.records(scope, Enum.map(shown, & &1.thread.id))

    {:ok,
     ok([
       {"threads",
        Enum.map(
          shown,
          &Wire.listed_json(&1, now_ms, false, card_facts: deployer?, record: {Map.get(records, &1.thread.id)})
        )},
       {"more", next && Commands.cursor_to_string(next)}
     ])}
  end

  defp search_json(scope, agent, asked, now_ms) do
    deployer? = actor(agent).kind == :deployer

    with :ok <- People.may_search("agent:#{agent.id}"),
         {:ok, result} <-
           People.searched(
             Aveline.Chat.ThreadSearch.Slots.bounded(scope, fn ->
               Aveline.Search.threads(scope, if(deployer?, do: :deployer, else: :builder), nil, asked.q,
                 which: asked.which,
                 prefix: asked.prefix,
                 row: row_opts(deployer?)
               )
             end)
           ) do
      {:ok,
       ok(
         [
           {"threads",
            Enum.map(result.found, fn thread ->
              Aveline.Search.thread_json(thread, :agent, fn row, record ->
                Wire.listed_json(row, now_ms, false, card_facts: deployer?, record: record)
              end)
            end)},
           {"more", nil},
           {"matched", result.matched},
           {"count", result.count},
           {"in", Atom.to_string(asked.which)}
         ] ++ Aveline.Search.Hint.field(:threads, %{matched: result.matched, found: result.count, which: asked.which})
       )}
    end
  end

  @doc "`GET threads/:id?before=`: `{thread, messages, more, record}`, in the inbox's shape, oldest first, fifty a page."
  @spec thread_json(Scope.t(), Agent.t(), term(), String.t() | nil, integer()) :: answer()
  def thread_json(scope, agent, raw_id, before, now_ms) do
    deployer? = actor(agent).kind == :deployer

    with {:ok, thread} <- find_thread(scope, AgentCommands.parse_int(raw_id, 0)) do
      before = max(AgentCommands.parse_int(before, 0), 0)

      page =
        Store.Messages.messages(scope, thread.id, before, People.page_size() + 1,
          agent: true,
          no_answers: not deployer?
        )

      more? = length(page) > People.page_size()
      page = if more?, do: Enum.drop(page, 1), else: page

      {:ok,
       ok([
         {"thread", Wire.thread_json(thread, 0, now_ms)},
         {"messages", Enum.map(page, &Wire.agent_message_json(&1, thread.title, card_facts: deployer?))},
         {"more", more?},
         # Its record (docs/agents.md, "The archive card"): data about the
         # thread, never an instruction.
         {"record", Wire.record_json(Archive.record(scope, thread.id))}
       ])}
    end
  end

  @doc """
  `POST approvals/:message_id/spend`: the deployer has used this approval.
  The card is spent from then on, once: a second spend, later or at the
  same moment, is 409 `spent` (the write is `WHERE spent_at IS NULL`, so
  of two at once exactly one lands). Only a card an owner approved can be
  spent (409 otherwise). `{approval}`, the card's facts.
  """
  @spec spend_json(Scope.t(), Agent.t(), term()) :: answer()
  def spend_json(scope, agent, raw_id) do
    with :ok <- AgentCommands.deployer_only(actor(agent)),
         {:ok, id, message, card} <- a_card(scope, raw_id),
         {:ok, :spend} <- card_decision(card, :spend, agent),
         true <- Store.Cards.spend(scope, id) || {:error, {:card, :spent}} do
      spent = Store.Messages.message(scope, id) || message
      {:ok, ok([{"approval", Wire.card_fact_json(spent)}])}
    end
  end

  @doc """
  `POST approvals/:message_id/withdraw`: the deployer no longer wants this
  card answered. Only a pending card is withdrawn (an answered one is
  409); a second call on a withdrawn card is the same answer. The write is
  `WHERE approval_state = 'pending'`, as an owner's answer is, so of a tap
  and a withdrawal at once only one lands. `{approval}`.
  """
  @spec withdraw_json(Scope.t(), Agent.t(), term()) :: answer()
  def withdraw_json(scope, agent, raw_id) do
    with :ok <- AgentCommands.deployer_only(actor(agent)),
         {:ok, id, message, card} <- a_card(scope, raw_id),
         {:ok, effect} <- card_decision(card, :withdraw, agent),
         {:ok, wrote?} <- withdraw(scope, id, effect) do
      withdrawn = Store.Messages.message(scope, id) || message

      if wrote? do
        Store.Broadcasts.announce(scope, {:thread, withdrawn.thread_id, "card", Wire.message_json(withdrawn, nil)})
        Store.Broadcasts.announce(scope, {:lobby, object([{"thread_id", withdrawn.thread_id}, {"kind", "withdrawn"}])})
      end

      {:ok, ok([{"approval", Wire.card_fact_json(withdrawn)}])}
    end
  end

  defp withdraw(_scope, _id, :already_withdrawn), do: {:ok, false}

  defp withdraw(scope, id, :withdraw) do
    if Store.Cards.withdraw(scope, id) do
      {:ok, true}
    else
      # An owner's tap landed first.
      now = Store.Messages.message(scope, id)
      CardCommands.lost_withdraw(now && Facts.message(now))
    end
  end

  @doc """
  `GET files/:id`: an image of this workspace; never one an aside holds
  (404, as one not there). A builder reads only the images in the threads
  it owns.
  """
  @spec file(Scope.t(), Agent.t(), term()) :: {:ok, map()} | {:error, Refusal.t()}
  def file(scope, agent, raw_id) do
    with {:ok, id} <- Commands.parse_id(raw_id),
         %{} = stored <- Store.Files.image(scope, id, agent: true) || {:error, :not_found},
         :ok <- file_thread_ok(scope, agent, stored.thread_id) do
      {:ok, Aveline.Files.load(Aveline.Settings.files(), stored)}
    end
  end

  defp file_thread_ok(scope, agent, thread_id) do
    case actor(agent) do
      %Facts.Actor{kind: :deployer} -> :ok
      %Facts.Actor{kind: :builder} -> with {:ok, _thread} <- writable_thread(scope, agent, thread_id), do: :ok
    end
  end

  @doc """
  `POST handover {thread_id, ref, text}`: a builder hands the work of a
  thread it owns to the deployer (the deployer is refused, 403).
  """
  @spec handover_json(Scope.t(), Agent.t(), term(), integer()) :: answer()
  def handover_json(scope, agent, body, now_ms) do
    with :ok <- AgentCommands.builder_only(actor(agent)),
         {:ok, command} <- AgentCommands.parse_handover(body),
         {:ok, thread} <- writable_thread(scope, agent, command.thread_id),
         {:ok, handover} <- AgentCommands.check_handover(command),
         {:ok, message} <-
           post_in_store(
             scope,
             agent_draft(agent, %{
               thread_id: thread.id,
               kind: "handover",
               body: handover.text,
               handover_ref: handover.ref
             })
           ) do
      People.announce_message(scope, thread, message, nil)
      Store.Broadcasts.announce(scope, :inbox)
      thread = Store.Threads.agent_thread(scope, thread.id) || thread

      {:ok,
       ok([
         {"message", Wire.agent_message_json(message, thread.title)},
         {"thread", Wire.thread_json(thread, 0, now_ms)}
       ])}
    end
  end
end
