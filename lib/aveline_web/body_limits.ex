defmodule AvelineWeb.BodyLimits do
  @moduledoc """
  Pure: data in, data out. How long a request's body may be, and the
  sentence for one that is longer. Plug's own defaults are not used: they
  change between its releases, and what a door reads is ours to say.

    * **JSON** (and a form's fields sent urlencoded), at every door but
      the skills' sync (`Aveline.Skills.Rules.max_sync_bytes/0`):
      `json_bytes/0`. The longest thing a person or an agent may send as
      JSON is a doc: 100,000 characters, and a client may escape each as
      `\\uXXXX`, twelve bytes for a character outside the first plane
      (1,200,000 bytes for a body of them), with its title, summary, why
      and questions beside it (`longest_doc_bytes/0`). The rest is room.
    * **multipart**: `field_bytes/0` of fields (the parts with no file,
      kept in memory, and every part's headers: so a little less than
      that of the fields' own words) beside the files, which go
      to disk: `message_file_bytes/0` on a message (24 MB of images at
      most, `Aveline.Chat.Rules.max_message_image_bytes/0`, and a margin,
      so that a little too much is still told by the images' own
      sentence), a logo's own length on a logo.
  """

  alias Aveline.Chat.Rules
  alias Aveline.Docs.Rules, as: Docs

  @json_bytes 1_500_000
  @field_bytes 1_000_000
  @message_file_bytes 25_000_000

  # A character as JSON may carry it: a surrogate pair, each `\uXXXX`.
  @escaped 12

  @spec json_bytes() :: pos_integer()
  def json_bytes, do: @json_bytes

  @spec field_bytes() :: pos_integer()
  def field_bytes, do: @field_bytes

  @spec message_file_bytes() :: pos_integer()
  def message_file_bytes, do: @message_file_bytes

  @doc "The most bytes a doc's own words can take as JSON, every character escaped."
  @spec longest_doc_bytes() :: pos_integer()
  def longest_doc_bytes do
    @escaped *
      (Docs.max_body() + Docs.max_title() + Docs.max_summary() + Docs.max_why() +
         Docs.max_questions() * Docs.max_question())
  end

  @doc """
  What a body too long is told (413, `too_large`): `:message` for a
  multipart body at a door that takes images, `:logo_fields` for what was
  sent beside a logo, `:json` for any other.
  """
  @spec sentence(:json | :message | :logo_fields) :: String.t()
  def sentence(:json), do: "That is too much to send at once: #{megabytes(@json_bytes)} MB at most."

  def sentence(:message) do
    "That is too much to send at once: the images on one message are " <>
      "#{megabytes(Rules.max_message_image_bytes())} MB at most, and the rest of it #{megabytes(@field_bytes)} MB."
  end

  def sentence(:logo_fields), do: "That is too much to send with a logo: send the image alone."

  defp megabytes(bytes) do
    case {div(bytes, 1_000_000), rem(bytes, 1_000_000)} do
      {whole, 0} -> Integer.to_string(whole)
      {whole, rest} -> "#{whole}.#{div(rest, 100_000)}"
    end
  end
end
