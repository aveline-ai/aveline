defmodule AvelineWeb.Api.WorkspaceController do
  @moduledoc """
  Workspaces, as JSON (docs/api.md):

      POST /papi/workspaces          {name, slug?}   make one; you are its owner
      POST /papi/me/default-workspace {slug}         the reader's default workspace (null: none)
      GET  /papi/me/news                             what each of the reader's workspaces' bells says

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

  @doc """
  The reader's default workspace: `{workspaces}` as they hold them now
  (each with `default`). A slug they hold no role in is the unknown
  answer, the same bytes as an address that names nothing.
  """
  @spec set_default(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def set_default(conn, params) do
    case Aveline.Workspaces.set_default(conn.assigns.reader, params, DateTime.utc_now()) do
      {:ok, places} -> Doors.send_envelope(conn, {:ok, %{workspaces: Enum.map(places, &Who.place/1)}})
      {:error, :not_found} -> AvelineWeb.Unknown.json(conn)
      {:error, reason} -> Doors.send_envelope(conn, {:error, reason})
    end
  end

  @doc "What the reader has to read in each of their workspaces: `{workspaces: [{slug, unread}]}` (`?workspace=a,b`: of those)."
  @spec news(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def news(conn, params) do
    result =
      with {:ok, counts} <-
             Aveline.Chat.News.news(
               conn.assigns.reader,
               DateTime.utc_now(),
               Aveline.Chat.Bell.Rules.named(params["workspace"])
             ) do
        {:ok, %{workspaces: counts}}
      end

    conn |> put_resp_header("cache-control", "no-store") |> Doors.send_envelope(result)
  end

  @spec unknown(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unknown(conn, _params), do: AvelineWeb.Unknown.json(conn)
end
