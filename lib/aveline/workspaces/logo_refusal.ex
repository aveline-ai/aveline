defmodule Aveline.Workspaces.LogoRefusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the logo's doors
  (`Aveline.Workspaces.LogoDoors`; docs/api.md, "A workspace's logo"), as
  data, and the one place each is said. A member at an owner's door and a
  version that is not the logo now get the unknown answer (the door
  matrix's convention). The rules, the store and the doors return
  reasons; nothing else in the area holds a sentence for a refusal.
  """

  alias Aveline.Chat.Json
  alias Aveline.Refusal
  alias Aveline.Workspaces.LogoRules

  @type t :: LogoRules.refusal() | {:rate_limited, pos_integer()} | :images_unavailable

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:owners_only), do: Refusal.render(:not_found)
  def render({:rate_limited, _} = r), do: Refusal.render(r)
  def render({:invalid, :logo, :missing}), do: Refusal.invalid("Choose an image to upload.")
  def render({:invalid, :logo, :one}), do: Refusal.invalid("A workspace has one logo: send one image.")
  def render({:invalid, :logo, :too_big}), do: Refusal.invalid("A logo is 6 MB at most.")
  def render({:invalid, :logo, :not_an_image}), do: Refusal.invalid("A logo is a PNG, JPEG or WebP image.")

  def render(:images_unavailable),
    do: {:limited, "images_unavailable", "The logo could not be stored just now. Try again in a minute.", 60}

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}
end
