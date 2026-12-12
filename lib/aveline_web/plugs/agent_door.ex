defmodule AvelineWeb.Plugs.AgentDoor do
  @moduledoc """
  The door to a workspace's agent API (`/api/workspaces/<slug>/agent/*`;
  docs/agents.md): a bearer key in the `Authorization` header, never a
  cookie, a URL or a query string. The key must be a live agent's of the
  workspace the slug names (`Aveline.Agents.by_key/2`: looked up by its
  sha256 within that workspace, compared again in constant time). No
  key, a key of another shape, a wrong key, a revoked key, another
  workspace's key and a slug that names nothing all get the unknown
  answer, byte for byte (`AvelineWeb.Unknown`). No key or a key of
  another shape costs no read; a well-shaped key costs one indexed read
  (the slug and the key's hash together), whatever is wrong. A valid key
  is never refused on its address's budget (which only failed lookups
  spend, and which past its limit still answers unknown). A valid key over its own minute (240) is
  429 with `retry-after`.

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
    key = conn |> get_req_header("authorization") |> List.first() |> Rules.bearer()

    case key && Agents.by_slug_and_key(slug, key) do
      {scope, %Agent{} = agent} -> admitted(conn, scope, agent)
      _ -> failed(conn)
    end
  end

  # What a stranger costs: no key, or a key of another shape, is never
  # looked up (no read at all, whatever the slug); a well-shaped key is ONE
  # indexed read (`Agents.by_slug_and_key/2`: the slug and the key's hash
  # together), the same read whether the slug names a workspace or not.
  # So a flood of wrong keys costs one read each, and nothing is skipped
  # for a hot address: a valid key is never refused because strangers
  # share its address (a proxy, a NAT).

  # A failed lookup spends the address's minute; past it the answer is the
  # same unknown answer (a 429 would say the address is there). It only
  # makes noise in the log, and keeps a count a later brake can use.
  defp failed(conn) do
    source = AvelineWeb.SourceKey.of(conn)
    _ = Limiter.allow([{"agent_source:" <> source <> ":minute", @per_minute_source, 60}])
    AvelineWeb.Unknown.json(conn)
  end

  defp admitted(conn, scope, agent) do
    case Limiter.allow([{"agent:" <> Integer.to_string(agent.id) <> ":minute", @per_minute_agent, 60}]) do
      :ok ->
        case Rules.gate(conn.private[:agent_kinds], agent.kind) do
          :ok -> conn |> assign(:chat_scope, scope) |> assign(:agent, agent)
          {:error, :deployer_only} -> Reply.refuse(conn, Aveline.Chat.AgentDoors.deployer_only_error())
          {:error, :builder_only} -> Reply.refuse(conn, Aveline.Chat.AgentDoors.builder_only_error())
        end

      # A valid key over its own minute is told to slow down, by name and
      # with `retry-after`: it is the workspace's own agent.
      {:refused, _, s} ->
        Reply.refuse(
          conn,
          {:limited, "rate_limited", "This agent is over its #{@per_minute_agent} requests a minute. Slow down.",
           max(s, 1)}
        )
    end
  end
end
