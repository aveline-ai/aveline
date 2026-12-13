defmodule Aveline.Cards.Rules do
  @moduledoc """
  Pure: data in, data out. The approval card's state machine (docs/agents.md,
  "Cards"), the one place it is decided. A card is posted by a workspace's
  deployer, waits `pending`, and then, once and for good:

    * an **owner's tap** in a signed-in browser answers it, `approved` or
      `declined`, and the owner's role at that moment is recorded with the
      answer (a member, an agent and a stranger are all told the card is
      not there: no key reaches this);
    * or the **deployer withdraws** it while it is still pending.

  An approved card is **spent** once by the deployer; a second spend, at
  once or later, is refused `:spent` (its write is `WHERE spent_at IS NULL`,
  so of two at once exactly one lands). A card's `ref` names that one card in its workspace for good:
  once used, by a card in any state, no other card there may carry it (the
  same ref in another workspace is unrelated: `post/2` is asked with this
  workspace's answer alone).

  `verdict/1` is the agent's one approval check (`GET agent/approvals/:id`
  read by `aveline approved`), with its exit codes:

      approved 0   pending 10   declined 11   invalid 12   spent 13   withdrawn 14

  Every function decides and returns a value; none writes. The stores do
  the writes the answers name, each guarded in its own statement (`WHERE
  approval_state = 'pending'`), so of two racing writes only one lands.
  """

  @enforce_keys [:state, :spent, :answered_role]
  defstruct [:state, :spent, :answered_role]

  @type state :: :pending | :approved | :declined | :withdrawn
  @type role :: :owner | :member
  @type t :: %__MODULE__{state: state(), spent: boolean(), answered_role: role() | nil}

  @typedoc "Who asks: a person in a browser (by role), an agent (by kind), or nobody this workspace knows."
  @type caller :: {:person, role()} | {:agent, :deployer | :builder} | :stranger

  @type action :: {:answer, :approve | :decline} | :withdraw | :spend | :check

  @type refusal ::
          :not_found
          | :deployer_only
          | :answered
          | :withdrawn
          | :not_pending
          | :not_approved
          | :spent
          | :ref_taken

  @type effect ::
          {:answer, :approved | :declined, role()}
          | :withdraw
          | :already_withdrawn
          | :spend
          | {:verdict, verdict()}

  @type verdict :: :approved | :pending | :declined | :invalid | :spent | :withdrawn

  @doc "Every state a card may be in."
  @spec states() :: [state()]
  def states, do: [:pending, :approved, :declined, :withdrawn]

  @doc "Every caller kind there is."
  @spec callers() :: [caller()]
  def callers, do: [{:person, :owner}, {:person, :member}, {:agent, :deployer}, {:agent, :builder}, :stranger]

  @doc "Every action there is."
  @spec actions() :: [action()]
  def actions, do: [{:answer, :approve}, {:answer, :decline}, :withdraw, :spend, :check]

  @doc """
  Whether `caller` may post a card whose ref is or is not already taken in
  this workspace: the deployer, with a ref no card here has carried.
  """
  @spec post(caller(), boolean()) :: :ok | {:error, refusal()}
  def post({:agent, :deployer}, false), do: :ok
  def post({:agent, :deployer}, true), do: {:error, :ref_taken}
  def post({:agent, :builder}, _taken?), do: {:error, :deployer_only}
  def post({:person, _role}, _taken?), do: {:error, :not_found}
  def post(:stranger, _taken?), do: {:error, :not_found}

  @doc """
  What `caller` doing `action` to `card` comes to: `{:ok, effect}` (what to
  write, or what to answer) or `{:error, refusal}`.
  """
  @spec decide(t(), action(), caller()) :: {:ok, effect()} | {:error, refusal()}
  # Strangers, and people at an agent's door, never learn a card is there.
  def decide(_card, _action, :stranger), do: {:error, :not_found}

  # Answering: an owner's tap alone; a member is told it is not there, and
  # no agent key reaches the answer door at all.
  def decide(%__MODULE__{} = card, {:answer, answer}, {:person, :owner}), do: answer(card, answer)
  def decide(_card, {:answer, _}, {:person, :member}), do: {:error, :not_found}
  def decide(_card, {:answer, _}, {:agent, _kind}), do: {:error, :not_found}

  # The agent's acts: the deployer's alone; a builder is refused by name
  # (it is no stranger), a person never reaches the agent's doors.
  def decide(_card, action, {:person, _role}) when action in [:withdraw, :spend, :check],
    do: {:error, :not_found}

  def decide(_card, action, {:agent, :builder}) when action in [:withdraw, :spend, :check],
    do: {:error, :deployer_only}

  def decide(%__MODULE__{} = card, :withdraw, {:agent, :deployer}), do: withdraw(card)
  def decide(%__MODULE__{} = card, :spend, {:agent, :deployer}), do: spend(card)
  def decide(%__MODULE__{} = card, :check, {:agent, :deployer}), do: {:ok, {:verdict, verdict(card)}}

  defp answer(%__MODULE__{state: :pending}, :approve), do: {:ok, {:answer, :approved, :owner}}
  defp answer(%__MODULE__{state: :pending}, :decline), do: {:ok, {:answer, :declined, :owner}}
  defp answer(%__MODULE__{state: :withdrawn}, _answer), do: {:error, :withdrawn}
  defp answer(%__MODULE__{state: :approved}, _answer), do: {:error, :answered}
  defp answer(%__MODULE__{state: :declined}, _answer), do: {:error, :answered}

  defp withdraw(%__MODULE__{state: :pending}), do: {:ok, :withdraw}
  defp withdraw(%__MODULE__{state: :withdrawn}), do: {:ok, :already_withdrawn}
  defp withdraw(%__MODULE__{state: :approved}), do: {:error, :not_pending}
  defp withdraw(%__MODULE__{state: :declined}), do: {:error, :not_pending}

  defp spend(%__MODULE__{state: :approved, answered_role: :owner, spent: false}), do: {:ok, :spend}
  defp spend(%__MODULE__{state: :approved, answered_role: :owner, spent: true}), do: {:error, :spent}
  defp spend(%__MODULE__{state: :approved, answered_role: :member}), do: {:error, :not_approved}
  defp spend(%__MODULE__{state: :approved, answered_role: nil}), do: {:error, :not_approved}
  defp spend(%__MODULE__{state: :pending}), do: {:error, :not_approved}
  defp spend(%__MODULE__{state: :declined}), do: {:error, :not_approved}
  defp spend(%__MODULE__{state: :withdrawn}), do: {:error, :not_approved}

  @doc """
  The approval check's word for a card: withdrawn first (never an
  approval, whatever else it says), then spent (never twice), then
  approved only when an owner's answer stands (the role recorded at the
  tap), then pending or declined. Anything else (an approval whose
  recorded role is not an owner's) is invalid.
  """
  @spec verdict(t()) :: verdict()
  def verdict(%__MODULE__{state: :withdrawn}), do: :withdrawn
  def verdict(%__MODULE__{spent: true}), do: :spent
  def verdict(%__MODULE__{state: :approved, answered_role: :owner}), do: :approved
  def verdict(%__MODULE__{state: :approved, answered_role: _other}), do: :invalid
  def verdict(%__MODULE__{state: :pending}), do: :pending
  def verdict(%__MODULE__{state: :declined}), do: :declined

  @doc "The exit code `aveline approved` gives for a verdict."
  @spec exit_code(verdict()) :: 0 | 10 | 11 | 12 | 13 | 14
  def exit_code(:approved), do: 0
  def exit_code(:pending), do: 10
  def exit_code(:declined), do: 11
  def exit_code(:invalid), do: 12
  def exit_code(:spent), do: 13
  def exit_code(:withdrawn), do: 14

  @doc """
  The verdict as the agent's script reads the card's facts off the wire
  (`GET agent/approvals/:id`, the `approval` object): the card it asked
  for (`card_id`, `ref`), or `:invalid`. Fails closed: any shape it does
  not expect is `:invalid`. This is the Workshop script's `json_verdict` (and `aveline approved`'s reading),
  written once more so the server's facts and the script's reading of
  them are tested together.
  """
  @spec verdict_of_facts(term(), integer(), String.t()) :: verdict()
  def verdict_of_facts(%{"id" => id, "ref" => ref} = a, card_id, ref) when is_integer(id) and id == card_id do
    cond do
      a["state"] == "withdrawn" or a["withdrawn"] === true -> :withdrawn
      a["spent"] === true -> :spent
      a["spent"] !== false -> :invalid
      Map.has_key?(a, "withdrawn") and a["withdrawn"] !== false -> :invalid
      approved_by_owner?(a) -> :approved
      a["state"] == "pending" -> :pending
      a["state"] == "declined" -> :declined
      true -> :invalid
    end
  end

  def verdict_of_facts(_facts, _card_id, _ref), do: :invalid

  defp approved_by_owner?(%{
         "state" => "approved",
         "approved_by_owner" => true,
         "answered_by" => %{"role_at_answer" => "owner"}
       }),
       do: true

  defp approved_by_owner?(_facts), do: false

  @doc "A card's state as the database writes it, read back."
  @spec parse_state(String.t()) :: {:ok, state()} | :error
  def parse_state("pending"), do: {:ok, :pending}
  def parse_state("approved"), do: {:ok, :approved}
  def parse_state("declined"), do: {:ok, :declined}
  def parse_state("withdrawn"), do: {:ok, :withdrawn}
  def parse_state(_other), do: :error

  @doc "A card as the store reads it (`state`, `spent_ms`, `answered_role` strings), as this module's struct."
  @spec from_row(map()) :: t()
  def from_row(%{state: state, spent_ms: spent_ms, answered_role: role}) do
    {:ok, state} = parse_state(state)
    %__MODULE__{state: state, spent: spent_ms != nil, answered_role: role_atom(role)}
  end

  defp role_atom("owner"), do: :owner
  defp role_atom("member"), do: :member
  defp role_atom(nil), do: nil
end
