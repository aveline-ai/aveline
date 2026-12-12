defmodule Aveline.Agents.Refusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the builder agents' doors,
  "My agent" (`Aveline.Agents.MyAgentDoors`; docs/agents.md, "Builder
  agents"), as data, and the one place each is said: `render/1` maps a
  reason to the envelope's error. A member at an owner's door, a request
  or an agent that is not here, and someone who holds no role any more get
  the unknown answer. The rules (`Aveline.Agents.BuilderRules`), the
  stores and the doors return reasons; nothing else in the area holds a
  sentence for a refusal.
  """

  alias Aveline.Agents.BuilderRules
  alias Aveline.Chat.Json
  alias Aveline.Refusal

  @type t ::
          Refusal.common()
          | BuilderRules.refusal()
          | :no_agent
          | :not_for_an_agent
          | :agent_gone

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:not_a_request), do: Refusal.render(:not_a_request)
  def render({:rate_limited, _} = r), do: Refusal.render(r)
  def render(:owners_only), do: Refusal.render(:not_found)
  def render(:no_role), do: Refusal.render(:not_found)
  def render(:ask_instead), do: {:conflict, "ask_instead", "A member asks for an agent: an owner approves it."}
  def render(:owner_adds), do: {:conflict, "owner_adds", "An owner adds their own agent: no request needed."}
  def render(:has_agent), do: {:conflict, "has_agent", "You have an agent: remove it first."}
  def render(:request_open), do: {:conflict, "request_open", "You have asked already: an owner will answer."}
  def render(:answered), do: {:conflict, "answered", "That request was answered already."}
  def render(:not_approved), do: {:conflict, "not_approved", "No approved request to reveal."}

  def render(:approver_gone),
    do: {:conflict, "approver_gone", "The owner who approved it is no longer one: ask again."}

  def render(:already), do: {:conflict, "already", "That agent has this thread already."}

  def render(:no_builder),
    do: Refusal.invalid("Only a thread whose starter has an agent of their own moves to that agent.")

  def render(:over_budget),
    do: {:limited, "agent_budget", "That's enough agents for one day. Try again tomorrow.", 3600}

  def render(:no_agent), do: {:conflict, "no_agent", "You have no agent here."}
  def render(:not_for_an_agent), do: Refusal.invalid("Nothing here is for an agent yet.")
  def render(:agent_gone), do: Refusal.invalid("That agent is no longer there.")

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}
end
