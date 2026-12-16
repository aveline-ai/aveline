defmodule Aveline.Chat.Bell.Nudges do
  @moduledoc """
  Pure: data in, data out. What an account's own channel
  (`AvelineWeb.MeChannel`; docs/api.md, "Live") does with the lines said in
  the workspaces its reader is in: whether a line may change the reader's
  bell there (`rings?/2`, `own_rings?/1`), and the gathering of them
  (`hear/2`, `due/1`), so a hundred lines are a hint or two.

  A line that turns out to change nothing costs one count; a missed one is
  a badge a minute late. So a kind not known here rings.
  """

  # The bell counts no status, rename, release, doc, skill, logo or photo, nor
  # who is here or what they are called: a key that goes with a person is
  # said as `agents`.
  @silent ~w(status thread release doc docs skills logo photo members)

  @doc """
  Whether a lobby's `activity` line may change `reader`'s count there. A
  message does when the agent wrote a text or a card (everybody's bell), a
  person tagged the reader (an aside), the reader wrote it (their own mark
  moved), or it answers a card.
  """
  @spec rings?(map(), String.t()) :: boolean()
  def rings?(%{"message_id" => _, "kind" => "answer"}, _reader), do: true
  def rings?(%{"message_id" => _, "author_id" => nil, "kind" => kind}, _reader), do: kind in ["text", "approval"]

  def rings?(%{"message_id" => _, "author_id" => author} = line, reader),
    do: author == reader or reader in Map.get(line, "tagged", [])

  def rings?(line, _reader), do: line["kind"] not in @silent

  @doc "Whether one of the reader's own lines does: what they read, and a reaction to their words; not a pin."
  @spec own_rings?(String.t()) :: boolean()
  def own_rings?(event), do: event in ["read", "note"]

  @doc "How long after a hint the next may follow: what comes meanwhile is in it."
  @spec gather_ms() :: pos_integer()
  def gather_ms, do: 3_000

  @doc "How long the first waits at most: a moment of each channel's own, so fifty do not ask their door as one."
  @spec first_ms() :: pos_integer()
  def first_ms, do: 400

  @type gathered :: %{heard: MapSet.t(Ecto.UUID.t()), timer?: boolean()}

  @spec start() :: gathered()
  def start, do: %{heard: MapSet.new(), timer?: false}

  @doc "Something of a workspace was heard: `:wait` starts the timer (none runs), `:quiet` is gathered by the one that does."
  @spec hear(gathered(), Ecto.UUID.t()) :: {:wait | :quiet, gathered()}
  def hear(%{timer?: true} = state, id), do: {:quiet, %{state | heard: MapSet.put(state.heard, id)}}
  def hear(state, id), do: {:wait, %{heard: MapSet.put(state.heard, id), timer?: true}}

  @doc "The timer came: the workspaces to say, the timer on again; or nothing since the last, and it rests."
  @spec due(gathered()) :: {{:say, MapSet.t(Ecto.UUID.t())} | :rest, gathered()}
  def due(%{heard: heard}) do
    if MapSet.size(heard) == 0, do: {:rest, start()}, else: {{:say, heard}, %{heard: MapSet.new(), timer?: true}}
  end
end
