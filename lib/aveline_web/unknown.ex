defmodule AvelineWeb.Unknown do
  @moduledoc """
  The unknown answer: what an address that names nothing gets, and so
  what anyone gets who may not see a workspace (signed out, not a member;
  in PR 2 a key for another workspace or a revoked key). One function per
  form, so every such door answers with the same bytes:

    * `json/1`: `404 {"ok":false,"error":{"code":"not_found",...}}`;
    * `page/1`: the app's unknown page (`AvelineWeb.SpaController.not_found/2`),
      a 404 shell that carries no CSRF token, so two of them for one
      reader are byte-equal.
  """
  import Plug.Conn

  @spec json(Plug.Conn.t()) :: Plug.Conn.t()
  def json(conn) do
    {status, body} = AvelineWeb.Envelope.error(:not_found)

    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, body)
    |> halt()
  end

  @spec page(Plug.Conn.t()) :: Plug.Conn.t()
  def page(conn), do: conn |> AvelineWeb.SpaController.not_found(%{}) |> halt()
end
