defmodule Aveline.Chat.Store.Messages do
  @moduledoc """
  A thread's messages: reading them (hydrated with names, tags, reactions, links), the agent's inbox, posting (within the budgets, in one transaction) and the budgets' usage. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3, names: 1]

  alias Aveline.Chat.{Rules, Scope}
  alias Aveline.Repo

  @type scope :: Scope.t()

  @active_agent Aveline.Chat.Store.active_agent_sql()
  @agent_name Aveline.Chat.Store.agent_name_sql()

  # ---------- Messages ----------

  @message_cols """
  m.id, m.thread_id, m.author_kind, m.user_id::text, m.author_role,
  m.kind, m.body, m.replies, m.approval_title, m.approval_ref, m.approval_state,
  (extract(epoch from m.answered_at) * 1000)::bigint, m.answer_of,
  (extract(epoch from m.inserted_at) * 1000)::bigint, m.answered_by::text, m.answered_role,
  (extract(epoch from m.spent_at) * 1000)::bigint,
  (extract(epoch from m.withdrawn_at) * 1000)::bigint,
  (SELECT r.version FROM releases r
    WHERE r.workspace_id = m.workspace_id AND m.approval_state = 'approved' AND m.approval_ref LIKE 'deploy-%'
      AND r.sha = substr(m.approval_ref, 8)
    ORDER BY r.number LIMIT 1),
  m.aside, m.agent_id,
  (SELECT a.kind FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id),
  (SELECT #{@agent_name} FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id),
  (SELECT a.minted_by::text FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id),
  m.handover_ref,
  (SELECT a.user_id::text FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.agent_id)
  """

  @doc """
  A thread's messages before `before` (0: the newest), at most `limit`,
  oldest first. With `agent: true`, only what the agent may read: never an
  aside.
  """
  @spec messages(scope(), integer(), integer(), pos_integer(), keyword()) :: [map()]
  def messages(scope, thread_id, before, limit, opts \\ []) do
    hide =
      if(opts[:agent], do: " AND NOT m.aside", else: "") <>
        if opts[:no_answers], do: " AND m.kind <> 'answer'", else: ""

    rows =
      if before > 0 do
        query!(
          scope,
          "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1 " <>
            "AND m.id < $2#{hide} ORDER BY m.id DESC LIMIT $3",
          [thread_id, before, limit]
        ).rows
      else
        query!(
          scope,
          "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1#{hide} " <>
            "ORDER BY m.id DESC LIMIT $2",
          [thread_id, limit]
        ).rows
      end

    hydrate(scope, Enum.reverse(rows))
  end

  @doc """
  The page of a thread around message `id`: the `half` messages up to
  and with it and the `half` after it, oldest first, with whether older
  and newer ones are left: `%{messages, older, newer}`, or nil when the
  thread has no such message.
  """
  @spec around(scope(), integer(), integer(), pos_integer()) :: map() | nil
  def around(scope, thread_id, id, half) do
    upto =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1 " <>
          "AND m.id <= $2 ORDER BY m.id DESC LIMIT $3",
        [thread_id, id, half + 1]
      ).rows

    case upto do
      [[^id | _] | _] ->
        later = after_rows(scope, thread_id, id, half + 1)

        %{
          messages: hydrate(scope, Enum.reverse(Enum.take(upto, half)) ++ Enum.take(later, half)),
          older: length(upto) > half,
          newer: length(later) > half
        }

      _ ->
        nil
    end
  end

  @doc "A thread's messages after `id`, oldest first, at most `limit`, and whether newer ones are left: `{messages, newer}`."
  @spec later(scope(), integer(), integer(), pos_integer()) :: {[map()], boolean()}
  def later(scope, thread_id, id, limit) do
    rows = after_rows(scope, thread_id, id, limit + 1)
    {hydrate(scope, Enum.take(rows, limit)), length(rows) > limit}
  end

  defp after_rows(scope, thread_id, id, limit) do
    query!(
      scope,
      "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.thread_id = $1 " <>
        "AND m.id > $2 ORDER BY m.id LIMIT $3",
      [thread_id, id, limit]
    ).rows
  end

  @doc "The messages of the workspace with these ids, hydrated, by id: `%{id => message}`."
  @spec by_ids(scope(), [integer()]) :: %{integer() => map()}
  def by_ids(_scope, []), do: %{}

  def by_ids(scope, ids) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id = ANY($1::bigint[]) ORDER BY m.id",
        [ids]
      ).rows

    scope |> hydrate(rows) |> Map.new(&{&1.id, &1})
  end

  @doc "A message of the workspace, or nil."
  @spec message(scope(), integer()) :: map() | nil
  def message(scope, id) when is_integer(id) do
    case query!(scope, "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id = $1", [id]).rows do
      [row] -> scope |> hydrate([row]) |> hd()
      _ -> nil
    end
  end

  # Whose inbox person's message `m` is for: the builder it was routed to
  # when it was written, while that builder is still active, else the
  # deployer (null).
  @heard_by "(CASE WHEN m.routed THEN " <>
              "(SELECT a.id FROM agents a WHERE a.workspace_id = m.workspace_id AND a.id = m.routed_agent_id " <>
              "AND #{@active_agent}) " <>
              "ELSE (SELECT a.id FROM threads t JOIN agents a ON a.workspace_id = t.workspace_id AND a.id = t.agent_id " <>
              "WHERE t.workspace_id = m.workspace_id AND t.id = m.thread_id AND #{@active_agent}) END)"

  @doc """
  An agent's inbox in the workspace: the lines after the cursor that are
  its, oldest first, never an aside. `nil` is the deployer: people's texts
  that were for it when they were written, every owner's answer to a card,
  every builder's handover and every move of a thread to it. A builder's
  id: people's texts that were for it, and every move of a thread to it.
  """
  @spec inbox(scope(), integer(), pos_integer(), integer() | nil) :: [map()]
  def inbox(scope, cursor, limit, agent_id \\ nil)

  def inbox(scope, cursor, limit, nil) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id > $1 AND (" <>
          "(m.author_kind = 'user' AND NOT m.aside AND m.kind = 'text' AND #{@heard_by} IS NULL) " <>
          "OR (m.author_kind = 'user' AND NOT m.aside AND m.kind = 'answer') " <>
          "OR m.kind = 'handover' OR (m.kind = 'move' AND m.move_agent_id IS NULL)" <>
          ") ORDER BY m.id LIMIT $2",
        [cursor, limit]
      ).rows

    hydrate(scope, rows)
  end

  def inbox(scope, cursor, limit, agent_id) when is_integer(agent_id) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id > $1 AND (" <>
          "(m.author_kind = 'user' AND NOT m.aside AND m.kind = 'text' AND #{@heard_by} = $3) " <>
          "OR (m.kind = 'move' AND m.move_agent_id = $3 AND EXISTS " <>
          "(SELECT 1 FROM agents a WHERE a.workspace_id = $W AND a.id = $3 AND #{@active_agent}))" <>
          ") ORDER BY m.id LIMIT $2",
        [cursor, limit, agent_id]
      ).rows

    hydrate(scope, rows)
  end

  @doc "The approved card whose ref is `deploy-<sha>` (a ref is one card's), read as `message/2` reads it."
  @spec deploy_cards(scope(), String.t()) :: [map()]
  def deploy_cards(scope, sha) do
    rows =
      query!(
        scope,
        "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.kind = 'approval' " <>
          "AND m.approval_state = 'approved' AND m.approval_ref = $1",
        ["deploy-" <> sha]
      ).rows

    hydrate(scope, rows)
  end

  @doc "The newest message id the agent may read in the workspace (0 for none): never an aside's."
  @spec latest_id(scope()) :: non_neg_integer()
  def latest_id(scope) do
    [[id]] = query!(scope, "SELECT coalesce(max(id), 0) FROM messages WHERE workspace_id = $W AND NOT aside", []).rows
    id
  end

  # Rows to maps, each with its images (no bytes), its names and, for an
  # answer, the card it answers.
  defp hydrate(_scope, []), do: []

  defp hydrate(scope, rows) do
    raw = Enum.map(rows, &message_raw/1)
    ids = Enum.map(raw, & &1.id)
    base = Scope.api_base(scope) <> "/files/"

    images =
      query!(
        scope,
        "SELECT message_id, id, content_type, size, width, height FROM files " <>
          "WHERE workspace_id = $W AND message_id = ANY($1) ORDER BY id",
        [ids]
      ).rows
      |> Enum.group_by(&hd/1, fn [_, id, type, size, w, h] ->
        %{id: id, content_type: type, size: size, width: w, height: h, url: base <> Integer.to_string(id)}
      end)

    cards =
      case raw |> Enum.map(& &1.answer_of_id) |> Enum.reject(&is_nil/1) do
        [] ->
          []

        card_ids ->
          query!(scope, "SELECT #{@message_cols} FROM messages m WHERE m.workspace_id = $W AND m.id = ANY($1)", [
            card_ids
          ]).rows
          |> Enum.map(&message_raw/1)
      end

    named = names(Enum.flat_map(raw ++ cards, &people/1))

    cards =
      Map.new(cards, fn c ->
        {c.id, c |> named(named) |> Map.merge(%{images: [], tags: [], reactions: []})}
      end)

    tags = tags_of(scope, ids)
    reactions = reactions_of(scope, ids)
    referenced = Map.new(raw, fn m -> {m.id, refs_in(m)} end)

    titles =
      referenced
      |> Map.values()
      |> List.flatten()
      |> Enum.uniq()
      |> then(&Aveline.Chat.Store.Releases.thread_titles(scope, &1))

    forms = Aveline.Chat.Forms.Store.of_messages(scope, ids)
    grids = Aveline.Chat.Grids.Store.of_messages(scope, ids)
    reviews = Aveline.Chat.Reviews.Store.of_messages(scope, ids)
    archive_cards = Aveline.Chat.Archive.Store.of_messages(scope, ids)
    archive_on = Map.new(archive_cards, &{&1.message_id, &1})
    archive_asked = for c <- archive_cards, c.request_message_id, into: %{}, do: {c.request_message_id, c}
    archive_taps = for c <- archive_cards, c.answer_message_id, into: %{}, do: {c.answer_message_id, c}
    asked = Map.new(forms, &{&1.message_id, &1})
    answered = for f <- forms, f.answer_message_id, into: %{}, do: {f.answer_message_id, f}
    linked = Map.new(raw, fn m -> {m.id, links_in(m)} end)

    linked_titles =
      linked |> Map.values() |> List.flatten() |> Enum.uniq() |> then(&Aveline.Docs.Links.resolve(scope, &1))

    Enum.map(raw, fn m ->
      m
      |> named(named)
      |> Map.put(:images, Map.get(images, m.id, []))
      |> Map.put(:answer_of, m.answer_of_id && Map.get(cards, m.answer_of_id))
      |> Map.put(:tags, Map.get(tags, m.id, []))
      |> Map.put(:reactions, Map.get(reactions, m.id, []))
      |> Map.put(:refs, refs_of(Map.fetch!(referenced, m.id), titles))
      |> Map.put(:links, Aveline.Docs.Links.of(Map.fetch!(linked, m.id), linked_titles))
      |> Map.put(:form, Map.get(asked, m.id))
      |> Map.put(:grid, Map.get(grids, m.id))
      |> Map.put(:review, Map.get(reviews, m.id))
      |> Map.put(:answers_form, Map.get(answered, m.id))
      # The archive card drawn on this message, the one this person's
      # message asked for, and the one this person's message answered.
      |> Map.put(:archive, Map.get(archive_on, m.id))
      |> Map.put(:archive_asked, Map.get(archive_asked, m.id))
      |> Map.put(:archive_tap, Map.get(archive_taps, m.id))
    end)
  end

  # The docs and views a text references (`Aveline.Chat.Rules.links/1`).
  defp links_in(%{kind: "text", body: body}) when is_binary(body), do: Rules.links(body)
  defp links_in(_), do: []

  defp refs_in(%{kind: "text", body: body}) when is_binary(body), do: Rules.refs(body)
  defp refs_in(_), do: []

  defp refs_of(ids, titles) do
    for id <- ids, title = Map.get(titles, id), title != nil, do: %{id: id, title: title}
  end

  # Whom each message tags, with their names as they are now.
  defp tags_of(scope, ids) do
    query!(
      scope,
      "SELECT g.message_id, g.user_id::text, u.username, g.written FROM aside_tags g " <>
        "JOIN users u ON u.id = g.user_id WHERE g.workspace_id = $W AND g.message_id = ANY($1) " <>
        "ORDER BY g.message_id, u.username",
      [ids]
    ).rows
    |> Enum.group_by(&hd/1, fn [_, id, name, written] -> %{user_id: id, name: name, written: written} end)
  end

  # Each message's reactions, oldest first: `%{reaction, user_id, name}`.
  defp reactions_of(scope, ids) do
    query!(
      scope,
      "SELECT r.message_id, r.reaction, r.user_id::text, u.username FROM reactions r " <>
        "JOIN users u ON u.id = r.user_id WHERE r.workspace_id = $W AND r.message_id = ANY($1) " <>
        "ORDER BY r.message_id, r.inserted_at, u.username",
      [ids]
    ).rows
    |> Enum.group_by(&hd/1, fn [_, reaction, id, name] -> %{reaction: reaction, user_id: id, name: name} end)
  end

  defp people(m), do: Enum.reject([m.user_id, m.answered_by_id, m.minted_by_id, m.for_id], &is_nil/1)

  defp named(m, named) do
    author =
      if m.author_kind == "user",
        do: %{
          user_id: m.user_id,
          name: Aveline.Chat.Store.Threads.name_or_someone(named, m.user_id),
          role: m.author_role
        },
        else: :agent

    card = m.card && Map.put(m.card, :answered_by_name, m.answered_by_id && Map.get(named, m.answered_by_id))

    writer =
      m.writer &&
        m.writer
        |> Map.put(:minted_by_name, m.minted_by_id && Map.get(named, m.minted_by_id))
        |> Map.put(:for_name, m.for_id && Map.get(named, m.for_id))

    m
    |> Map.put(:author, author)
    |> Map.put(:card, card)
    |> Map.put(:writer, writer)
    |> Map.drop([:author_kind, :user_id, :author_role, :answered_by_id, :minted_by_id, :for_id])
  end

  defp message_raw([
         id,
         thread_id,
         author_kind,
         user_id,
         author_role,
         kind,
         body,
         replies,
         card_title,
         card_ref,
         card_state,
         answered_ms,
         answer_of,
         inserted_ms,
         answered_by_id,
         answered_role,
         spent_ms,
         withdrawn_ms,
         live_in,
         aside,
         agent_id,
         agent_kind,
         agent_name,
         minted_by_id,
         handover_ref,
         for_id
       ]) do
    %{
      id: id,
      thread_id: thread_id,
      author_kind: author_kind,
      user_id: user_id,
      author_role: author_role,
      answered_by_id: answered_by_id,
      minted_by_id: minted_by_id,
      for_id: for_id,
      kind: kind,
      body: body,
      replies: replies || [],
      card:
        card_state &&
          %{
            title: card_title,
            ref: card_ref,
            state: card_state,
            answered_ms: answered_ms,
            answered_by_id: answered_by_id,
            answered_role: answered_role,
            spent_ms: spent_ms,
            withdrawn_ms: withdrawn_ms,
            live_in: live_in
          },
      answer_of_id: answer_of,
      inserted_ms: inserted_ms,
      aside: aside == true,
      # A builder, as the Workshop's wire names one (`null`: the deployer).
      agent: agent_kind == "builder" && %{id: agent_id, name: agent_name},
      # Whichever agent wrote it, for traceability.
      writer:
        agent_id && %{id: agent_id, kind: agent_kind, name: agent_name, minted_by_id: minted_by_id, for_id: for_id},
      handover_ref: handover_ref
    }
    |> then(fn m -> if m.agent == false, do: %{m | agent: nil}, else: m end)
  end

  @doc """
  Write a message and its images in one transaction and move the thread's
  `last_message_at`; answers the message as read back. `draft` is a map:
  thread_id, user_id (nil: an agent), kind, body, replies, card (`{title,
  ref}` or nil), answer_of, uploads (`%{content_type, width, height,
  bytes}`, and `object_key` when `Aveline.Files.keep/4` put the bytes in
  the bucket: the row then names it and holds no bytes), and optionally tags, `agent_id` (the agent that writes it:
  every agent's line names its agent), `builder_id` (when that agent is a
  builder), `handover_ref` and `move_agent_id`.
  """
  @spec post(scope(), map()) :: map()
  def post(scope, draft) do
    {:ok, {id, file_ids}} =
      Repo.transaction(fn ->
        {title, ref, state} =
          case draft.card do
            {title, ref} -> {title, ref, "pending"}
            nil -> {nil, nil, nil}
          end

        tags = Map.get(draft, :tags, [])

        [[id]] =
          query!(
            scope,
            # A person's message is for the thread's owner as it is now; the
            # writer's role is the role they hold in this workspace now.
            "INSERT INTO messages (workspace_id, thread_id, author_kind, user_id, author_role, kind, body, replies, " <>
              "approval_title, approval_ref, approval_state, answer_of, aside, agent_id, handover_ref, " <>
              "routed, routed_agent_id, move_agent_id, inserted_at) " <>
              "VALUES ($W, $1, $2, $3::text::uuid, " <>
              "(SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $3::text::uuid), " <>
              "$4, $5, $6, $7, $8, $9, $10, $11, $12, $13, " <>
              "$3::text IS NOT NULL, CASE WHEN $3::text IS NOT NULL THEN " <>
              "(SELECT a.id FROM threads t JOIN agents a ON a.workspace_id = t.workspace_id AND a.id = t.agent_id " <>
              "WHERE t.workspace_id = $W AND t.id = $1 AND #{@active_agent}) END, $14, " <>
              "(now() AT TIME ZONE 'UTC')) RETURNING id",
            [
              draft.thread_id,
              if(draft.user_id, do: "user", else: "agent"),
              draft.user_id,
              draft.kind,
              draft.body,
              draft.replies,
              title,
              ref,
              state,
              draft.answer_of,
              tags != [],
              Map.get(draft, :agent_id),
              Map.get(draft, :handover_ref),
              Map.get(draft, :move_agent_id)
            ]
          ).rows

        for {user_id, written} <- tags do
          query!(
            scope,
            "INSERT INTO aside_tags (workspace_id, message_id, user_id, written) VALUES ($W, $1, $2::text::uuid, $3) " <>
              "ON CONFLICT DO NOTHING",
            [id, user_id, written]
          )
        end

        # Each file's id, in the order the uploads were sent (a grid's
        # cells name them by that position).
        file_ids =
          for upload <- draft.uploads do
            [[file_id]] =
              query!(
                scope,
                "INSERT INTO files (workspace_id, message_id, content_type, size, width, height, bytes, store, " <>
                  "object_key, sha256, inserted_at) VALUES ($W, $1, $2, $3, $4, $5, $6, $7, $8, $9, " <>
                  "(now() AT TIME ZONE 'UTC')) RETURNING id",
                [id, upload.content_type, byte_size(upload.bytes), upload.width, upload.height] ++
                  held(upload) ++ [:crypto.hash(:sha256, upload.bytes)]
              ).rows

            file_id
          end

        query!(
          scope,
          "UPDATE threads SET last_message_at = (now() AT TIME ZONE 'UTC') " <>
            "WHERE workspace_id = $W AND id = $1",
          [draft.thread_id]
        )

        # The docs its words mention, for each doc's "Mentioned in".
        if draft.kind == "text" and is_binary(draft.body),
          do: Aveline.Docs.Links.mentioned_in_message(scope, id, draft.thread_id, draft.body)

        {id, file_ids}
      end)

    scope |> message(id) |> Map.put(:sent_file_ids, file_ids)
  end

  # Where an image's bytes are: in the bucket when `Aveline.Files.keep/4`
  # put them there (the row names the object), else in the row.
  defp held(%{object_key: key}) when is_binary(key), do: [nil, "s3", key]
  defp held(%{bytes: bytes}), do: [bytes, "database", nil]

  # The advisory locks a post takes: the account's in this workspace, and
  # the workspace's store when it carries images.
  defp account_lock(scope, user_id), do: :erlang.phash2({:aveline_chat, scope.workspace_id, user_id})
  defp store_lock(scope), do: :erlang.phash2({:aveline_chat_store, scope.workspace_id})

  @doc """
  `post/2` under the budget, atomically: in one transaction, holding a
  lock for the account (and one for the workspace's store when it carries
  images), read its usage, ask `check` (`fn usage -> :ok | {:error,
  sentence}`) and only then write. `{:ok, message}`, `{:error, sentence}`,
  or `{:error, :gone}` (a builder no longer holds the thread).
  """
  @spec post_budgeted(scope(), map(), (map() -> :ok | {:error, String.t()})) ::
          {:ok, map()} | {:error, String.t() | :gone}
  def post_budgeted(scope, draft, check) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [account_lock(scope, draft.user_id)])
      if draft.uploads != [], do: Repo.query!("SELECT pg_advisory_xact_lock($1)", [store_lock(scope)])
      held_by_builder!(scope, draft)

      case check.(usage(scope, draft.user_id)) do
        :ok -> post(scope, draft)
        {:error, sentence} -> Repo.rollback(sentence)
      end
    end)
  end

  # A builder's message lands only while that builder is active and owns
  # the thread: checked in the write's own transaction, holding the rows.
  defp held_by_builder!(scope, draft) do
    case Map.get(draft, :builder_id) do
      nil ->
        :ok

      builder_id ->
        held =
          query!(
            scope,
            "SELECT 1 FROM threads t JOIN agents a ON a.workspace_id = t.workspace_id AND a.id = t.agent_id " <>
              "JOIN memberships ms ON ms.workspace_id = a.workspace_id AND ms.user_id = a.user_id " <>
              "WHERE t.workspace_id = $W AND t.id = $1 AND a.id = $2 AND a.revoked_at IS NULL FOR SHARE",
            [draft.thread_id, builder_id]
          ).num_rows == 1

        if not held, do: Repo.rollback(:gone)
        :ok
    end
  end

  @doc """
  An account's messages and image bytes in this workspace in the last day,
  and every image the workspace stores (`nil`: no account, only the
  store). Counted in Postgres, so every machine sees the same budget.
  """
  @spec usage(scope(), String.t() | nil) :: %{day_messages: integer(), day_bytes: integer(), total_bytes: integer()}
  def usage(scope, user_id) do
    [[total]] = query!(scope, "SELECT coalesce(sum(size), 0)::bigint FROM files WHERE workspace_id = $W", []).rows

    {messages, bytes} =
      if user_id in [nil, ""] do
        {0, 0}
      else
        [[m, b]] =
          query!(
            scope,
            "SELECT count(DISTINCT m.id), coalesce(sum(f.size), 0)::bigint FROM messages m " <>
              "LEFT JOIN files f ON f.workspace_id = m.workspace_id AND f.message_id = m.id " <>
              "WHERE m.workspace_id = $W AND m.user_id = $1::text::uuid " <>
              "AND m.inserted_at > (now() AT TIME ZONE 'UTC') - interval '1 day'",
            [user_id]
          ).rows

        {m, b}
      end

    %{day_messages: messages, day_bytes: bytes, total_bytes: total}
  end
end
