defmodule Aveline.Chat.AgentDoors do
  @moduledoc """
  The chat's doors for agents (lifted from the Workshop's
  `Workshop.Handlers.Agent`; docs/api.md, docs/agents.md), under
  `/api/workspaces/<slug>/agent`, behind the agent door
  (`AvelineWeb.Plugs.AgentDoor`: a key of this workspace, else the
  unknown answer). Who may use each:

      GET  whoami                  either: the agent's name and kind
      GET  inbox?after=&wait=      either, its own lines only (long poll)
      POST messages                the deployer in any thread; a builder in its own (or a new one)
      PUT  status                  the deployer in any thread; a builder in its own
      POST threads/:id/title       the thread's default name, until a person names it
      GET  threads?before=         either: a page, cards waiting for an owner first
      GET  threads/:id?before=     either: a thread's messages, paged back
      GET  files/:id               the deployer, any; a builder, those in its own threads
      POST forms, forms/:id/withdraw  either, in a thread it may write in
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
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1, invalid: 1]

  alias Aveline.Agents.Agent
  alias Aveline.Cards.Rules, as: Cards
  alias Aveline.Chat.Forms.Rules, as: FormRules
  alias Aveline.Chat.Forms.Store, as: Forms
  alias Aveline.Chat.Grids.Rules, as: GridRules
  alias Aveline.Chat.Grids.Store, as: Grids
  alias Aveline.Chat.{Json, Limiter, People, Rules, Scope, Store, Wire}

  @type answer :: Json.answer()

  @doc "The longest an inbox read waits, in seconds."
  @spec max_wait_s() :: pos_integer()
  def max_wait_s, do: 25
  @spec inbox_limit() :: pos_integer()
  def inbox_limit, do: 100

  @doc "A builder at a door only the deployer may use: 403, and what to do instead."
  @spec deployer_only_error() :: Json.error()
  def deployer_only_error, do: People.card_refusal(:deployer_only)

  @doc "The deployer at the handover door: 403."
  @spec builder_only_error() :: Json.error()
  def builder_only_error, do: {:forbidden, "builder_only", "Only a building agent hands its work over."}

  @doc "A builder writing in a thread another agent owns: 403."
  @spec not_yours_error() :: Json.error()
  def not_yours_error,
    do: {:forbidden, "not_your_thread", "That thread is another agent's: read it, but do not write in it."}

  @doc "`:ok` for the deployer; a builder is refused (403)."
  @spec deployer_only(Agent.t()) :: :ok | {:error, Json.error()}
  def deployer_only(%Agent{kind: "deployer"}), do: :ok
  def deployer_only(%Agent{}), do: {:error, deployer_only_error()}

  @doc "`:ok` for a builder; the deployer is refused (403)."
  @spec builder_only(Agent.t()) :: :ok | {:error, Json.error()}
  def builder_only(%Agent{kind: "builder"}), do: :ok
  def builder_only(%Agent{}), do: {:error, builder_only_error()}

  @doc """
  Whether the agent may write in the thread: the deployer in any; a
  builder only in a thread it owns now.
  """
  @spec owns(Agent.t(), map()) :: :ok | {:error, Json.error()}
  def owns(%Agent{kind: "deployer"}, _thread), do: :ok

  def owns(%Agent{kind: "builder", id: id}, thread) do
    case Map.get(thread, :agent) do
      %{id: ^id} -> :ok
      _ -> {:error, not_yours_error()}
    end
  end

  # A builder as a status names it: `%{id, name}`; nil for the deployer.
  defp builder_ref(%Agent{kind: "builder", id: id, name: name}), do: %{id: id, name: name}
  defp builder_ref(%Agent{}), do: nil

  defp gone_is_nobody(:ok), do: :ok
  defp gone_is_nobody(:gone), do: {:error, Rules.not_found()}

  # What the Workshop's store knew a thread's owner by: nil is the deployer.
  defp builder_id(%Agent{kind: "builder", id: id}), do: id
  defp builder_id(%Agent{}), do: nil

  defp caller(%Agent{kind: "deployer"}), do: {:agent, :deployer}
  defp caller(%Agent{kind: "builder"}), do: {:agent, :builder}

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

  defp parse_int(raw, fallback) do
    case raw && Rules.parse_bounded(raw) do
      {:ok, n} -> n
      _ -> fallback
    end
  end

  @doc """
  `GET inbox?after=&wait=`: `{messages, cursor, latest_id}`. The agent's
  own lines in this workspace with an id after `after`, oldest first. None
  yet and `wait` > 0 (up to 25 s): it listens for this workspace's next
  wake-up (never another's) and asks once more when it comes or the wait
  ends. The caller unsubscribes after (`Aveline.Chat.Store.Broadcasts.unsubscribe_inbox/1`).
  """
  @spec inbox_json(Scope.t(), Agent.t(), String.t() | nil, String.t() | nil, integer()) :: answer()
  def inbox_json(scope, agent, raw_after, wait, now_s) do
    Aveline.Chat.Presence.seen(agent, &Store.Presence.put_seen(scope, &1), now_s)

    cursor0 = max(parse_int(raw_after, 0), 0)
    wait_s = parse_int(wait, 0) |> max(0) |> min(max_wait_s())
    if wait_s > 0, do: Store.Broadcasts.subscribe_inbox(scope)

    found =
      case {Store.Messages.inbox(scope, cursor0, inbox_limit(), builder_id(agent)), wait_s} do
        {[], w} when w > 0 ->
          Store.Broadcasts.await_inbox(w * 1000)
          Store.Messages.inbox(scope, cursor0, inbox_limit(), builder_id(agent))

        {found, _} ->
          found
      end

    titles = People.titles(scope, found)
    cursor = Enum.reduce(found, cursor0, &max(&2, &1.id))

    {:ok,
     ok([
       {"messages", Enum.map(found, &Wire.agent_message_json(&1, Map.get(titles, &1.thread_id, "")))},
       {"cursor", cursor},
       {"latest_id", max(Store.Messages.latest_id(scope), cursor)}
     ])}
  end

  # The agent's view of a thread: 404 while it holds only asides, and for
  # any id that is not this workspace's.
  defp find_thread(scope, id) when is_integer(id) and id > 0 do
    case Store.Threads.agent_thread(scope, id) do
      nil -> {:error, Rules.not_found()}
      thread -> {:ok, thread}
    end
  end

  defp find_thread(_scope, _), do: {:error, Rules.not_found()}

  defp existing_target(_scope, _agent, nil), do: {:ok, nil}

  defp existing_target(scope, agent, id) do
    with {:ok, thread} <- find_thread(scope, id),
         :ok <- owns(agent, thread),
         do: {:ok, thread}
  end

  # A new thread titled `title` (else from the words), made by nobody (an
  # agent) and owned by the agent that starts it.
  defp target(scope, agent, nil, title, text) do
    Store.Threads.create_thread(
      scope,
      (title && Rules.check_title(title)) || Rules.title_from(text),
      nil,
      false,
      builder_id(agent)
    )
  end

  defp target(_scope, _agent, thread, _title, _text), do: thread

  defp thread_id_field(body) do
    case Map.fetch(body, "thread_id") do
      :error ->
        {:ok, nil}

      {:ok, nil} ->
        {:ok, nil}

      {:ok, id} when is_integer(id) ->
        {:ok, id}

      {:ok, raw} when is_binary(raw) ->
        case Rules.parse_bounded(raw) do
          {:ok, id} -> {:ok, id}
          :error -> {:ok, 0}
        end

      _ ->
        :error
    end
  end

  defp optional(body, key, default, ok?) do
    case Map.fetch(body, key) do
      :error -> {:ok, default}
      {:ok, value} -> if ok?.(value), do: {:ok, value}, else: :error
    end
  end

  defp strings?(list), do: is_list(list) and Enum.all?(list, &is_binary/1)

  defp decode_post(%{} = body) do
    with {:ok, thread_id} <- thread_id_field(body),
         {:ok, title} <- optional(body, "title", nil, &(is_nil(&1) or is_binary(&1))),
         {:ok, text} <- optional(body, "text", "", &is_binary/1),
         {:ok, replies} <- optional(body, "replies", [], &strings?/1),
         {:ok, kind} <- optional(body, "kind", "text", &is_binary/1) do
      {:ok, {thread_id, title, text, replies, kind}}
    else
      _ -> {:error, invalid("That is not a request.")}
    end
  end

  defp decode_post(_), do: {:error, invalid("That is not a request.")}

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
    grid? = is_map(body) and Map.get(body, "grid") not in [nil, ""]

    with {:ok, {thread_id, title, text, replies, kind}} <- decode_post(body),
         {:ok, existing} <- existing_target(scope, agent, thread_id),
         {:ok, kind} <- post_kind(kind),
         {:ok, uploads} <- checked_images(files, grid?),
         {:ok, grid} <- grid_of(body, length(files), grid?),
         {:ok, text} <- validated(Rules.check_text(text, uploads != [])),
         {:ok, replies} <- validated(Rules.check_replies(replies)),
         :ok <- store_room(scope, uploads),
         %{} = thread <- target(scope, agent, existing, title, text) || {:error, Rules.not_found()},
         {:ok, message} <-
           posted(scope, grid, fn ->
             post_in_store(
               scope,
               agent_draft(agent, %{thread_id: thread.id, kind: kind, body: text, replies: replies, uploads: uploads})
             )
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
    with %{} <- body || {:error, invalid("That is not a request.")},
         {:ok, thread} <- find_thread(scope, form_thread_id(body["thread_id"])),
         :ok <- owns(agent, thread),
         {:ok, form} <- validated(FormRules.check(body)),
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

  defp form_thread_id(n) when is_integer(n), do: n
  defp form_thread_id(raw) when is_binary(raw), do: parse_int(raw, 0)
  defp form_thread_id(_), do: 0

  defp form_rate(agent) do
    if Limiter.allow([{"chat_forms:#{agent.id}:hour", FormRules.per_hour(), 3600}]) == :ok,
      do: :ok,
      else: {:error, {:limited, "forms_limited", "#{FormRules.per_hour()} forms an hour at most.", 3600}}
  end

  defp asked({:ok, made, message}), do: {:ok, made, message}

  defp asked({:error, :full}),
    do:
      {:error,
       {:conflict, "forms_open",
        "This thread has #{FormRules.max_open()} open forms: wait for an answer, or withdraw one."}}

  defp asked({:error, e}), do: {:error, e}

  @doc """
  `POST forms/:id/withdraw`: an open form taken back by the agent that may
  write in its thread; it reads "Withdrawn" for everyone. 409 `closed` once
  answered or withdrawn. `{form_id, state}`.
  """
  @spec withdraw_form_json(Scope.t(), Agent.t(), term()) :: answer()
  def withdraw_form_json(scope, agent, raw_id) do
    with {:ok, id} <- positive(raw_id),
         %{} = form <- Forms.get(scope, id) || {:error, Rules.not_found()},
         {:ok, thread} <- find_thread(scope, form.thread_id),
         :ok <- owns(agent, thread) do
      case Forms.withdraw(scope, id) do
        :ok ->
          message = Store.Messages.message(scope, form.message_id)

          if message,
            do: Store.Broadcasts.announce(scope, {:thread, thread.id, "card", Wire.message_json(message, nil)})

          {:ok, ok([{"form_id", id}, {"state", "withdrawn"}])}

        {:error, :closed} ->
          {:error, {:conflict, "closed", "That form is answered or withdrawn already."}}
      end
    end
  end

  defp grid_of(_body, _count, false), do: {:ok, nil}

  defp grid_of(body, count, true) do
    case GridRules.check(body["grid"], count) do
      {:ok, grid} -> {:ok, grid}
      {:error, sentence} -> {:error, invalid(sentence)}
    end
  end

  defp posted(_scope, nil, post), do: post.()
  defp posted(scope, grid, post), do: Grids.post(scope, grid, post)

  defp post_kind("text"), do: {:ok, "text"}
  defp post_kind("status"), do: {:ok, "status"}
  defp post_kind(_), do: {:error, invalid("A kind is text or status.")}

  defp validated({:ok, value}), do: {:ok, value}
  defp validated({:error, sentence}), do: {:error, invalid(sentence)}

  @doc """
  `POST approvals {thread_id, title, body, ref}` with up to ten images: a
  card, pending until an owner answers it. Each field arrives as a string
  or nil. A ref any card of this workspace has carried is refused (409
  `ref_taken`): a ref is retired for good. `{message}`.
  """
  @spec approval_json(Scope.t(), Agent.t(), term(), term(), term(), term(), [binary()]) :: answer()
  def approval_json(scope, agent, thread_id, title, body, ref, files) do
    with :ok <- deployer_only(agent),
         {:ok, thread} <- find_thread(scope, parse_int(thread_id, 0)),
         {:ok, title} <- card_title(title),
         {:ok, body} <- validated(Rules.check_text(body || "", true)),
         {:ok, ref} <- validated(Rules.check_ref(ref || "")),
         {:ok, uploads} <- checked_images(files),
         :ok <- card_post(caller(agent), Store.Cards.card_ref_taken?(scope, ref)),
         :ok <- store_room(scope, uploads),
         {:ok, message} <-
           post_in_store(
             scope,
             agent_draft(agent, %{
               thread_id: thread.id,
               kind: "approval",
               body: body,
               card: {title, ref},
               uploads: uploads
             })
           ) do
      People.announce_message(scope, thread, message, nil)
      {:ok, ok([{"message", Wire.agent_message_json(message, thread.title)}])}
    end
  end

  defp card_post(caller, taken?) do
    case Cards.post(caller, taken?) do
      :ok -> :ok
      {:error, refusal} -> {:error, People.card_refusal(refusal)}
    end
  end

  defp card_title(nil), do: {:error, invalid("A card needs a title.")}

  defp card_title(title) do
    case Rules.one_line(title, Rules.max_card_title()) do
      "" -> {:error, invalid("A card needs a title.")}
      t -> {:ok, t}
    end
  end

  # The agent's files under a person's checks, with one difference: up to
  # ten (24 in a grid).
  defp checked_images(files, grid? \\ false) do
    with :ok <- sizes_json(Enum.map(files, &byte_size/1), grid?) do
      files |> People.check_images_up_to(image_cap(grid?), image_cap_message(grid?)) |> validated()
    end
  end

  defp image_cap(true), do: GridRules.max_images()
  defp image_cap(false), do: Rules.max_agent_images()
  defp image_cap_message(true), do: "Up to #{GridRules.max_images()} images in a grid."
  defp image_cap_message(false), do: People.too_many_agent_images_message()

  @doc "The agent's files' sizes on disk, before a byte is read (the controller asks it)."
  @spec sizes_json([non_neg_integer()], boolean()) :: :ok | {:error, Json.error()}
  def sizes_json(sizes, grid? \\ false) do
    case People.check_sizes_up_to(sizes, image_cap(grid?), image_cap_message(grid?)) do
      :ok -> :ok
      {:error, sentence} -> {:error, invalid(sentence)}
    end
  end

  # The agent has no day's budget: its images count against the
  # workspace's whole store.
  defp store_check(usage, uploads) do
    Rules.budget(%{usage | day_messages: 0, day_bytes: 0}, People.upload_bytes(uploads))
  end

  @doc "A multipart post with a file under any name but `images[]` (or the older `image`)."
  @spec stray_file() :: Json.error()
  def stray_file, do: invalid("Images go in images[] (or image), ten at most.")

  defp store_room(scope, uploads) do
    case store_check(Store.Messages.usage(scope, nil), uploads) do
      :ok -> :ok
      {:error, sentence} -> {:error, People.over_budget(sentence)}
    end
  end

  defp post_in_store(scope, draft) do
    case Store.Messages.post_budgeted(scope, draft, &store_check(&1, draft.uploads)) do
      {:ok, message} -> {:ok, message}
      {:error, :gone} -> {:error, Rules.not_found()}
      {:error, sentence} -> {:error, People.over_budget(sentence)}
    end
  end

  defp a_card(scope, raw_id) do
    with {:ok, id} <- positive(raw_id),
         %{kind: "approval", card: %{} = card} = message <- Store.Messages.message(scope, id) do
      {:ok, id, message, card}
    else
      _ -> {:error, Rules.not_found()}
    end
  end

  defp positive(raw) do
    case Rules.parse_bounded(raw) do
      {:ok, id} when id > 0 -> {:ok, id}
      _ -> {:error, Rules.not_found()}
    end
  end

  defp card_decision(card, action, agent) do
    case Cards.decide(Cards.from_row(card), action, caller(agent)) do
      {:ok, effect} -> {:ok, effect}
      {:error, refusal} -> {:error, People.card_refusal(refusal)}
    end
  end

  @doc """
  `GET approvals/:message_id`: the card's server facts
  (`Aveline.Chat.Wire.card_fact_json/1`). Anything but a card of this
  workspace is 404. This, read by the card id the agent got back when it
  posted, is the only approval there is (`bin/workshop approved`).
  """
  @spec card_json(Scope.t(), Agent.t(), term()) :: answer()
  def card_json(scope, agent, raw_id) do
    with :ok <- deployer_only(agent),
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
    with {:ok, {thread_id, state, text}} <- decode_status(body),
         {:ok, thread} <- find_thread(scope, thread_id),
         :ok <- owns(agent, thread),
         {:ok, status} <- validated(Rules.check_status(state, text, now_ms)),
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
    with {:ok, thread} <- find_thread(scope, parse_int(raw_id, 0)),
         :ok <- owns(agent, thread),
         {:ok, title} <- title_field(body),
         title when is_binary(title) <- Rules.check_title(title) || {:error, invalid(Rules.title_refusal(title))},
         :ok <- agent_rename(scope, thread.id, title, builder_id(agent)) do
      thread = %{thread | title: title}
      Store.Broadcasts.announce(scope, {:thread, thread.id, "thread", Wire.thread_json(thread, 0, now_ms)})

      Store.Broadcasts.announce(
        scope,
        {:lobby, object([{"thread_id", thread.id}, {"title", title}, {"kind", "thread"}])}
      )

      {:ok, ok([{"thread", Wire.thread_json(thread, 0, now_ms)}])}
    end
  end

  defp title_field(%{"title" => title}) when is_binary(title), do: {:ok, title}
  defp title_field(_), do: {:error, invalid("That is not a request.")}

  defp agent_rename(scope, id, title, builder_id) do
    case Store.Threads.agent_rename_thread(scope, id, title, builder_id) do
      :ok -> :ok
      :named -> {:error, {:conflict, "named", named_message()}}
      :gone -> {:error, Rules.not_found()}
    end
  end

  @doc "The agent's rename of a thread a person named."
  @spec named_message() :: String.t()
  def named_message, do: "A person named this thread."

  defp decode_status(%{"thread_id" => id, "state" => state} = body) when is_integer(id) and is_binary(state) do
    case optional(body, "text", "", &is_binary/1) do
      {:ok, text} -> {:ok, {id, state, text}}
      :error -> {:error, invalid("That is not a request.")}
    end
  end

  defp decode_status(_), do: {:error, invalid("That is not a request.")}

  @doc """
  `GET threads?before=`: `{threads, more}`, a page of the list: first
  every thread with a card still waiting for an owner, then the threads
  not archived, newest activity first.
  """
  @spec threads_json(Scope.t(), Agent.t(), String.t() | nil, integer()) :: answer()
  def threads_json(scope, agent, before, now_ms) do
    deployer? = agent.kind == "deployer"

    {shown, next} =
      People.list_page(
        scope,
        nil,
        deployer?,
        People.parse_cursor(before),
        if(deployer?, do: [], else: [no_cards: true])
      )

    {:ok,
     ok([
       {"threads", Enum.map(shown, &Wire.listed_json(&1, now_ms, false, card_facts: deployer?))},
       {"more", next && People.cursor_to_string(next)}
     ])}
  end

  @doc "`GET threads/:id?before=`: `{thread, messages, more}`, in the inbox's shape, oldest first, fifty a page."
  @spec thread_json(Scope.t(), Agent.t(), term(), String.t() | nil, integer()) :: answer()
  def thread_json(scope, agent, raw_id, before, now_ms) do
    deployer? = agent.kind == "deployer"

    with {:ok, thread} <- find_thread(scope, parse_int(raw_id, 0)) do
      before = max(parse_int(before, 0), 0)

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
         {"more", more?}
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
    with :ok <- deployer_only(agent),
         {:ok, id, message, card} <- a_card(scope, raw_id),
         {:ok, :spend} <- card_decision(card, :spend, agent),
         true <- Store.Cards.spend(scope, id) || {:error, People.card_refusal(:spent)} do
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
    with :ok <- deployer_only(agent),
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
      case Store.Messages.message(scope, id) do
        %{card: %{state: "withdrawn"}} -> {:ok, false}
        _ -> {:error, People.card_refusal(:not_pending)}
      end
    end
  end

  @doc """
  `GET files/:id`: an image of this workspace; never one an aside holds
  (404, as one not there). A builder reads only the images in the threads
  it owns.
  """
  @spec file(Scope.t(), Agent.t(), term()) :: {:ok, map()} | {:error, Json.error()}
  def file(scope, agent, raw_id) do
    with {:ok, id} <- positive(raw_id),
         %{} = stored <- Store.Files.image(scope, id, agent: true) || {:error, Rules.not_found()},
         :ok <- file_thread_ok(scope, agent, stored.thread_id) do
      {:ok, stored}
    end
  end

  defp file_thread_ok(_scope, %Agent{kind: "deployer"}, _thread_id), do: :ok

  defp file_thread_ok(scope, agent, thread_id) do
    with {:ok, thread} <- find_thread(scope, thread_id), do: owns(agent, thread)
  end

  @doc """
  `POST handover {thread_id, ref, text}`: a builder hands the work of a
  thread it owns to the deployer. Builders arrive in PR 5: until then
  every caller of this door is the deployer, refused (403).
  """
  @spec handover_json(Scope.t(), Agent.t(), term(), integer()) :: answer()
  def handover_json(scope, agent, body, now_ms) do
    with :ok <- builder_only(agent),
         {:ok, {thread_id, ref, text}} <- decode_handover(body),
         {:ok, thread} <- find_thread(scope, thread_id),
         :ok <- owns(agent, thread),
         {:ok, ref} <- validated(Rules.check_handover_ref(ref)),
         {:ok, text} <- validated(Rules.check_text(text, false)),
         {:ok, message} <-
           post_in_store(
             scope,
             agent_draft(agent, %{thread_id: thread.id, kind: "handover", body: text, handover_ref: ref})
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

  defp decode_handover(%{"thread_id" => id, "ref" => ref, "text" => text})
       when is_integer(id) and is_binary(ref) and is_binary(text),
       do: {:ok, {id, ref, text}}

  defp decode_handover(_), do: {:error, invalid("A handover is {thread_id, ref, text}.")}
end
