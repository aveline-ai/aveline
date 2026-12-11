defmodule AvelineWeb.Api.WorkspaceController do
  @moduledoc """
  Workspaces, as JSON (docs/api.md):

      POST /papi/workspaces          {name, slug?}   make one; you are its owner
      GET  /papi/workspaces/<slug>                   one, behind the door

  The second is the first door under `/papi/workspaces/<slug>`: the
  `:papi_workspace` pipeline's door has already let only a member in
  (`conn.assigns.place`); everyone else met the unknown answer.
  """
  use AvelineWeb, :controller

  alias AvelineWeb.{Doors, Who}

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params) do
    result =
      with {:ok, place} <- Aveline.Workspaces.create(conn.assigns.reader, params, DateTime.utc_now()) do
        {:ok, %{workspace: Who.place(place)}}
      end

    Doors.send_envelope(conn, result)
  end

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params), do: Doors.send_envelope(conn, {:ok, %{workspace: Who.place(conn.assigns.place)}})

  @spec unknown(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unknown(conn, _params), do: AvelineWeb.Unknown.json(conn)
end
