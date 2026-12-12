defmodule AvelineWeb.Plugs.InviteDoor do
  @moduledoc """
  The door in front of an invite link's page (`/invite/<token>`, `as:
  :page`) and its JSON (`/papi/invites/<token>/...`, `as: :json`), before
  forgery protection: a valid link goes on with `conn.assigns.invite`
  (`Aveline.Workspaces.MemberDoors.held/2`); a wrong token, a revoked and
  an expired link all get the unknown answer, byte for byte, as an
  address that names nothing. `continue` in the token's place names the
  invite this browser's session carries from a sign-in started on the
  link's page (docs/identity.md, "Invites").
  """
  @behaviour Plug

  alias Aveline.Workspaces.MemberDoors
  alias AvelineWeb.Unknown

  @impl true
  def init(as) when as in [:page, :json], do: as

  @impl true
  def call(%Plug.Conn{path_params: %{"token" => token}} = conn, as) do
    case held(conn, token, DateTime.utc_now()) do
      {:ok, held} -> Plug.Conn.assign(conn, :invite, held)
      :unknown -> unknown(conn, as)
    end
  end

  # `continue` is the join page a sign-in from an invite came back to: the
  # invite is the one this browser's session carries (by id, never by
  # token), still valid.
  defp held(conn, "continue", now),
    do: conn |> Plug.Conn.get_session(AvelineWeb.Doors.invite_key()) |> MemberDoors.held_by_id(now)

  defp held(_conn, token, now), do: MemberDoors.held(token, now)

  defp unknown(conn, :page), do: Unknown.page(conn)
  defp unknown(conn, :json), do: Unknown.json(conn)
end
