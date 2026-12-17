defmodule Aveline.Chat.Store.Broadcasts do
  @moduledoc """
  The PubSub topics and what is announced on them; the agents' inbox wake-up. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  alias Aveline.Chat.{Json, Scope}

  @type scope :: Scope.t()

  # ---------- Broadcasts ----------

  @doc "The socket topic of a workspace's lobby: `w:<workspace id>:lobby`."
  @spec lobby_topic(scope()) :: String.t()
  def lobby_topic(%Scope{workspace_id: id}), do: "w:" <> id <> ":lobby"

  @doc "The socket topic of a thread: `w:<workspace id>:t:<thread id>`."
  @spec thread_topic(scope(), integer()) :: String.t()
  def thread_topic(%Scope{workspace_id: id}, thread_id), do: "w:" <> id <> ":t:" <> Integer.to_string(thread_id)

  @doc "The PubSub topic that wakes this workspace's agents' waiting inbox reads."
  @spec inbox_topic(scope()) :: String.t()
  def inbox_topic(%Scope{workspace_id: id}), do: "inbox:" <> id

  @doc "The PubSub topic of one reader's own lobby channels in this workspace."
  @spec reader_topic(scope(), String.t()) :: String.t()
  def reader_topic(%Scope{workspace_id: id}, user_id), do: "reader:" <> id <> ":" <> user_id

  @doc """
  Say something across the cluster, inside this workspace only:
  `{:thread, id, event, payload}` on a thread's channel, `{:lobby,
  payload}` on every member's lobby, `{:online, payload}` there too, who is
  online, `:inbox` to wake its agents' waiting
  inbox reads, `{:reader, user_id, event, payload}` to one reader's own
  lobby channels. Payloads travel as plain maps.
  """
  @spec announce(scope(), term()) :: :ok
  def announce(scope, {:thread, thread_id, event, payload}) do
    Phoenix.Channel.Server.broadcast(Aveline.PubSub, thread_topic(scope, thread_id), event, Json.plain(payload))
    :ok
  end

  def announce(scope, {:lobby, payload}) do
    Phoenix.Channel.Server.broadcast(Aveline.PubSub, lobby_topic(scope), "activity", Json.plain(payload))
    :ok
  end

  def announce(scope, {:online, payload}) do
    Phoenix.Channel.Server.broadcast(Aveline.PubSub, lobby_topic(scope), "online", Json.plain(payload))
    :ok
  end

  def announce(scope, :inbox) do
    Phoenix.PubSub.broadcast(Aveline.PubSub, inbox_topic(scope), :aveline_inbox)
    :ok
  end

  def announce(scope, {:reader, user_id, event, payload}) do
    Phoenix.PubSub.broadcast(
      Aveline.PubSub,
      reader_topic(scope, user_id),
      {:aveline_reader, scope.workspace_id, event, Json.plain(payload)}
    )

    :ok
  end

  @spec subscribe_inbox(scope()) :: :ok
  def subscribe_inbox(scope), do: Phoenix.PubSub.subscribe(Aveline.PubSub, inbox_topic(scope))

  @doc "Stop listening and drop any wake-up already heard."
  @spec unsubscribe_inbox(scope()) :: :ok
  def unsubscribe_inbox(scope) do
    Phoenix.PubSub.unsubscribe(Aveline.PubSub, inbox_topic(scope))
    drain()
  end

  @doc "Wait for a wake-up, up to `ms`; any queued ones are drained."
  @spec await_inbox(non_neg_integer()) :: :ok
  def await_inbox(ms) do
    receive do
      :aveline_inbox -> drain()
    after
      ms -> :ok
    end
  end

  defp drain do
    receive do
      :aveline_inbox -> drain()
    after
      0 -> :ok
    end
  end
end
