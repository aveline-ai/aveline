defmodule AvelineWeb.Api.InviteController do
  @moduledoc """
  An invite link's JSON (docs/api.md, "Invites"), behind the invite door
  (`AvelineWeb.Plugs.InviteDoor`: only a valid link gets here):

      GET  /papi/invites/<token>          {invite: {workspace: {name}, role}}
      POST /papi/invites/<token>/accept   signed in: join as a member

  Joining is a POST with the page's CSRF token: a GET never joins anyone.
  A signed-out caller of accept is `401 signed_out` (they sign in first,
  with `invite` and `next` back to the link: docs/identity.md).
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2]

  alias Aveline.Workspaces.{MemberDoors, MemberRefusal}

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, MemberRefusal.answer(result))
  alias AvelineWeb.Doors

  @spec info(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def info(conn, _params) do
    reader = conn.assigns.reader

    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> Doors.send_envelope({:ok, %{invite: MemberDoors.invite_info(conn.assigns.invite, reader && reader.user_id)}})
  end

  @spec accept(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def accept(conn, _params) do
    case conn.assigns.reader do
      nil ->
        Doors.send_envelope(conn, {:error, :signed_out})

      reader ->
        conn
        |> delete_session(Doors.invite_key())
        |> answer(MemberDoors.accept_json(conn.assigns.invite, reader.user_id, DateTime.utc_now()))
    end
  end
end
