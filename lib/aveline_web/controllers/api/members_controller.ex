defmodule AvelineWeb.Api.MembersController do
  @moduledoc """
  A workspace's members and its invite link (docs/api.md, "Members"),
  behind the workspace door: every action is one door of
  `Aveline.Workspaces.MemberDoors`, answered by `AvelineWeb.Chat.Reply`.
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2]

  alias Aveline.Workspaces.{MemberDoors, MemberRefusal}

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, MemberRefusal.answer(result))
  alias AvelineWeb.Chat.Conn

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, _params), do: answer(conn, MemberDoors.members_json(Conn.scope(conn), Conn.member(conn)))

  @spec events(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def events(conn, _params), do: answer(conn, MemberDoors.events_json(Conn.scope(conn), Conn.member(conn)))

  @spec role(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def role(conn, %{"user_id" => user_id} = params),
    do: answer(conn, MemberDoors.role_json(Conn.scope(conn), Conn.member(conn), user_id, params, now()))

  @spec remove(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def remove(conn, %{"user_id" => user_id}),
    do: answer(conn, MemberDoors.remove_json(Conn.scope(conn), Conn.member(conn), user_id, now()))

  @spec leave(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def leave(conn, _params), do: answer(conn, MemberDoors.leave_json(Conn.scope(conn), Conn.member(conn), now()))

  @spec invite(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def invite(conn, _params), do: answer(conn, MemberDoors.invite_json(Conn.scope(conn), Conn.member(conn), now()))

  @spec make_invite(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def make_invite(conn, _params) do
    answer(conn, MemberDoors.make_invite_json(Conn.scope(conn), Conn.member(conn), Aveline.Settings.base_url(), now()))
  end

  @spec revoke_invite(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke_invite(conn, _params),
    do: answer(conn, MemberDoors.revoke_invite_json(Conn.scope(conn), Conn.member(conn), now()))

  defp now, do: DateTime.utc_now()
end
