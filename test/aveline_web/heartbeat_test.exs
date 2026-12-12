defmodule AvelineWeb.HeartbeatTest do
  @moduledoc """
  The CLI handshake: `GET /api/heartbeat` says this is an Aveline, its
  version and the oldest CLI it accepts, without a key; an agent's
  `whoami` carries the same under `server`.
  """
  use AvelineWeb.ChatCase, async: false

  test "the heartbeat names the service, its version and the oldest CLI, with no key" do
    conn = Phoenix.ConnTest.dispatch(guest(), AvelineWeb.Endpoint, :get, "/api/heartbeat", nil)

    assert %{"ok" => true, "service" => "aveline", "version" => version, "min_cli" => min} = json_response(conn, 200)
    assert version == Aveline.ServerVersion.version() and version != ""
    assert min == Aveline.ServerVersion.min_cli()
    assert Plug.Conn.get_resp_header(conn, "cache-control") == ["no-store"]
  end

  test "whoami carries the same" do
    owner = account("ann")
    ws = workspace(owner)
    key = deployer(ws)

    assert %{"server" => %{"version" => v, "min_cli" => m}} = agent_get(ws, key, "/whoami") |> ok!()
    assert {v, m} == {Aveline.ServerVersion.version(), Aveline.ServerVersion.min_cli()}
  end

  test "anything else under /api is still the unknown answer" do
    assert unknown?(Phoenix.ConnTest.dispatch(guest(), AvelineWeb.Endpoint, :get, "/api/heartbeats", nil))
    assert unknown?(Phoenix.ConnTest.dispatch(guest(), AvelineWeb.Endpoint, :post, "/api/heartbeat", nil))
  end
end
