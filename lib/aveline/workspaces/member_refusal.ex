defmodule Aveline.Workspaces.MemberRefusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the members' and invites'
  doors (`Aveline.Workspaces.MemberDoors`; docs/api.md, "Members"), as
  data, and the one place each is said: `render/1` maps a reason to the
  envelope's error. A member at an owner's door, an id that names nobody
  here, someone who holds no role any more and a link that stopped all get
  the unknown answer (the door matrix's convention); the last-owner rule
  is a 409 that says so. The rules (`MemberRules`), the store and the doors
  return reasons; nothing else in the area holds a sentence for a refusal.
  """

  alias Aveline.Chat.Json
  alias Aveline.Refusal
  alias Aveline.Workspaces.MemberRules

  @type t ::
          :not_found
          | :not_a_member
          | MemberRules.refusal()
          | {:invalid, :role}
          | {:conflict, :last_owner}

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:not_a_member), do: Refusal.render(:not_found)
  def render(:owners_only), do: Refusal.render(:not_found)
  def render(:no_such_member), do: Refusal.render(:not_found)
  def render(:last_owner), do: render({:conflict, :last_owner})
  def render({:invalid, :role}), do: Refusal.invalid("A role is owner or member.")

  def render({:conflict, :last_owner}),
    do: {:conflict, "last_owner", "A workspace keeps at least one owner: make someone else an owner first."}

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}
end
