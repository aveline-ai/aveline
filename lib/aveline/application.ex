defmodule Aveline.Application do
  @moduledoc false
  use Application

  @impl true
  def start(_type, _args) do
    AvelineWeb.ClientSource.boot!()
    AvelineWeb.SourceKey.boot!()

    # The self-check: one line per degraded mode (docs/deploy.md, "Settings").
    if Application.get_env(:aveline, :env) == :prod, do: Aveline.Doctor.log(System.get_env())

    children =
      [
        AvelineWeb.Telemetry,
        Aveline.Repo,
        Aveline.Vault,
        {Phoenix.PubSub, name: Aveline.PubSub},
        {Task.Supervisor, name: Aveline.TaskSupervisor},
        Aveline.Limiter,
        # The chat's runtime concerns: its rate limits, upload slots, agents' check-ins.
        Aveline.Chat.Limiter,
        Aveline.Chat.UploadSlots,
        Aveline.Chat.Presence,
        # Which people are online, for the dot on their picture.
        Aveline.Online,
        # How many docs searches this node runs at once.
        Aveline.Docs.SearchSlots,
        # And how many searches of the threads, a workspace and in all.
        Aveline.Chat.ThreadSearch.Slots,
        # How many readers' news in every workspace it counts at once.
        Aveline.Chat.News.slots(),
        # Saved queries' runs: the cache, single flight, the cap, the hard stop.
        Aveline.Queries.Runs,
        Application.get_env(:aveline, :sweeper, true) && Aveline.Sweeper,
        # The last mailed sign-in, for /dev/last-login: only where the dev
        # routes exist.
        Application.get_env(:aveline, :dev_routes, false) && Aveline.Mail.LastLogin,
        AvelineWeb.Endpoint
      ]
      |> Enum.filter(& &1)

    Supervisor.start_link(children, strategy: :one_for_one, name: Aveline.Supervisor)
  end

  @impl true
  def config_change(changed, _new, removed) do
    AvelineWeb.Endpoint.config_change(changed, removed)
    :ok
  end
end
