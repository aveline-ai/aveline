defmodule Aveline.Docs.Tag do
  @moduledoc """
  A tag as the doors see it (a row of `doc_tags`, `Aveline.Docs.Store`):
  its slug (`scope:value` or plain), description, colour, position in its
  scope, how many current docs carry it, and who last changed it, when.
  """

  @enforce_keys [:slug, :description, :color, :position, :count, :by, :at_ms]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          slug: String.t(),
          description: String.t(),
          color: String.t(),
          position: non_neg_integer() | nil,
          count: non_neg_integer(),
          by: map(),
          at_ms: integer()
        }
end
