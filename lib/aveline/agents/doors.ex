defmodule Aveline.Agents.Doors do
  @moduledoc """
  The people's door to a workspace's agent keys (docs/api.md, "Agents"):

      POST /papi/workspaces/<slug>/agents/deployer   an owner mints or rotates the deployer key

  `parse -> load -> decide (Aveline.Agents.Rules.may_mint?/1) -> write
  (Aveline.Agents.mint_deployer/3) -> render`. The key is shown in this
  answer once and never again; the old key stops at once.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Agents.Rules
  alias Aveline.Chat.{Member, Scope, Store}

  @typedoc "The JSON, or a refusal as data (`Aveline.Chat.Refusal` says it): a member is told the door is not there."
  @type answer :: {:ok, String.t()} | {:error, :not_found}

  @spec mint_deployer_json(Scope.t(), Member.t(), DateTime.t()) :: answer()
  def mint_deployer_json(%Scope{} = scope, %Member{user_id: user_id, role: role}, now) do
    if Rules.may_mint?(role) do
      {:ok, %{agent: agent, key: key, revoked: revoked}} = Aveline.Agents.mint_deployer(scope, user_id, now)

      {:ok,
       ok([
         {"agent",
          object([
            {"id", agent.id},
            {"kind", agent.kind},
            {"suffix", Rules.suffix(key)},
            {"minted_by", object([{"id", user_id}, {"name", Store.name(user_id)}])},
            {"minted_at_ms", DateTime.to_unix(now, :millisecond)}
          ])},
         {"key", key},
         {"revoked", revoked}
       ])}
    else
      {:error, :not_found}
    end
  end
end
