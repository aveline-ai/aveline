defmodule AvelineWeb.Api.HeartbeatController do
  @moduledoc """
  `GET /api/heartbeat`: whether this address is an Aveline, and what it
  tells a CLI: `{ok, service: "aveline", version, min_cli}`. No key, no
  session, no workspace: it names nothing of anyone's.
  """
  use AvelineWeb, :controller

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, _params) do
    body = Aveline.Chat.Json.ok([{"service", "aveline"} | Aveline.ServerVersion.fields()])

    conn
    |> put_resp_header("cache-control", "no-store")
    |> put_resp_content_type("application/json")
    |> send_resp(200, body)
  end
end
