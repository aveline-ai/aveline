defmodule AvelineWeb.Plugs.WorkspaceDoor do
  @moduledoc """
  The workspace door, in front of every `/w/<slug>` page (`as: :page`) and
  every `/papi/workspaces/<slug>/...` request (`as: :json`), before forgery
  protection: a member goes on with `conn.assigns.place`; a signed-out
  reader, a non-member and a slug that names nothing all get the unknown
  answer (`AvelineWeb.Unknown`), byte for byte, never a 403.
  """
  @behaviour Plug
  import Plug.Conn

  alias AvelineWeb.Unknown

  @impl true
  def init(as) when as in [:page, :json], do: as

  @impl true
  def call(%Plug.Conn{path_params: %{"slug" => slug}} = conn, as) do
    case Aveline.Workspaces.enter(slug, conn.assigns.reader) do
      {:enter, place} -> assign(conn, :place, place)
      :unknown -> unknown(conn, as)
    end
  end

  defp unknown(conn, :page), do: Unknown.page(conn)
  defp unknown(conn, :json), do: Unknown.json(conn)
end
