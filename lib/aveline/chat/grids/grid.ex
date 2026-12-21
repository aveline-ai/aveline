defmodule Aveline.Chat.Grids.Grid do
  @moduledoc """
  Pure: data in, data out. A mock grid as decisions see it
  (`Aveline.Chat.Grids.Rules.check/2`): the variants (columns) and pages
  (rows) by name, each image in one cell by their indexes, and what it
  asks of who sees it (`ask`: a pick among the variants, or only a look).
  """

  defmodule Cell do
    @moduledoc "One cell: the variant's and the page's index, and the image's index among those sent."
    @enforce_keys [:variant, :page, :image]
    defstruct @enforce_keys

    @type t :: %__MODULE__{variant: non_neg_integer(), page: non_neg_integer(), image: non_neg_integer()}
  end

  @enforce_keys [:variants, :pages, :cells, :ask]
  defstruct @enforce_keys

  @type ask :: :pick | :look
  @type t :: %__MODULE__{variants: [String.t()], pages: [String.t()], cells: [Cell.t()], ask: ask()}
end
