defmodule Aveline.Chat.Archive.Card do
  @moduledoc """
  Pure: data in, data out. The archive card as decisions see it
  (`Aveline.Chat.Archive.Rules`): its thread, its state, who asked for it
  (nil: the agent offered it) and when it was made. `Fill` is what an
  agent answers it with (ready: a summary and the questions the thread
  answers; not ready: what is still open); `Edit` is a person's change of
  a thread's record. `from_row/1` reads a card from its row
  (`Aveline.Chat.Archive.Store`).

  It is never an approval card: it has no ref, its states are its own,
  and nothing a deploy reads (`Aveline.Cards.Rules`,
  `Aveline.Chat.Wire.card_fact_json/1`) is made from it.
  """

  @typedoc "Checking, ready and not ready are live: a tap or the agent may still change them."
  @type state :: :checking | :ready | :not_ready | :archived | :kept | :cancelled | :withdrawn

  defmodule Fill do
    @moduledoc "An agent's answer to a card: ready (summary, questions) or not ready (the open things)."
    @enforce_keys [:state, :summary, :questions, :open]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            state: :ready | :not_ready,
            summary: String.t() | nil,
            questions: [String.t()],
            open: [String.t()]
          }
  end

  defmodule Edit do
    @moduledoc "A person's change of a thread's record: the summary (nil: none) and the questions."
    @enforce_keys [:summary, :questions, :at]
    defstruct @enforce_keys

    @type t :: %__MODULE__{summary: String.t() | nil, questions: [String.t()]}
  end

  @enforce_keys [:id, :thread_id, :state, :asked_by, :asked_ms]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: pos_integer(),
          thread_id: pos_integer(),
          state: state(),
          asked_by: String.t() | nil,
          asked_ms: integer()
        }

  @doc "A card's row as the card a decision takes."
  @spec from_row(map()) :: t()
  def from_row(%{id: id, thread_id: thread_id, state: state, asked_by: asked_by, asked_ms: asked_ms}) do
    %__MODULE__{
      id: id,
      thread_id: thread_id,
      state: state(state),
      asked_by: asked_by && asked_by.id,
      asked_ms: asked_ms
    }
  end

  @doc "A state from its row's word."
  @spec state(String.t()) :: state()
  def state("checking"), do: :checking
  def state("ready"), do: :ready
  def state("not_ready"), do: :not_ready
  def state("archived"), do: :archived
  def state("kept"), do: :kept
  def state("cancelled"), do: :cancelled
  def state("withdrawn"), do: :withdrawn
end
