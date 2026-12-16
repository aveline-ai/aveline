defmodule Aveline.Photos.Refusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the photo's doors
  (`Aveline.Photos`; docs/api.md, "A person's photo"), as data, and the
  one place each is said. A version that is not someone's photo now, a
  person who is in no workspace with the reader and an id that names
  nobody all get the unknown answer.
  """

  alias Aveline.Chat.Json
  alias Aveline.Photos.Rules
  alias Aveline.Refusal

  @type t :: Rules.refusal() | {:rate_limited, pos_integer()} | :images_unavailable

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render({:rate_limited, _} = r), do: Refusal.render(r)
  def render({:invalid, :photo, :missing}), do: Refusal.invalid("Choose a photo first.")
  def render({:invalid, :photo, :too_big}), do: Refusal.invalid("A photo is 200 KB at most.")
  def render({:invalid, :photo, :too_slow}), do: Refusal.invalid("The photo took too long to arrive. Try again.")
  def render({:invalid, :photo, :no_length}), do: Refusal.invalid("A photo is sent with its length.")
  def render({:invalid, :photo, :not_a_jpeg}), do: Refusal.invalid("A photo is sent as a JPEG.")
  def render({:invalid, :photo, :wrong_size}), do: Refusal.invalid("A photo is 512 by 512 pixels.")

  def render(:images_unavailable),
    do: {:limited, "images_unavailable", "Your photo could not be stored just now. Try again in a minute.", 60}

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}
end
