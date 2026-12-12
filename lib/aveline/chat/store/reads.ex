defmodule Aveline.Chat.Store.Reads do
  @moduledoc """
  Read marks: a reader's mark in a thread, moved forward only. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  @doc "Move the reader's mark in a thread forward to a message id (never back)."
  @spec mark_read(scope(), String.t(), integer(), integer()) :: :ok
  def mark_read(scope, user_id, thread_id, message_id), do: mark_read(scope, user_id, thread_id, message_id, nil)

  @doc """
  The reader's mark: the message id only moves forward, and so does the
  moment they saw the reactions on their texts (`seen_ms`, epoch ms,
  exclusive; nil: now).
  """
  @spec mark_read(scope(), String.t(), integer(), integer(), integer() | nil) :: :ok
  def mark_read(scope, user_id, thread_id, message_id, seen_ms) do
    query!(
      scope,
      "INSERT INTO reads (workspace_id, user_id, thread_id, last_read_message_id, reactions_seen_at) " <>
        "VALUES ($W, $1::text::uuid, $2, $3, coalesce(to_timestamp($4::double precision / 1000) AT TIME ZONE 'UTC', " <>
        "(clock_timestamp() AT TIME ZONE 'UTC'))) " <>
        "ON CONFLICT (workspace_id, user_id, thread_id) DO UPDATE SET last_read_message_id = " <>
        "GREATEST(reads.last_read_message_id, EXCLUDED.last_read_message_id), " <>
        "reactions_seen_at = GREATEST(reads.reactions_seen_at, EXCLUDED.reactions_seen_at)",
      [user_id, thread_id, message_id, seen_ms]
    )

    :ok
  end
end
