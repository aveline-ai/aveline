defmodule Aveline.Chat.Bell.Rules do
  @moduledoc """
  Pure: data in, data out. The bell's entries as people read them (lifted
  from the Workshop's `Workshop.Bell`; docs/api.md, "The bell"): a
  thread where the agent wrote (a message or an approval card), where
  someone left the reader a note (an aside that tags them), or where
  someone reacted to the reader's text, since the reader last read it;
  its subject the thread id, opening the thread at `<page base>/t/<id>`.
  The rows are `Aveline.Chat.Store.Bell.bell_notes/4`'s; which entries a
  reader has is the store's SQL, scoped to one workspace.
  """

  alias Aveline.Chat.{Rules, Text, Wire}

  @type entry :: %{
          kind: String.t(),
          subject: String.t(),
          note: boolean(),
          by: %{id: String.t(), name: String.t()} | nil,
          line: String.t(),
          excerpt: String.t(),
          sub: String.t(),
          path: String.t(),
          latest_ms: integer(),
          unread: boolean(),
          card: boolean()
        }

  @doc "The bucket of an account's reads of every workspace's count (`Aveline.Chat.News`): twenty a minute."
  @spec news_bucket(Ecto.UUID.t()) :: Aveline.Limiter.Bucket.t()
  def news_bucket(user_id), do: %Aveline.Limiter.Bucket{key: "news:" <> user_id, limit: 20, window_s: 60}

  @doc "Which workspaces an ask names (`?workspace=a,b`): all without one; none that means nothing."
  @spec named(term()) :: :all | [String.t()]
  def named(nil), do: :all
  def named(slugs) when is_binary(slugs), do: String.split(slugs, ",", trim: true)
  def named(_other), do: []

  @doc "The same list, begun `turn` further on, round and round: each turn another goes first."
  @spec take_turns([item], non_neg_integer()) :: [item] when item: term()
  def take_turns([], _turn), do: []

  def take_turns(items, turn) do
    {later, first} = Enum.split(items, rem(turn, length(items)))
    first ++ later
  end

  @doc "The kind the bell files these under."
  @spec kind() :: String.t()
  def kind, do: "workshop"

  @doc """
  The latest moment a cursor may name: the last millisecond of the year
  9999. A number past it (or below zero) is clamped, so the statement's
  bigint and its `to_timestamp` never see one Postgres refuses.
  """
  @spec max_ms() :: pos_integer()
  def max_ms, do: 253_402_300_799_999

  @spec clamp_ms(term()) :: non_neg_integer()
  def clamp_ms(ms) when is_integer(ms), do: ms |> max(0) |> min(max_ms())
  def clamp_ms(_), do: 0

  @doc """
  The words (and `excerpt/1`, what rang): for a reaction note
  `reacted_line/1`; "<name> left you a note" for a note, "The agent asks
  to ship" for a card still waiting, else "The agent wrote"; the
  thread's title beneath. `note` is true for a note of either kind, and `by`
  is whose it is (the newest to react; nil for an account that is gone).
  `page_base` is where the workspace's page lives (`/w/<slug>`).
  """
  @spec note(map(), String.t()) :: entry()
  def note(bell, page_base) do
    id = Integer.to_string(bell.thread_id)
    by = Map.get(bell, :note_by)
    reacted = Map.get(bell, :reacted_by)

    line =
      cond do
        is_binary(reacted) -> reacted_line(bell)
        is_binary(by) -> by <> " left you a note"
        bell.approval -> "The agent asks to ship"
        true -> "The agent wrote"
      end

    %{
      kind: kind(),
      subject: id,
      note: is_binary(by) or is_binary(reacted),
      by: whose(Map.get(bell, :by_id), reacted || by),
      line: line,
      excerpt: excerpt(bell),
      sub: bell.title,
      path: page_base <> "/t/" <> id,
      latest_ms: bell.latest_ms,
      unread: bell.unread,
      card: bell.approval
    }
  end

  defp whose(id, name) when is_binary(id) and is_binary(name), do: %{id: id, name: name}
  defp whose(_id, _name), do: nil

  @doc """
  What rang, in a few words: the first line of the agent's text (a card's
  title), "<name>: <first line>" for a tag note, "<glyph> <first line>" of
  the text reacted to for a reaction note; "Photo" for words that are only
  an image. At most `Aveline.Chat.Wire.preview_chars/0` characters.
  """
  @spec excerpt(map()) :: String.t()
  def excerpt(bell) do
    words =
      case first_line(Map.get(bell, :words, "")) do
        "" -> "Photo"
        line -> line
      end

    cond do
      is_binary(Map.get(bell, :reacted_by)) ->
        String.trim(glyph(bell.reaction) <> " " <> words)

      is_binary(Map.get(bell, :note_by)) ->
        bell.note_by <> ": " <> words

      true ->
        words
    end
  end

  defp glyph(reaction), do: Enum.find_value(Rules.reactions(), "", fn {k, g, _} -> k == reaction && g end)

  defp first_line(words) do
    words
    |> Rules.preview_words()
    |> String.split("\n")
    |> Enum.map(&String.trim/1)
    |> Enum.find("", &(&1 != ""))
    |> Text.slice(0, Wire.preview_chars())
  end

  @doc """
  A reaction note's words: "<name> reacted <glyph> to your message", or,
  when more people reacted since the reader last looked, "<name> and N
  others reacted to your messages" (`<name>` the newest).
  """
  @spec reacted_line(map()) :: String.t()
  def reacted_line(bell) do
    case Map.get(bell, :reactors, 1) do
      n when n >= 2 ->
        others = if n == 2, do: "1 other", else: "#{n - 1} others"
        "#{bell.reacted_by} and #{others} reacted to your messages"

      _ ->
        mine = if Map.get(bell, :reacted_messages, 1) > 1, do: "messages", else: "message"
        "#{bell.reacted_by} reacted #{glyph(bell.reaction)} to your #{mine}"
    end
  end
end
