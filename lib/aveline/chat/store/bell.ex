defmodule Aveline.Chat.Store.Bell do
  @moduledoc """
  The bell: the notes a person has not read, and marking them. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  # ---------- The bell ----------

  # A thread's news for one reader in this workspace: the agent's newest
  # text or card; the newest aside by someone else that tags the reader (a
  # note); and the newest reaction by someone else on a text the reader
  # wrote. The entry is the newest of the three by its moment.
  @mine_reacted "FROM reactions y JOIN messages n ON n.workspace_id = y.workspace_id AND n.id = y.message_id " <>
                  "WHERE y.workspace_id = t.workspace_id AND n.thread_id = t.id AND n.user_id = u.id " <>
                  "AND n.kind = 'text' AND y.user_id <> u.id"

  @bell_news """
  FROM threads t
  JOIN memberships mb ON mb.workspace_id = t.workspace_id AND mb.user_id = $1::text::uuid
  JOIN users u ON u.id = mb.user_id
  LEFT JOIN reads r ON r.workspace_id = t.workspace_id AND r.user_id = u.id AND r.thread_id = t.id
  LEFT JOIN LATERAL (
    SELECT m.id, m.kind, m.inserted_at, m.approval_state, m.body, m.approval_title FROM messages m
     WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND m.author_kind = 'agent'
       AND m.kind IN ('text', 'approval')
     ORDER BY m.id DESC LIMIT 1
  ) agent ON true
  LEFT JOIN LATERAL (
    SELECT m.id, m.inserted_at, m.user_id, m.body FROM messages m
      JOIN aside_tags g ON g.workspace_id = m.workspace_id AND g.message_id = m.id AND g.user_id = u.id
     WHERE m.workspace_id = t.workspace_id AND m.thread_id = t.id AND m.aside AND m.user_id IS DISTINCT FROM u.id
     ORDER BY m.id DESC LIMIT 1
  ) note ON true
  LEFT JOIN LATERAL (
    SELECT y.inserted_at, y.user_id, y.reaction, n.body #{@mine_reacted}
     ORDER BY y.inserted_at DESC LIMIT 1
  ) rx ON true
  LEFT JOIN LATERAL (
    SELECT count(DISTINCT y.user_id) AS people, count(DISTINCT y.message_id) AS messages
      #{@mine_reacted} AND y.inserted_at >= coalesce(r.reactions_seen_at, '-infinity'::timestamp)
  ) fresh ON true
  CROSS JOIN LATERAL (
    SELECT (note.id IS NOT NULL AND (agent.id IS NULL OR note.id > agent.id)) AS is_note,
           GREATEST(agent.id, note.id) AS id
  ) newest
  CROSS JOIN LATERAL (
    SELECT rx.inserted_at IS NOT NULL
           AND rx.inserted_at >= coalesce(CASE WHEN newest.is_note THEN note.inserted_at ELSE agent.inserted_at END,
                                          '-infinity'::timestamp) AS is_rx,
           ((newest.id > coalesce(r.last_read_message_id, 0)) IS TRUE OR fresh.people > 0) AS unread
  ) what
  WHERE t.workspace_id = $W
    AND (newest.id IS NOT NULL OR rx.inserted_at IS NOT NULL)
    AND (t.archived_at IS NULL
         OR (mb.role = 'owner' AND agent.approval_state = 'pending')
         OR note.id > coalesce(r.last_read_message_id, 0)
         OR fresh.people > 0)
  """

  @bell_at "(extract(epoch from CASE WHEN what.is_rx THEN rx.inserted_at WHEN newest.is_note THEN note.inserted_at ELSE agent.inserted_at END) * 1000)::bigint"

  @bell_cols "t.id, t.title, #{@bell_at}, " <>
               "NOT what.is_rx AND NOT newest.is_note AND agent.kind = 'approval' AND agent.approval_state IS NOT DISTINCT FROM 'pending', " <>
               "what.unread, " <>
               "CASE WHEN newest.is_note AND NOT what.is_rx THEN coalesce((SELECT w.username FROM users w WHERE w.id = note.user_id), 'Someone') END, " <>
               "CASE WHEN what.is_rx THEN coalesce((SELECT w.username FROM users w WHERE w.id = rx.user_id), 'Someone') END, " <>
               "CASE WHEN what.is_rx THEN rx.user_id::text WHEN newest.is_note THEN note.user_id::text END, " <>
               "rx.reaction, fresh.people, fresh.messages, " <>
               "CASE WHEN what.is_rx THEN left(rx.body, 600) WHEN newest.is_note THEN left(note.body, 600) " <>
               "WHEN agent.kind = 'approval' THEN agent.approval_title ELSE left(agent.body, 600) END"

  @doc """
  The bell's entries for a member of this workspace, newest first, older
  than `before_ms` (0: now), at most `limit`. Nothing for an account that
  holds no role here.
  """
  @spec bell_notes(scope(), String.t(), non_neg_integer(), pos_integer()) :: [map()]
  def bell_notes(scope, user_id, before_ms, limit) do
    query!(
      scope,
      "SELECT #{@bell_cols} " <>
        @bell_news <>
        " AND ($2::bigint = 0 OR #{@bell_at} < $2::bigint) ORDER BY #{@bell_at} DESC, t.id DESC LIMIT $3",
      [user_id, before_ms, limit]
    ).rows
    |> Enum.map(&bell_row/1)
  end

  defp bell_row([id, title, ms, approval, unread, note_by, reacted_by, by_id, reaction, people, msgs, words]) do
    %{
      thread_id: id,
      title: title,
      latest_ms: ms,
      approval: approval == true,
      unread: unread,
      note_by: note_by,
      reacted_by: reacted_by,
      by_id: by_id,
      reaction: reacted_by && reaction,
      reactors: max(people || 0, 1),
      reacted_messages: max(msgs || 0, 1),
      words: words || ""
    }
  end

  @doc "How many threads of this workspace have news for the member (0 for no role)."
  @spec bell_unread(scope(), String.t()) :: non_neg_integer()
  def bell_unread(scope, user_id) do
    [[n]] = query!(scope, "SELECT count(*) " <> @bell_news <> " AND what.unread", [user_id]).rows
    n
  end

  @doc """
  Mark a thread read up to its newest message at or before `at_ms`, and
  its reactions on the reader's texts seen up to the same moment.
  """
  @spec bell_mark(scope(), String.t(), integer(), integer()) :: :ok
  def bell_mark(scope, user_id, thread_id, at_ms) do
    case query!(
           scope,
           "SELECT max(id) FROM messages WHERE workspace_id = $W AND thread_id = $1 " <>
             "AND inserted_at < (to_timestamp(($2::bigint + 1)::double precision / 1000) AT TIME ZONE 'UTC')",
           [thread_id, at_ms]
         ).rows do
      [[id]] when is_integer(id) -> Aveline.Chat.Store.Reads.mark_read(scope, user_id, thread_id, id, at_ms + 1)
      _ -> :ok
    end
  end
end
