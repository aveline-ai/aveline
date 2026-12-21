defmodule Aveline.Chat.Reviews.Review do
  @moduledoc """
  Pure: data in, data out. A person's review of a mock grid as decisions
  see it (`Aveline.Chat.Reviews.Rules`): the grid's message it is about,
  the cells marked (each picked, noted or both), one comment on the
  whole, the sender's client's id for the draft it was sent from (nil:
  none given), and `whole`: the variants picked on every page they have
  (two pages or more), by index, which only the words say
  (`Rules.words/1`; nothing stores or sends it), and `ask`, what the
  grid asked (`:look`: notes on pictures, no pick among them). `Target` is what a review is aimed at, as the door loaded it: a
  message of the workspace, its thread and its grid (nil: it carries
  none).
  """

  defmodule Item do
    @moduledoc """
    One cell marked: the variant's and the page's index in the grid and
    their names as they are now, the cell's image (`file_id`), whether it
    was picked, and the note (nil: none).
    """
    @enforce_keys [:variant, :page, :variant_name, :page_name, :file_id, :picked, :note]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            variant: non_neg_integer(),
            page: non_neg_integer(),
            variant_name: String.t(),
            page_name: String.t(),
            file_id: pos_integer(),
            picked: boolean(),
            note: String.t() | nil
          }
  end

  defmodule Target do
    @moduledoc "The message a review names, as the door loaded it: its id, its thread and its grid (nil: not a grid)."
    @enforce_keys [:message_id, :thread_id, :grid]
    defstruct @enforce_keys

    @type cell :: %{variant: non_neg_integer(), page: non_neg_integer(), file_id: pos_integer()}
    @type grid :: %{
            required(:variants) => [String.t()],
            required(:pages) => [String.t()],
            required(:cells) => [cell()],
            optional(:ask) => :pick | :look
          }
    @type t :: %__MODULE__{message_id: pos_integer(), thread_id: pos_integer(), grid: grid() | nil}
  end

  @enforce_keys [:grid_message_id, :items, :comment, :draft_id, :whole, :ask]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          grid_message_id: pos_integer(),
          items: [Item.t()],
          whole: [non_neg_integer()],
          ask: :pick | :look,
          comment: String.t() | nil,
          draft_id: String.t() | nil
        }

  @doc "A message's row (`Aveline.Chat.Store.Messages.message/2`, or nil: none) as a review's target."
  @spec target(map() | nil) :: Target.t() | nil
  def target(nil), do: nil
  def target(%{id: id, thread_id: thread_id} = row), do: %Target{message_id: id, thread_id: thread_id, grid: row[:grid]}
end
