defmodule AvelineWeb.Plugs.AgentDoor do
  @moduledoc """
  The door to a workspace's agent API (`/api/workspaces/<slug>/agent/*`;
  docs/agents.md): a bearer key in the `Authorization` header, never a
  cookie, a URL or a query string. The key must be a live agent's of the
  workspace the slug names (`Aveline.Agents.by_key/2`: looked up by its
  sha256 within that workspace, compared again in constant time). No
  key, a key of another shape, a wrong key, a revoked key, another
  workspace's key and a slug that names nothing all get the unknown
  answer, byte for byte (`AvelineWeb.Unknown`), after the same database
  work. The key is looked up first: a valid key is never refused on its
  address's budget (which only failed lookups spend, and which past its
  limit still answers unknown). A valid key over its own minute (240) is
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
  # What a failed lookup reads with: a workspace id no workspace has, and a
  # key no agent has (its hash never matches a stored one).
  @no_workspace "00000000-0000-0000-0000-000000000000"
  @no_key "wsa_none"

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{path_params: %{"slug" => slug}} = conn, _opts) do
    key = conn |> get_req_header("authorization") |> List.first() |> Rules.bearer()

    case lookup(slug, key) do
      {scope, %Agent{} = agent} -> admitted(conn, scope, agent)
      {_scope, nil} -> failed(conn)
    end
  end

  # The key is looked up first (by its sha256, indexed), so a valid key is
  # never refused on its address's budget. The same database work is done
  # whatever is wrong (no workspace at the slug, no key, a wrong key): one
  # read of the slug, one of the key, against a scope that matches nothing
  # when the slug names nothing, so the time taken does not say which
  # slugs exist.
  defp lookup(slug, key) do
    scope = Agents.scope_of(slug) || nowhere(slug)
    {scope, Agents.by_key(scope, key || @no_key)}
  end

  defp nowhere(slug), do: Aveline.Chat.Scope.of(@no_workspace, slug)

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
