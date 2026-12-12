defmodule Aveline.Chat.Store.Presence do
  @moduledoc """
  When an agent's loop last checked in. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  # ---------- Presence ----------

  @doc "An agent's loop checked in now (`Aveline.Chat.Presence` throttles the calls)."
  @spec put_seen(scope(), String.t()) :: :ok
  def put_seen(scope, key) when is_binary(key) do
    query!(
      scope,
      "INSERT INTO presence (workspace_id, key, seen_at) VALUES ($W, $1, (now() AT TIME ZONE 'UTC')) " <>
        "ON CONFLICT (workspace_id, key) DO UPDATE SET seen_at = EXCLUDED.seen_at",
      [key]
    )

    :ok
  end

  @doc "When an agent last checked in, in epoch ms, or nil."
  @spec seen_ms(scope(), String.t()) :: integer() | nil
  def seen_ms(scope, key) when is_binary(key) do
    case query!(
           scope,
           "SELECT (extract(epoch from seen_at) * 1000)::bigint FROM presence WHERE workspace_id = $W AND key = $1",
           [key]
         ).rows do
      [[ms]] -> ms
      _ -> nil
    end
  end
end
