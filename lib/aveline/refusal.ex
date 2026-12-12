defmodule Aveline.Refusal do
  @moduledoc """
  Pure: data in, data out. The refusals every area shares, as data, and
  their one rendering into the chat envelope's error (`Aveline.Chat.Json`):
  a decision or a store returns a reason; only a renderer turns it into a
  status, a code and the person's sentence. Each area's own renderer
  (`Aveline.Queries.Refusal`, ...) renders its reasons and hands these
  shared ones here.

      :not_found                 404 not_found      the unknown answer's sentence
      :not_a_request             422 the body is not an object
      {:rate_limited, s}         429 rate_limited   an account's minute of acts

  And a one-line field's shape (`Aveline.Line`), rendered under the
  field's label by `line/2`.
  """

  alias Aveline.Chat.Json

  @type common :: :not_found | :not_a_request | {:rate_limited, pos_integer()}

  @doc "A shared reason, rendered."
  @spec render(common()) :: Json.error()
  def render(:not_found), do: {:not_found, "Not found"}
  def render(:not_a_request), do: invalid("That is not a request.")
  def render({:rate_limited, s}), do: {:limited, "rate_limited", "That's a lot at once. Try again in a minute.", s}

  @doc "A refusal of a field's value: 422 `validation_failed` with the sentence."
  @spec invalid(String.t()) :: Json.error()
  def invalid(sentence), do: {:invalid, "validation_failed", sentence}

  @doc "What a one-line field's shape is told, under its label (\"A why\", \"A description\")."
  @spec line(String.t(), Aveline.Line.reason()) :: String.t()
  def line(label, :empty), do: label <> " cannot be empty."
  def line(label, :multiline), do: label <> " is one line."
  def line(_label, :nul), do: "Plain text only."
  def line(label, :controls), do: label <> " is plain text on one line: no tabs or control characters."
  def line(label, {:too_long, max}), do: label <> " is #{max} characters at most."

  @doc """
  A chat-area refusal (still sentence-carrying) as a shared reason where
  it is one: an account's minute of acts. Anything else is not a shared
  reason (`:error`).
  """
  @spec from_chat(Json.error()) :: {:ok, common()} | :error
  def from_chat({:limited, "rate_limited", _sentence, s}), do: {:ok, {:rate_limited, s}}
  def from_chat({:not_found, _}), do: {:ok, :not_found}
  def from_chat(_), do: :error
end
