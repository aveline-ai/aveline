defmodule Aveline.Chat.Wire do
  @moduledoc """
  Pure: data in, data out. The chat on the wire (lifted from the
  Workshop's `Workshop.Wire`, its fields kept; docs/api.md): a thread and a
  message as the people's client reads them, and a message as the agent's
  inbox reads it. One encoder each, used by the answers and the broadcasts
  alike, so a pushed message and a fetched one are the same.
  """

  import Aveline.Chat.Json, only: [object: 1]

  alias Aveline.Chat.Archive.Rules, as: ArchiveRules
  alias Aveline.Chat.Rules

  @doc "The longest preview a list line carries (the client cuts it to fit)."
  @spec preview_chars() :: pos_integer()
  def preview_chars, do: 200

  @doc "`{state, text, expires_at_ms}` while live at `now_ms`, else nil."
  @spec status_json(map() | nil, integer()) :: Jason.OrderedObject.t() | nil
  def status_json(status, now_ms) do
    case Rules.live_status(status, now_ms) do
      nil ->
        nil

      s ->
        object([
          {"state", s.state},
          {"text", s.text},
          {"expires_at_ms", if(s.state == "queued", do: nil, else: s.at_ms + Rules.status_ttl_ms())},
          # The builder that said it, `{id, name}` (null: the deployer).
          {"agent", agent_ref_json(Map.get(s, :agent))}
        ])
    end
  end

  defp thread_fields(thread, unread, now_ms) do
    [
      {"id", thread.id},
      {"title", thread.title},
      {"archived", thread.archived},
      {"last_message_ms", thread.last_message_ms},
      {"last_message_id", thread.last_message_id},
      {"unread", unread},
      {"status", status_json(thread.status, now_ms)},
      {"agent", thread_agent_json(Map.get(thread, :agent), now_ms)},
      {"started_by", Map.get(thread, :created_by)}
    ]
  end

  # A builder as a thread names it: `{id, name, online}` (whether its loop
  # checked in within the online window). Null for the deployer: as the
  # owner, the deployer's thread; as the starter's, no builder.
  defp thread_agent_json(%{id: id, name: name} = agent, now_ms),
    do:
      object([
        {"id", id},
        {"name", name},
        {"online", Rules.online?(Map.get(agent, :seen_ms), now_ms)}
      ])

  defp thread_agent_json(_, _now_ms), do: nil

  # The builder that set a status: `{id, name}`, or null for the deployer.
  defp agent_ref_json(%{id: id, name: name}), do: object([{"id", id}, {"name", name}])
  defp agent_ref_json(_), do: nil

  @doc """
  An agent as `whoami` says it: `{id, name, kind}` (`id` null and `name`
  "Agent" for the deployer).
  """
  @spec agent_json(map()) :: Jason.OrderedObject.t()
  def agent_json(%{kind: kind, id: id, name: name}),
    do: object([{"id", id}, {"name", name}, {"kind", kind}])

  # Who signs an agent's message: its builder's name, else the deployer's.
  defp agent_name(message) do
    case Map.get(message, :agent) do
      %{name: name} when is_binary(name) -> name
      _ -> agent_label()
    end
  end

  defp agent_id(message) do
    case Map.get(message, :agent) do
      %{id: id} -> id
      _ -> nil
    end
  end

  @doc """
  A thread. With `starter: true` (only for a reader who may move it: its
  starter or an owner) it also says its starter's active builder
  (`starter_agent`); nobody else, and no agent, is told that.
  """
  @spec thread_json(map(), non_neg_integer(), integer(), keyword()) :: Jason.OrderedObject.t()
  def thread_json(thread, unread, now_ms, opts \\ []) do
    starter =
      if Keyword.get(opts, :starter, false),
        do: [{"starter_agent", thread_agent_json(Map.get(thread, :starter_agent), now_ms)}],
        else: []

    object(thread_fields(thread, unread, now_ms) ++ starter)
  end

  @doc """
  A thread in a list: the thread, plus `needs_you` (a card in it waits for
  this reader's answer: true for every owner, never a member), `pending_card` and
  `preview`. On people's list only (the store's `facts`), `messages`,
  `releases` and `participants` (`[{id, name}]`, first to write first);
  the agent's list has none of them.
  """
  @spec listed_json(map(), integer(), boolean(), keyword()) :: Jason.OrderedObject.t()
  def listed_json(listed, now_ms, needs_you?, opts \\ []) do
    # `card_facts: false` (a builder's list): no pending flag and no card
    # state in the preview.
    facts? = Keyword.get(opts, :card_facts, true)

    preview =
      case {listed.preview, facts?} do
        {nil, _} -> nil
        {p, true} -> p
        {p, false} -> %{p | card_state: nil}
      end

    facts =
      case Map.get(listed, :facts) do
        nil ->
          []

        f ->
          [
            {"messages", f.messages},
            {"releases", f.releases},
            {"participants", Enum.map(f.participants, &object([{"id", &1.user_id}, {"name", &1.name}]))}
          ]
      end

    object(
      thread_fields(listed.thread, listed.unread, now_ms) ++
        [
          {"needs_you", needs_you? and listed.pending},
          {"pending_card", facts? and listed.pending},
          {"preview", preview && preview_json(preview)}
        ] ++ facts ++ pinned_json(Map.get(listed, :pinned)) ++ record_field(Keyword.get(opts, :record))
    )
  end

  @doc """
  A thread a search found (docs/api.md, "Finding threads"): its
  list row (`listed_json/4`, with its `record`), then where it matched
  (`matched_in`), its title and its summary as parts (`summary_parts`
  null: no summary), and its matched questions, each `{text, parts}`.
  Parts are plain, marked, plain, ...: never HTML.
  """
  @spec found_json(Jason.OrderedObject.t(), Aveline.Chat.ThreadSearch.Rules.Found.t()) :: Jason.OrderedObject.t()
  def found_json(%Jason.OrderedObject{values: values}, found) do
    object(
      values ++
        [
          {"matched_in", found.matched_in},
          {"title_parts", found.title},
          {"summary_parts", found.summary},
          {"matched_questions",
           Enum.map(found.questions, &object([{"text", Aveline.Docs.SearchRules.plain(&1)}, {"parts", &1}]))}
        ]
    )
  end

  @doc """
  A message a search found in a thread (docs/api.md, "Searching
  everything"): `{id, kind, author, at_ms, aside, text, parts}` for
  people (`author` as a message's is); `{id, agent, name, at_ms, text,
  parts}` for an agent. `parts` are the words around the match, plain,
  marked, plain, ...; `text`, the same words plain. Never HTML.
  """
  @spec found_message_json(map(), [String.t()], :people | :agent) :: Jason.OrderedObject.t()
  def found_message_json(message, parts, :people) do
    object([
      {"id", message.id},
      {"kind", message.kind},
      {"author", author_json(message)},
      {"at_ms", message.inserted_ms},
      {"aside", Map.get(message, :aside, false)},
      {"text", Aveline.Docs.SearchRules.plain(parts)},
      {"parts", parts}
    ])
  end

  def found_message_json(message, parts, :agent) do
    {agent, name} =
      case message.author do
        :agent -> {true, agent_name(message)}
        %{name: name} -> {false, name}
      end

    object([
      {"id", message.id},
      {"agent", agent},
      {"name", name},
      {"at_ms", message.inserted_ms},
      {"text", Aveline.Docs.SearchRules.plain(parts)},
      {"parts", parts}
    ])
  end

  # A list that says each thread's record passes `record: {record | nil}`
  # (the agent's list); one that does not has no such field.
  defp record_field({record}), do: [{"record", record_json(record)}]
  defp record_field(nil), do: []

  # The reader's own pin, on people's list only (the agent's has none).
  defp pinned_json(nil), do: []
  defp pinned_json(pinned), do: [{"pinned", pinned}]

  @doc "`{agent, author_id, name, text, images, card}`: `card` is the card's state for a card or an answer."
  @spec preview_json(map()) :: Jason.OrderedObject.t()
  def preview_json(p) do
    object([
      {"agent", p.agent},
      {"author_id", p.user_id},
      {"name", p.name},
      # A reference the list's SQL read raw: its bare slug (a live line's
      # words come titled, from `preview_of/1`).
      {"text", Rules.preview_words(p.text)},
      {"images", p.images},
      {"card", p.card_state}
    ])
  end

  @doc """
  A message's preview, as the list's SQL makes it, for the live line that
  moves a thread up the list. A status line is no preview.
  """
  @spec preview_of(map()) :: map() | nil
  def preview_of(message) do
    {agent, user_id, name} =
      case message.author do
        :agent -> {true, nil, agent_name(message)}
        %{user_id: id, name: name} -> {false, id, name}
      end

    images = length(message.images)
    titles = Map.new(Map.get(message, :links, []), &{{&1.kind, &1.key}, &1.title})

    words =
      Aveline.Chat.Text.slice(Rules.preview_words(message.body, titles), 0, preview_chars())

    preview =
      &%{agent: agent, user_id: user_id, name: name, text: &1, images: images, card_state: &2}

    case {message.kind, message.card, Map.get(message, :answer_of)} do
      {"status", _, _} -> nil
      {"handover", _, _} -> nil
      {"move", _, _} -> nil
      {"approval", %{} = card, _} -> preview.(card.title, card.state)
      {"answer", _, %{} = of} -> preview.(words, of.card && of.card.state)
      _ -> preview.(words, nil)
    end
  end

  # An agent's author: its name (a builder's, else "Agent"), and which
  # agent (`agent_id`: null for the deployer) so a page tells two apart.
  defp author_json(%{author: :agent} = message),
    do:
      object([
        {"kind", "agent"},
        {"id", nil},
        {"name", agent_name(message)},
        {"role", nil},
        {"agent_id", agent_id(message)}
        | writer_fields(Map.get(message, :writer))
      ])

  defp author_json(%{author: %{user_id: id, name: name, role: role}}),
    do:
      object([
        {"kind", "user"},
        {"id", id},
        {"name", name},
        {"role", Rules.role_from_string(role)}
      ])

  defp card_json(nil), do: nil

  defp card_json(card) do
    object([
      {"title", card.title},
      {"ref", card.ref},
      {"state", card.state},
      {"answered_by", card.answered_by_name},
      {"answered_by_id", card.answered_by_id},
      {"answered_role", Rules.role_from_string(card.answered_role)},
      {"answered_at_ms", card.answered_ms},
      {"withdrawn_at_ms", card.withdrawn_ms},
      {"deploy", Aveline.Releases.Rules.deploy_sha(card.ref) != nil},
      {"live_in", Map.get(card, :live_in)}
    ])
  end

  defp image_json(image) do
    object([
      {"id", image.id},
      {"url", image.url},
      {"type", image.content_type},
      {"size", image.size},
      {"width", image.width},
      {"height", image.height}
    ])
  end

  @doc """
  A message's reactions, as people read them: `[{reaction, count, by}]`,
  in the set's order (`Aveline.Chat.Rules.reactions/0`), only the kinds left
  at least once; `by` is `[{id, name}]`, oldest first. Never on the
  agent's wire.
  """
  @spec reactions_json([map()]) :: [Jason.OrderedObject.t()]
  def reactions_json(reactions) do
    grouped = Enum.group_by(reactions, & &1.reaction)

    for {key, _, _} <- Rules.reactions(), people = Map.get(grouped, key), people != nil do
      object([
        {"reaction", key},
        {"count", length(people)},
        {"by", Enum.map(people, &object([{"id", &1.user_id}, {"name", &1.name}]))}
      ])
    end
  end

  @doc "The reaction set for the client: `[{reaction, glyph, label}]`."
  @spec reaction_kinds_json() :: [Jason.OrderedObject.t()]
  def reaction_kinds_json do
    Enum.map(Rules.reactions(), fn {key, glyph, label} ->
      object([{"reaction", key}, {"glyph", glyph}, {"label", label}])
    end)
  end

  @doc """
  A message as the people's client reads it. `client_ref` echoes the
  sender's own optimistic id on the copy that answers its send (and on the
  broadcast of it), so its tab swaps the pending one for the real.
  `aside` (it tags someone: never the agent's), `tags` (`[{id, name,
  written}]`: whom, their name now, and the tag as written) and
  `reactions` are people's alone. `refs` (`[{id, title}]`) are the
  threads its words reference (`#12`) that exist, each titled as it is
  now (docs/api.md, "Thread references").
  """
  @spec message_json(map(), String.t() | nil) :: Jason.OrderedObject.t()
  def message_json(message, client_ref) do
    message_json_(message, client_ref)
  end

  @doc """
  A reference to a doc, a view or a saved query that exists, as people's
  client draws it (docs/workshop.md, "Docs in the chat"): `{kind, key,
  title}`, the title as it is now.
  """
  @spec link_json(map()) :: Jason.OrderedObject.t()
  def link_json(%{kind: kind, key: key, title: title}),
    do: object([{"kind", kind}, {"key", key}, {"title", title}])

  @doc """
  `{variants, pages, cells: [{variant, page, image_id}], ask}`, or null.
  `ask` is `pick` or `look` (what the grid asks of who sees it).
  """
  @spec grid_json(map() | nil) :: Jason.OrderedObject.t() | nil
  def grid_json(nil), do: nil

  def grid_json(g) do
    object([
      {"variants", g.variants},
      {"pages", g.pages},
      {"cells",
       Enum.map(
         g.cells,
         &object([{"variant", &1.variant}, {"page", &1.page}, {"image_id", &1.file_id}])
       )},
      {"ask", Aveline.Chat.Grids.Rules.ask_word(Map.get(g, :ask, :pick))}
    ])
  end

  @doc """
  A person's review of a mock grid as people's client draws it
  (docs/api.md, "A review of a grid"): `{grid_message_id, comment, items:
  [{variant, page, variant_name, page_name, image, picked, note}], ask}`; null
  for a message that carries none. `grid_message_id` is null once the
  grid's message is gone, and an item's `image` (`{id, url, type, size,
  width, height}`) once its file is: the names and the note stay.
  """
  @spec review_json(map() | nil) :: Jason.OrderedObject.t() | nil
  def review_json(nil), do: nil

  def review_json(review) do
    object([
      {"grid_message_id", review.grid_message_id},
      {"comment", review.comment},
      {"items",
       Enum.map(review.items, fn item ->
         object([
           {"variant", item.variant},
           {"page", item.page},
           {"variant_name", item.variant_name},
           {"page_name", item.page_name},
           {"image", item.image && image_json(item.image)},
           {"picked", item.picked},
           {"note", item.note}
         ])
       end)},
      {"ask", Aveline.Chat.Grids.Rules.ask_word(Map.get(review, :ask, :pick))}
    ])
  end

  # A review for the agent: the structure beside the line's plain `text`
  # (docs/api.md, "A review of a grid"): each item's cell by index and by
  # name, its file's id (null once the file is gone), picked, the note.
  # The same shape whatever the grid asked: of one that asked only for a
  # look every item is `picked: false`, and the text's first line says so.
  defp agent_review_json(review) do
    object([
      {"grid_message_id", review.grid_message_id},
      {"items",
       Enum.map(review.items, fn item ->
         object([
           {"variant", item.variant},
           {"page", item.page},
           {"variant_name", item.variant_name},
           {"page_name", item.page_name},
           {"file_id", item.file_id},
           {"picked", item.picked},
           {"note", item.note}
         ])
       end)},
      {"comment", review.comment}
    ])
  end

  @doc """
  A form as people's client draws it: `{id, intro, questions: [{header,
  question, multi, options: [{label, description, recommended}]}], state,
  answers: [{choices, other, skipped}] | null, answered_at_ms, answered_by:
  {name, role} | null}`; null for a
  message that carries none.
  """
  @spec form_json(map() | nil, map()) :: Jason.OrderedObject.t() | nil
  def form_json(nil, _message), do: nil

  def form_json(form, _message) do
    object([
      {"id", form.id},
      {"intro", form.intro},
      {"questions",
       Enum.map(form.questions, fn q ->
         object([
           {"header", q.header},
           {"question", q.question},
           {"multi", q.multi},
           {"options",
            Enum.map(
              q.options,
              &object([
                {"label", &1.label},
                {"description", &1.description},
                {"recommended", &1.recommended}
              ])
            )}
         ])
       end)},
      {"state", form.state},
      {"answers", form.answers && Enum.map(form.answers, &answer_json/1)},
      {"answered_at_ms", form.answered_ms},
      {"answered_by",
       form.answered_by &&
         object([
           {"name", form.answered_by.name},
           {"role", Rules.role_from_string(form.answered_by.role)}
         ])}
    ])
  end

  defp answer_json(a),
    do: object([{"choices", a.choices}, {"other", a.other}, {"skipped", a.skipped}])

  @doc """
  A doc's change recorded against a thread, as people's client draws it
  (a quiet line, not a message): `{id, thread_id, after_id, doc: {slug,
  title}, change, why, by: {kind, name, agent_key_id, for}, changes,
  at_ms, updated_ms}`; `title` null when the doc is gone.
  """
  @spec doc_event_json(map()) :: Jason.OrderedObject.t()
  def doc_event_json(e) do
    object([
      {"id", e.id},
      {"thread_id", e.thread_id},
      {"after_id", e.after_id},
      {"doc", object([{"slug", e.slug}, {"title", e.title}])},
      {"change", e.change},
      {"why", e.why},
      {"by",
       object([
         {"kind", e.by.kind},
         {"name", e.by.name},
         {"agent_key_id", e.by.agent_key_id},
         {"for", e.by.for && object([{"id", e.by.for.id}, {"name", e.by.for.name}])}
       ])},
      {"changes", e.changes},
      {"at_ms", e.at_ms},
      {"updated_ms", e.updated_ms}
    ])
  end

  @doc """
  An agent's search recorded against a thread, as people's client draws
  it (a quiet line, not a message): `{id, thread_id, after_id, q, in,
  found, by: {kind, name, agent_key_id, for}, at_ms}`; `in` is
  `threads`, `docs` or `questions`.
  """
  @spec search_event_json(map()) :: Jason.OrderedObject.t()
  def search_event_json(s) do
    object([
      {"id", s.id},
      {"thread_id", s.thread_id},
      {"after_id", s.after_id},
      {"q", s.q},
      {"in", s.place},
      {"found", s.found},
      {"by",
       object([
         {"kind", s.by.kind},
         {"name", s.by.name},
         {"agent_key_id", s.by.agent_key_id},
         {"for", s.by.for && object([{"id", s.by.for.id}, {"name", s.by.for.name}])}
       ])},
      {"at_ms", s.at_ms}
    ])
  end

  defp message_json_(message, client_ref) do
    of = Map.get(message, :answer_of)

    object([
      {"id", message.id},
      {"thread_id", message.thread_id},
      {"kind", message.kind},
      {"author", author_json(message)},
      {"body", message.body},
      {"replies", message.replies},
      {"card", card_json(message.card)},
      {"answer_of", of && of.id},
      {"images", Enum.map(message.images, &image_json/1)},
      {"at_ms", message.inserted_ms},
      {"client_ref", client_ref},
      {"aside", Map.get(message, :aside, false)},
      {"tags",
       Enum.map(
         Map.get(message, :tags, []),
         &object([{"id", &1.user_id}, {"name", &1.name}, {"written", &1.written}])
       )},
      {"reactions", reactions_json(Map.get(message, :reactions, []))},
      {"refs", Enum.map(Map.get(message, :refs, []), &object([{"id", &1.id}, {"title", &1.title}]))},
      {"links", Enum.map(Map.get(message, :links, []), &link_json/1)},
      # A form the agent asked with this message, or the form this
      # person's message answers (docs/workshop.md, "Questions in the chat").
      {"form", form_json(Map.get(message, :form), message)},
      {"answers_to", Map.get(message, :answers_form) && message.answers_form.id},
      # Its images as a grid (docs/workshop.md, "Mock grids"): the
      # variants, the pages and which image stands in each cell.
      {"grid", grid_json(Map.get(message, :grid))},
      {"handover_ref", Map.get(message, :handover_ref)},
      # A person's review of a grid, carried by this message (docs/api.md,
      # "A review of a grid"): which cells, picked or noted, and a comment.
      {"review", review_json(Map.get(message, :review))},
      # The archive card drawn on this message (docs/api.md, "The archive
      # card"), and the card this person's message answered (its id).
      {"archive", archive_json(Map.get(message, :archive))},
      {"archive_tap", Map.get(message, :archive_tap) && message.archive_tap.id}
    ])
  end

  @doc """
  An archive card for people: its state, the message it stands on (`at`:
  a tap names it, so a tap on a card that changed since is refused), who
  asked and when, what the agent wrote (the summary and the questions, or
  what is still open), the releases recorded from the thread, and whose
  tap closed it. Never an approval: it has no ref and no `card` field.
  """
  @spec archive_json(map() | nil) :: Jason.OrderedObject.t() | nil
  def archive_json(nil), do: nil

  def archive_json(card) do
    object([
      {"id", card.id},
      {"state", card.state},
      {"at", card.message_id},
      {"asked_by", card.asked_by && object([{"id", card.asked_by.id}, {"name", card.asked_by.name || "Someone"}])},
      {"asked_ms", card.asked_ms},
      {"summary", card.summary},
      {"questions", card.questions},
      {"open", card.open},
      {"releases", card.releases},
      {"answered_by",
       card.answered_by &&
         object([
           {"id", card.answered_by.id},
           {"name", card.answered_by.name || "Someone"},
           {"role", card.answered_by.role}
         ])},
      {"closed_ms", card.closed_ms},
      {"thread_archived", card.thread_archived}
    ])
  end

  @doc """
  A thread's record for people and agents alike: when it was archived and
  by whom (`archived_by` null: with the bar's plain button), its summary
  and questions and who wrote them (`written`: a person, or an agent),
  the releases recorded from the thread and its count of messages.
  """
  @spec record_json(map() | nil) :: Jason.OrderedObject.t() | nil
  def record_json(nil), do: nil

  def record_json(record) do
    object([
      {"archived_ms", record.archived_ms},
      {"archived_by",
       record.archived_by && object([{"name", record.archived_by.name}, {"role", record.archived_by.role}])},
      {"summary", record.summary},
      {"questions", record.questions},
      {"written", written_json(record.written)},
      {"releases", record.releases},
      {"messages", record.messages}
    ])
  end

  defp written_json(nil), do: nil

  defp written_json(%{kind: "user"} = w),
    do: object([{"by", "person"}, {"name", w.name || "Someone"}, {"role", w.role}, {"at_ms", w.at_ms}])

  defp written_json(%{kind: "agent"} = w),
    do: object([{"by", "agent"}, {"name", agent_label()}, {"role", nil}, {"at_ms", w.at_ms}])

  # The archive card on the agent's lines (docs/agents.md, "The archive
  # card"): a person's "Archive?" is `archive_request`, the agent's own
  # card `archive_card`, a person's tap `archive_answer` (its `outcome`:
  # archived, kept or cancelled; archived_from_bar when the thread was
  # archived with its bar's button while the card waited). Only these
  # lines carry `archive`.
  defp agent_archive(%{archive_tap: %{} = card}),
    do:
      {"archive_answer",
       object([{"card_id", card.id}, {"outcome", ArchiveRules.outcome(card.state, card.answered_by != nil)}])}

  defp agent_archive(%{archive_asked: %{} = card, author: %{}}),
    do: {"archive_request", object([{"card_id", card.id}, {"state", card.state}])}

  defp agent_archive(%{archive: %{} = card, author: :agent}) do
    {"archive_card",
     object([
       {"card_id", card.id},
       {"state", card.state},
       {"summary", card.summary},
       {"questions", card.questions},
       {"open", card.open}
     ])}
  end

  defp agent_archive(_message), do: nil

  @doc """
  Approved, by an account that was an owner when it answered (the role
  stored on the row then, never who holds it now). Any owner's answer
  counts; which one answered is `answered_by`.
  """
  @spec approved_by_owner?(map()) :: boolean()
  def approved_by_owner?(card),
    do: card.state == "approved" and Rules.role_from_string(card.answered_role) == "owner"

  @doc """
  `GET agent/approvals/:id`: the card's facts and nothing else (no words
  of anyone's). nil for anything that is not a card.
  """
  @spec card_fact_json(map()) :: Jason.OrderedObject.t() | nil
  def card_fact_json(%{kind: "approval", card: %{} = card} = message) do
    answered_by =
      case card.answered_by_id do
        nil ->
          nil

        id ->
          object([
            {"id", id},
            {"name", card.answered_by_name},
            {"role_at_answer", Rules.role_from_string(card.answered_role)}
          ])
      end

    object([
      {"id", message.id},
      {"thread_id", message.thread_id},
      {"ref", card.ref},
      {"state", card.state},
      {"approved_by_owner", approved_by_owner?(card)},
      {"answered_by", answered_by},
      {"answered_at_ms", card.answered_ms},
      {"spent", card.spent_ms != nil},
      {"spent_at_ms", card.spent_ms},
      {"withdrawn", card.state == "withdrawn"},
      {"withdrawn_at_ms", card.withdrawn_ms},
      {"posted_by", writer_json(message)},
      {"posted_at_ms", message.inserted_ms}
    ])
  end

  def card_fact_json(_message), do: nil

  @doc """
  What the agent reads of an approval: the server's facts, never words.
  `approved_by_owner` is true only for a card an owner approved.
  """
  @spec approval_fact_json(map()) :: Jason.OrderedObject.t() | nil
  def approval_fact_json(%{card: %{} = card} = card_message) do
    object([
      {"message_id", card_message.id},
      {"ref", card.ref},
      {"title", card.title},
      {"state", card.state},
      {"approved_by_owner", approved_by_owner?(card)},
      {"answered_by", card.answered_by_name},
      {"answered_at_ms", card.answered_ms}
    ])
  end

  def approval_fact_json(_), do: nil

  @doc """
  A message as the agent reads it (inbox and threads): who wrote it and in
  what role, its thread, its words, its file ids, and for an answer the
  card's verified outcome; `ref` a handover's ref (else null) and `agent`
  which agent wrote it (`{id, name, kind}`; null for a person's). Never an
  aside (the store's agent reads leave them out), and nothing of tags or
  reactions. A person's review of a grid adds `review` (`{grid_message_id,
  items: [{variant, page, variant_name, page_name, file_id, picked, note}],
  comment}`) to its line, whose `text` says the same in plain words; no
  other line has the field.

  `card_facts: false` (a builder's reads): no approval object at all; a
  card is a plain line whose text is its title and its body.
  """
  @spec agent_message_json(map(), String.t(), keyword()) :: Jason.OrderedObject.t()
  def agent_message_json(message, thread_title, opts \\ []) do
    facts? = Keyword.get(opts, :card_facts, true)

    {author_kind, author_id, name, role} =
      case message.author do
        :agent -> {"agent", nil, agent_name(message), nil}
        %{user_id: id, name: name, role: role} -> {"user", id, name, Rules.role_from_string(role)}
      end

    approval =
      case {facts?, message.kind, Map.get(message, :answer_of)} do
        {true, "answer", %{} = card} -> approval_fact_json(card)
        {true, "approval", _} -> approval_fact_json(message)
        _ -> nil
      end

    text =
      case {facts?, message.kind, message.card} do
        {false, "approval", %{title: title}} ->
          title <> "\n\n" <> message.body

        _ ->
          message.body
      end

    # A form, and a person's answer to one, are the agent's to read as
    # such (docs/agent.md, "Questions in the chat"): `form` and
    # `form_answers` (never a card's `answer`).
    {kind, form} =
      case {Map.get(message, :form), Map.get(message, :answers_form)} do
        {%{} = f, _} -> {"form", agent_form_json(f, false)}
        {_, %{} = f} -> {"form_answers", agent_form_json(f, true)}
        _ -> {message.kind, nil}
      end

    {kind, archive} =
      case agent_archive(message) do
        {archive_kind, fields} when form == nil -> {archive_kind, [{"archive", fields}]}
        _ -> {kind, []}
      end

    object(
      [
        {"id", message.id},
        {"thread_id", message.thread_id},
        {"thread_title", thread_title},
        {"kind", kind},
        {"author", author_kind},
        {"author_id", author_id},
        {"name", name},
        {"role", role},
        {"text", text},
        {"replies", message.replies},
        {"file_ids", Enum.map(message.images, & &1.id)},
        {"approval", approval},
        {"at_ms", message.inserted_ms},
        {"ref", Map.get(message, :handover_ref)},
        {"agent", writer_json(message)}
      ] ++
        if(form, do: [{"form", form}], else: []) ++
        archive ++
        review_field(Map.get(message, :review)) ++ look_field(Map.get(message, :grid))
    )
  end

  # Only a grid that asks for a look says so on its line (`grid: {ask:
  # "look"}`): the agent that sent `ask` reads there that the server took
  # it (one from before the field posts the grid as a pick and says
  # nothing). A pick grid's line, as every other, is the bytes it was.
  defp look_field(%{ask: :look}), do: [{"grid", object([{"ask", "look"}])}]
  defp look_field(_), do: []

  # Only a review's line carries `review` (as only a form's carries
  # `form`): every other line is as it was, byte for byte.
  defp review_field(nil), do: []
  defp review_field(review), do: [{"review", agent_review_json(review)}]

  # A form for the agent: each question with what was chosen (an answers
  # line), or its state (the agent's own ask).
  defp agent_form_json(form, answers?) do
    questions =
      if answers? do
        form.questions
        |> Enum.zip(form.answers || [])
        |> Enum.map(fn {q, a} ->
          object([
            {"header", q.header},
            {"question", q.question},
            {"chosen", a.choices},
            {"other", a.other},
            {"skipped", a.skipped}
          ])
        end)
      else
        Enum.map(form.questions, &object([{"header", &1.header}, {"question", &1.question}]))
      end

    object([{"id", form.id}, {"state", form.state}, {"questions", questions}])
  end

  defp writer_json(%{author: :agent} = message) do
    fields =
      case Map.get(message, :agent) do
        %{id: id, name: name} -> [{"id", id}, {"name", name}, {"kind", "builder"}]
        _ -> [{"id", nil}, {"name", agent_label()}, {"kind", "deployer"}]
      end

    object(fields ++ writer_fields(Map.get(message, :writer)))
  end

  defp writer_json(_), do: nil

  @doc """
  Which agent wrote a line, for traceability (docs/api.md, "Who wrote
  it"): `agent_key_id` (the agent's row: a deployer's too, which the
  Workshop's wire calls `null`), `agent_kind`, the person who minted its
  key, `minted_by` (`{id, name}`; null for an operator's key or a person
  since gone), and whose agent it is, `for` (a builder's person; null for
  the deployer, which is the workspace's).
  """
  @spec writer_fields(map() | nil) :: [{String.t(), term()}]
  def writer_fields(%{id: id, kind: kind} = w),
    do: [
      {"agent_key_id", id},
      {"agent_kind", kind},
      {"minted_by", person_json(Map.get(w, :minted_by_id), Map.get(w, :minted_by_name))},
      {"for", person_json(Map.get(w, :for_id), Map.get(w, :for_name))}
    ]

  def writer_fields(_), do: [{"agent_key_id", nil}, {"agent_kind", nil}, {"minted_by", nil}, {"for", nil}]

  defp person_json(nil, _name), do: nil
  defp person_json(id, name), do: object([{"id", id}, {"name", name || "Someone"}])

  @doc "How an agent's words are signed when no builder wrote them: the deployer."
  @spec agent_label() :: String.t()
  def agent_label, do: "Agent"
end
