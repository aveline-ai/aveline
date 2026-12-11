defmodule AvelineWeb.Plugs.AgentDoor do
  @moduledoc """
  The door to a workspace's agent API (`/api/workspaces/<slug>/agent/*`;
  docs/agents.md): a bearer key in the `Authorization` header, never a
  cookie, a URL or a query string. The key must be a live agent's of the
  workspace the slug names (`Aveline.Agents.by_key/2`: looked up by its
  sha256 within that workspace, compared again in constant time). No
  key, a key of another shape, a wrong key, a revoked key, another
  workspace's key and a slug that names nothing all get the unknown
  answer, byte for byte (`AvelineWeb.Unknown`). Past the minute's budget
  (per address, then per agent), 429.

  Then the kind gate (`Aveline.Agents.Rules.gate/2`): a route says which
  kinds it admits (`private: %{agent_kinds: :both | :builder}`; unmarked,
  the deployer's alone); a builder at a deployer's door is refused 403,
  before its body is read. The handlers ask again.

  The key is never logged here, and Phoenix logs no request headers.
  """

  @behaviour Plug

  import Plug.Conn

  alias Aveline.Agents
  alias Aveline.Agents.{Agent, Rules}
  alias Aveline.Chat.Limiter
  alias AvelineWeb.Chat.Reply

  @per_minute_source 240
  @per_minute_agent 240

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_params: %{"slug" => slug}} = conn, _opts) do
    source = AvelineWeb.SourceKey.of(conn)
    key = conn |> get_req_header("authorization") |> List.first() |> Rules.bearer()

    # The address's minute is spent first (a wrong key spends it too), so
    # a stranger cannot make the door read the database faster than that.
    with :ok <- Limiter.allow([{"agent_source:" <> source <> ":minute", @per_minute_source, 60}]),
         %Aveline.Chat.Scope{} = scope <- key && Agents.scope_of(slug),
         %Agent{} = agent <- Agents.by_key(scope, key) do
      admitted(conn, scope, agent)
    else
      # A wrong key is unknown whatever the budget: a 429 would say the
      # address is there.
      _ -> AvelineWeb.Unknown.json(conn)
    end
  end

  defp admitted(conn, scope, agent) do
    case Limiter.allow([{"agent:" <> Integer.to_string(agent.id) <> ":minute", @per_minute_agent, 60}]) do
      :ok ->
        case Rules.gate(conn.private[:agent_kinds], agent.kind) do
          :ok -> conn |> assign(:chat_scope, scope) |> assign(:agent, agent)
          {:error, :deployer_only} -> Reply.refuse(conn, Aveline.Chat.AgentDoors.deployer_only_error())
          {:error, :builder_only} -> Reply.refuse(conn, Aveline.Chat.AgentDoors.builder_only_error())
        end

      {:refused, _, s} ->
        Reply.refuse(conn, {:limited, "rate_limited", "Slow down.", max(s, 1)})
    end
  end
end
