defmodule AvelineWeb.Plugs.ForceSSL do
  @moduledoc """
  HTTPS only, with HSTS, where the instance's address is https
  (`config :aveline, :force_ssl`, set at boot in config/runtime.exs from
  PHX_SCHEME): `Plug.SSL` behind the proxy (`rewrite_on:
  [:x_forwarded_proto]`). Phoenix's own `force_ssl` is read at compile
  time; this reads the runtime setting, so one image serves https and a
  compose instance over plain http alike. Nothing configured: a no-op
  (dev, test, compose over http). The health check is never redirected.
  """
  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  # The health check (`GET /api/heartbeat`) is never redirected: a proxy
  # asks it over plain http inside its own network.
  def call(%Plug.Conn{path_info: ["api", "heartbeat"]} = conn, _opts), do: conn

  def call(conn, _opts) do
    case Application.get_env(:aveline, :force_ssl) do
      nil -> conn
      options -> Plug.SSL.call(conn, Plug.SSL.init(options))
    end
  end
end
