defmodule Aveline.Chat.LiveRules do
  @moduledoc """
  Pure: data in, data out. The decisions of a workspace's live channel
  (`AvelineWeb.WorkspaceChannel`; docs/api.md, "Live"): what a topic
  names, whether a `typing` sent up is relayed, whether one heard is
  pushed to this reader, and whether a leaving reader was still typing.
  The channel keeps the process plumbing (joining, the minute's recheck,
  the PubSub, the limiter) and asks here; the clock is its argument.
  """

  @typing_gap_ms 400
  @typing_quiet_ms 6_000

  @type topic :: :lobby | {:thread, pos_integer()}

  @doc "A topic's parts: `<workspace uuid>:lobby` or `<workspace uuid>:t:<thread id>`."
  @spec parse_topic(String.t()) :: {:ok, Ecto.UUID.t(), topic()} | :error
  def parse_topic(rest) do
    case String.split(rest, ":") do
      [id, "lobby"] ->
        with {:ok, id} <- Ecto.UUID.cast(id), do: {:ok, id, :lobby}

      [id, "t", raw] ->
        with {:ok, id} <- Ecto.UUID.cast(id),
             {:ok, n} when n > 0 <- Aveline.Chat.Rules.parse_bounded(raw) do
          {:ok, id, {:thread, n}}
        else
          _ -> :error
        end

      _ ->
        :error
    end
  end

  @doc """
  A `typing` sent up at `now_ms` (monotonic), the last relayed at
  `last_ms` (nil: none yet): nothing on the lobby, nothing within 400 ms
  of the last; else it is relayed once the reader is still in and within
  their minute (the channel asks both).
  """
  @spec typing(topic() | nil, integer() | nil, integer()) :: :quiet | :relay
  def typing(topic, _last_ms, _now_ms) when topic in [nil, :lobby], do: :quiet
  def typing(_topic, last_ms, now_ms) when last_ms != nil and now_ms - last_ms < @typing_gap_ms, do: :quiet
  def typing({:thread, _}, _last_ms, _now_ms), do: :relay

  @doc "Whether a typing line heard is this reader's own (never pushed back to them)."
  @spec own_typing?(map(), String.t() | nil) :: boolean()
  def own_typing?(payload, reader), do: payload["user_id"] == reader

  @doc "Whether a reader leaving at `now_ms` was still typing (relayed within six seconds): the others hear them stop."
  @spec still_typing?(integer() | nil, integer()) :: boolean()
  def still_typing?(nil, _now_ms), do: false
  def still_typing?(at_ms, now_ms), do: now_ms - at_ms < @typing_quiet_ms

  @doc "A typing line: who, and on or off."
  @spec typing_payload(String.t(), String.t() | nil, boolean()) :: map()
  def typing_payload(reader, name, on?), do: %{"user_id" => reader, "name" => name || "Someone", "typing" => on?}
end
