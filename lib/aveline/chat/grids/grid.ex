defmodule Aveline.Chat.Grids.Grid do
  @moduledoc """
  Pure: data in, data out. A mock grid as decisions see it
  (`Aveline.Chat.Grids.Rules.check/2`): the variants (columns) and pages
  (rows) by name, and each image in one cell by their indexes.
  """

  defmodule Cell do
    @moduledoc "One cell: the variant's and the page's index, and the image's index among those sent."
    @enforce_keys [:variant, :page, :image]
    defstruct @enforce_keys

    @type t :: %__MODULE__{variant: non_neg_integer(), page: non_neg_integer(), image: non_neg_integer()}
  end

  @enforce_keys [:variants, :pages, :cells]
  defstruct @enforce_keys

  @type t :: %__MODULE__{variants: [String.t()], pages: [String.t()], cells: [Cell.t()]}
end
