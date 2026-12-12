defmodule Aveline.Chat.Facts do
  @moduledoc """
  Pure: data in, data out. The chat's rows as its decisions see them:
  typed facts read once from a store's row (`thread/1`, `message/1`,
  `agent/1`), with every closed set an atom (an agent's kind, a message's
  kind, a status's state). A decision takes these, never a row; the wire
  (`Aveline.Chat.Wire`) still reads the rows it renders.
  """

  alias Aveline.Agents.Agent
  alias Aveline.Cards.Rules, as: Cards

  @typedoc "The two kinds of agent key."
  @type agent_kind :: :deployer | :builder

  @typedoc "What a message is (the database's `messages_kind`): a person's text, answer or move; an agent's text, status, card or handover."
  @type message_kind :: :text | :answer | :move | :status | :approval | :handover

  @typedoc "What an agent says it is doing in a thread (`idle` clears it, and is never stored)."
  @type status_state :: :idle | :thinking | :building | :gate | :deploying | :waiting | :queued

  defmodule Actor do
    @moduledoc "An agent as a decision sees it: its kind and its row's id."
    @enforce_keys [:kind, :id]
    defstruct @enforce_keys

    @type t :: %__MODULE__{kind: Aveline.Chat.Facts.agent_kind(), id: pos_integer()}
  end

  defmodule Thread do
    @moduledoc """
    A thread as a decision sees it: who started it (nil: an agent), which
    agent owns it (`:deployer`, or `{:builder, id}`), whether it is
    archived, its newest message's id and whether a status shows on it.
    """
    @enforce_keys [:id, :created_by, :owner, :archived, :last_message_id, :status?]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            id: pos_integer(),
            created_by: String.t() | nil,
            owner: :deployer | {:builder, pos_integer()},
            archived: boolean(),
            last_message_id: non_neg_integer() | nil,
            status?: boolean()
          }
  end

  defmodule Message do
    @moduledoc "A message as a decision sees it: its kind, who wrote it (`:agent` or `{:person, id}`) and its card, if it is one."
    @enforce_keys [:id, :thread_id, :kind, :author, :card]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            id: pos_integer(),
            thread_id: pos_integer(),
            kind: Aveline.Chat.Facts.message_kind(),
            author: :agent | {:person, String.t()},
            card: Cards.t() | nil
          }
  end

  @doc "An agent's kind from its row's word."
  @spec agent_kind(String.t()) :: agent_kind()
  def agent_kind("deployer"), do: :deployer
  def agent_kind("builder"), do: :builder

  @doc "The agent the door let in, as a decision sees it."
  @spec agent(Agent.t()) :: Actor.t()
  def agent(%Agent{kind: kind, id: id}), do: %Actor{kind: agent_kind(kind), id: id}

  @doc "A thread row (`Aveline.Chat.Store.Threads`) as a fact."
  @spec thread(map()) :: Thread.t()
  def thread(row) do
    %Thread{
      id: row.id,
      created_by: row.created_by,
      owner: owner(Map.get(row, :agent)),
      archived: row.archived,
      last_message_id: row.last_message_id,
      status?: row.status != nil
    }
  end

  defp owner(%{id: id}), do: {:builder, id}
  defp owner(nil), do: :deployer

  @doc "A message row (`Aveline.Chat.Store.Messages`) as a fact."
  @spec message(map()) :: Message.t()
  def message(row) do
    kind = message_kind(row.kind)

    %Message{
      id: row.id,
      thread_id: row.thread_id,
      kind: kind,
      author: author(row.author),
      card: card(kind, Map.get(row, :card))
    }
  end

  defp author(:agent), do: :agent
  defp author(%{user_id: id}), do: {:person, id}

  defp card(:approval, %{} = card), do: Cards.from_row(card)
  defp card(_kind, _card), do: nil

  @doc "A message's kind from its row's word."
  @spec message_kind(String.t()) :: message_kind()
  def message_kind("text"), do: :text
  def message_kind("answer"), do: :answer
  def message_kind("move"), do: :move
  def message_kind("status"), do: :status
  def message_kind("approval"), do: :approval
  def message_kind("handover"), do: :handover

  @doc "Every state a status may say, in the order the refusal lists them."
  @spec status_states() :: [status_state()]
  def status_states, do: [:idle, :thinking, :building, :gate, :deploying, :waiting, :queued]

  @doc "A state as the agent sends it, or :error."
  @spec status_state(term()) :: {:ok, status_state()} | :error
  def status_state(raw) when is_binary(raw) do
    case Enum.find(status_states(), &(Atom.to_string(&1) == raw)) do
      nil -> :error
      state -> {:ok, state}
    end
  end

  def status_state(_raw), do: :error
end
