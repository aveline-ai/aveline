defmodule AvelineWeb.Chat.Conn do
  @moduledoc """
  What the doors put on a chat request, read back: the workspace
  (`scope/1`), the member the workspace door let in (`member/1`), and the
  agent the agent door let in (`agent/1`). A request that reached a
  controller without them never passed its door: `Map.fetch!` raises.
  """

  alias Aveline.Chat.{Member, Scope}

  @spec scope(Plug.Conn.t()) :: Scope.t()
  def scope(%Plug.Conn{assigns: %{chat_scope: %Scope{} = scope}}), do: scope
  def scope(%Plug.Conn{assigns: %{place: place}}), do: Scope.from_place(place)

  @spec member(Plug.Conn.t()) :: Member.t()
  def member(%Plug.Conn{assigns: %{reader: %{user_id: user_id}, place: %{role: role}}}),
    do: %Member{user_id: user_id, role: role}

  @spec agent(Plug.Conn.t()) :: Aveline.Agents.Agent.t()
  def agent(%Plug.Conn{} = conn), do: Map.fetch!(conn.assigns, :agent)
end
