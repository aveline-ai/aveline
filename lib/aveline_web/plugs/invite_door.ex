defmodule AvelineWeb.Plugs.InviteDoor do
  @moduledoc """
  The door in front of an invite link's page (`/invite/<token>`, `as:
  :page`) and its JSON (`/papi/invites/<token>/...`, `as: :json`), before
  forgery protection: a valid link goes on with `conn.assigns.invite`
  (`Aveline.Workspaces.MemberDoors.held/2`); a wrong token, a revoked and
  an expired link all get the unknown answer, byte for byte, as an
  address that names nothing.
  """
  @behaviour Plug

  alias Aveline.Workspaces.MemberDoors
  alias AvelineWeb.Unknown

  @impl true
  def init(as) when as in [:page, :json], do: as

  @impl true
  def call(%Plug.Conn{path_params: %{"token" => token}} = conn, as) do
    case MemberDoors.held(token, DateTime.utc_now()) do
      {:ok, held} -> Plug.Conn.assign(conn, :invite, held)
      :unknown -> unknown(conn, as)
    end
  end

  defp unknown(conn, :page), do: Unknown.page(conn)
  defp unknown(conn, :json), do: Unknown.json(conn)
end
