defmodule AvelineWeb.Api.WorkspaceController do
  @moduledoc """
  Workspaces, as JSON (docs/api.md):

      POST /papi/workspaces          {name, slug?}   make one; you are its owner

  `GET /papi/workspaces/<slug>` (the overview, behind the door) is
  `AvelineWeb.Api.ChatController.index/2`.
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

  @spec unknown(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unknown(conn, _params), do: AvelineWeb.Unknown.json(conn)
end
