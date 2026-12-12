defmodule Aveline.Chat.Store.Reactions do
  @moduledoc """
  Reactions on messages. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  @doc """
  One person's reaction on a message, on or off: taken back when it is
  there, else left. `:added` or `:removed`.
  """
  @spec toggle_reaction(scope(), integer(), String.t(), String.t()) :: :added | :removed
  def toggle_reaction(scope, message_id, user_id, reaction) do
    case query!(
           scope,
           "WITH gone AS (DELETE FROM reactions WHERE workspace_id = $W AND message_id = $1 " <>
             "AND user_id = $2::text::uuid AND reaction = $3 RETURNING 1) " <>
             "INSERT INTO reactions (workspace_id, message_id, user_id, reaction, inserted_at) " <>
             "SELECT $W, $1, $2::text::uuid, $3, (clock_timestamp() AT TIME ZONE 'UTC') " <>
             "WHERE NOT EXISTS (SELECT 1 FROM gone) ON CONFLICT DO NOTHING RETURNING 1",
           [message_id, user_id, reaction]
         ).num_rows do
      1 -> :added
      _ -> :removed
    end
  end
end
