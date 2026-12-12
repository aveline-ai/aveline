defmodule Aveline.Cards.Commands do
  @moduledoc """
  Pure: data in, data out. The parse and decide steps of the card doors
  (docs/agents.md, "Cards"): an owner's tap (`POST messages/:id/answer`)
  and the deployer's card, check, spend and withdrawal. The state machine
  itself is `Aveline.Cards.Rules`; this turns a request into its typed
  command, a card's message into the machine's card, the machine's
  refusals into the chat's (`Aveline.Chat.Refusal`), and says what a
  write that lost a race reads as. The doors (`Aveline.Chat.People`,
  `Aveline.Chat.AgentDoors`) load and write.

      POST messages/:id/answer      parse id -> load the message -> card/1 -> parse_answer/1
                                    -> decide/3 -> the guarded write -> lost_answer/1 if it lost
      POST agent/approvals          parse_card/3 -> images -> ref taken? (load) -> decide_post/2 -> write
      GET  agent/approvals/:id      parse id -> load -> card/1 -> decide/3 (:check)
      POST agent/approvals/:id/spend, /withdraw   the same, then the guarded write
  """

  alias Aveline.Cards.Rules, as: Cards
  alias Aveline.Chat.Facts.{Actor, Message}
  alias Aveline.Chat.Rules

  @typedoc "A card door's refusal (a subset of `Aveline.Chat.Refusal.t/0`)."
  @type refusal ::
          :not_found
          | :not_a_request
          | :deployer_only
          | {:card, Aveline.Chat.Refusal.card_reason()}
          | {:invalid, :answer, :unknown}
          | {:invalid, :card_title, :missing}
          | {:invalid, :text, :empty | :too_long}
          | {:invalid, :ref, :shape}

  defmodule Answer do
    @moduledoc "An owner's tap: approve (\"Ship it\") or decline (\"Not yet\"), with the words its answer row says."
    @enforce_keys [:action, :words]
    defstruct @enforce_keys

    @type t :: %__MODULE__{action: :approve | :decline, words: String.t()}
  end

  defmodule PostCard do
    @moduledoc "A card the deployer posts: its title (one line), its words and its ref."
    @enforce_keys [:title, :body, :ref]
    defstruct @enforce_keys

    @type t :: %__MODULE__{title: String.t(), body: String.t(), ref: String.t()}
  end

  @doc "A caller of the agents' doors as the state machine names it."
  @spec caller(Actor.t()) :: Cards.caller()
  def caller(%Actor{kind: :deployer}), do: {:agent, :deployer}
  def caller(%Actor{kind: :builder}), do: {:agent, :builder}

  @doc "A member never learns a card door is there: asked before anything else is read."
  @spec owner_only(Aveline.Workspaces.Rules.role()) :: :ok | {:error, :not_found}
  def owner_only(:owner), do: :ok
  def owner_only(:member), do: {:error, :not_found}

  @doc "The card a message is, or not there (any other message, or none)."
  @spec card(Message.t() | nil) :: {:ok, Cards.t()} | {:error, :not_found}
  def card(%Message{kind: :approval, card: %Cards{} = card}), do: {:ok, card}
  def card(_message), do: {:error, :not_found}

  @doc "An owner's tap's body: `{answer: approve | decline}`."
  @spec parse_answer(term()) :: {:ok, Answer.t()} | {:error, refusal()}
  def parse_answer(%{"answer" => "approve"}), do: {:ok, %Answer{action: :approve, words: "Ship it"}}
  def parse_answer(%{"answer" => "decline"}), do: {:ok, %Answer{action: :decline, words: "Not yet"}}
  def parse_answer(%{"answer" => answer}) when is_binary(answer), do: {:error, {:invalid, :answer, :unknown}}
  def parse_answer(_body), do: {:error, :not_a_request}

  @doc "What `caller` doing `action` to `card` comes to, with the machine's refusal as the chat's."
  @spec decide(Cards.t(), Cards.action(), Cards.caller()) :: {:ok, Cards.effect()} | {:error, refusal()}
  def decide(card, action, caller) do
    with {:error, refusal} <- Cards.decide(card, action, caller), do: {:error, reason(refusal)}
  end

  @doc "Whether the caller may post a card whose ref is (`taken?`) or is not already this workspace's."
  @spec decide_post(Cards.caller(), boolean()) :: :ok | {:error, refusal()}
  def decide_post(caller, taken?) do
    with {:error, refusal} <- Cards.post(caller, taken?), do: {:error, reason(refusal)}
  end

  @doc "The machine's refusal as the chat's reason."
  @spec reason(Cards.refusal()) :: refusal()
  def reason(:not_found), do: :not_found
  def reason(:deployer_only), do: :deployer_only
  def reason(:answered), do: {:card, :answered}
  def reason(:withdrawn), do: {:card, :withdrawn}
  def reason(:not_pending), do: {:card, :not_pending}
  def reason(:not_approved), do: {:card, :not_approved}
  def reason(:spent), do: {:card, :spent}
  def reason(:ref_taken), do: {:card, :ref_taken}

  @doc """
  An owner's answer that did not land (its write is guarded `WHERE
  approval_state = 'pending'`), read from the card as it is now: the
  deployer withdrew it; another owner's tap landed first; or it is still
  pending, so the answerer's own role was taken (for them it is not
  there, as for a member).
  """
  @spec lost_answer(Message.t() | nil) :: refusal()
  def lost_answer(%Message{card: %Cards{state: :withdrawn}}), do: {:card, :withdrawn}
  def lost_answer(%Message{card: %Cards{state: :pending}}), do: :not_found
  def lost_answer(_now), do: {:card, :answered}

  @doc "A withdrawal that did not land: withdrawn already is the same answer; an owner's tap landing first is 409."
  @spec lost_withdraw(Message.t() | nil) :: {:ok, false} | {:error, refusal()}
  def lost_withdraw(%Message{card: %Cards{state: :withdrawn}}), do: {:ok, false}
  def lost_withdraw(_now), do: {:error, {:card, :not_pending}}

  @doc """
  A card's fields as the agent sends them (each a string or nil): a
  title of one line, words that may be empty, a ref
  (`Aveline.Chat.Rules.check_ref/1`). Checked in this order.
  """
  @spec parse_card(String.t() | nil, String.t() | nil, String.t() | nil) :: {:ok, PostCard.t()} | {:error, refusal()}
  def parse_card(title, body, ref) do
    with {:ok, title} <- card_title(title),
         {:ok, body} <- Rules.check_text(body || "", true),
         {:ok, ref} <- Rules.check_ref(ref || "") do
      {:ok, %PostCard{title: title, body: body, ref: ref}}
    end
  end

  defp card_title(nil), do: {:error, {:invalid, :card_title, :missing}}

  defp card_title(title) do
    case Rules.one_line(title, Rules.max_card_title()) do
      "" -> {:error, {:invalid, :card_title, :missing}}
      t -> {:ok, t}
    end
  end
end
