defmodule Aveline.Sweeper do
  @moduledoc """
  Daily housekeeping (a runtime concern): spent or long-expired sign-ins
  (`LoginTokens.sweep/2`) and sessions revoked or expired a month ago
  (`Sessions.sweep/2`), in bounded batches, at boot and every 24 hours.
  Logs counts only. Not started under `mix test`.
  """
  use GenServer
  require Logger

  alias Aveline.Accounts.Sessions
  alias Aveline.SignIn.LoginTokens

  @daily_ms :timer.hours(24)
  @batch 1_000

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @impl true
  def init(_opts), do: {:ok, nil, {:continue, :sweep}}

  @impl true
  def handle_continue(:sweep, state) do
    now = DateTime.utc_now()

    for {label, sweep} <- [{"sign-ins", &LoginTokens.sweep/2}, {"sessions", &Sessions.sweep/2}] do
      try do
        count = sweep.(now, @batch)
        if count > 0, do: Logger.info("swept #{count} #{label}")
      rescue
        _ -> Logger.error("sweep of #{label} failed")
      end
    end

    Process.send_after(self(), :sweep, @daily_ms)
    {:noreply, state}
  end

  @impl true
  def handle_info(:sweep, state), do: {:noreply, state, {:continue, :sweep}}
end
