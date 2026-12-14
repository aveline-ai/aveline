defmodule AvelineWeb.Plugs.SyncJson do
  @moduledoc """
  The JSON decoder of a sync of a workspace's skills
  (`AvelineWeb.Plugs.ChatBody`, `chat_files: :skills`; docs/api.md,
  "Skills"), and the memory one decode may take.

  A SKILL.md is sent as one JSON string, and a string with many escapes
  (`\\n`, `\\"`, `\\u0001`) costs the decoder far more memory than its
  bytes: it is gathered piece by piece, several words a piece. Under
  Plug's default bound (4,000,000 words) a SKILL.md of 262,144 newlines,
  within every cap of the door, could not be decoded. So a sync has its
  own bound, `max_heap_words/0`, and its decoder collects all garbage at
  every collection (`fullsweep_after: 0`) while it decodes: the pieces of
  one string are freed before the next is gathered, so what is needed
  follows the largest string, not the whole body. Measured at the caps
  (an 8 MB body of skills whose every byte is escaped, as two bytes or as
  six), a decode then needs under 6,000,000 words; the bound is twice
  that. A body of JSON built to be dense (millions of empty arrays) needs
  more and is refused, never decoded to its end.

  The bound is per decode, and a decode holds an upload slot
  (`Aveline.Chat.UploadSlots`: four a node, two a key), so a node spends
  at most four times it on syncs' bodies at once, whatever is sent.
  """

  # 12,000,000 words: 96 MB on a 64-bit machine.
  @max_heap_words 12_000_000

  @doc "The most words of heap one sync's decode may take before it is refused."
  @spec max_heap_words() :: pos_integer()
  def max_heap_words, do: @max_heap_words

  @doc """
  `Jason.decode!/1`, with every collection a full one while it runs (the
  process's setting is put back after: a small body is decoded in the
  request's own process).
  """
  @spec decode!(binary()) :: term()
  def decode!(body) when is_binary(body) do
    was = :erlang.process_flag(:fullsweep_after, 0)

    try do
      Jason.decode!(body)
    after
      :erlang.process_flag(:fullsweep_after, was)
    end
  end
end
