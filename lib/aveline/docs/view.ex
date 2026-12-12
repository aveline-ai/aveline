defmodule Aveline.Docs.View do
  @moduledoc """
  A saved view as the doors see it (a row of `doc_views`,
  `Aveline.Docs.Views`): its slug and name, the tags a doc must carry, an
  optional "edited within" window, a scope to group a board by, its order
  and layout, and who last changed it (`by` their name, `who` in full).
  """

  @enforce_keys [:slug, :name, :tags, :edited_days, :group_by, :sort, :layout, :by, :who, :at_ms]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          slug: String.t(),
          name: String.t(),
          tags: [String.t()],
          edited_days: pos_integer() | nil,
          group_by: String.t() | nil,
          sort: String.t(),
          layout: String.t(),
          by: String.t(),
          who: map(),
          at_ms: integer()
        }
end
