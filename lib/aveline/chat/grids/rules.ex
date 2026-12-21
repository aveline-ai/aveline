defmodule Aveline.Chat.Grids.Rules do
  @moduledoc """
  Pure: data in, data out. Mock grids (lifted from the Workshop's
  `Workshop.Grids`; docs/api.md, "Mock grids"): an agent's message whose
  images are a table, the variants as columns and the pages as rows, each
  image in one cell (a cell may be missing). The images are the message's
  own (`files`); `grids` holds only the layout, and what the grid asks
  of the people who see it (`ask/1`): `:pick`, a choice among its
  variants, or `:look`, nothing but to be seen (a before and an after,
  the pages of something built). Said or not, a grid asks for a pick: so
  it was before a grid could say.
  """

  @doc "The most images a grid's message carries (under the same 6 MB each, 24 MB together)."
  @spec max_images() :: pos_integer()
  def max_images, do: 24

  @doc "The most variants (columns) and pages (rows) a grid has."
  @spec max_variants() :: pos_integer()
  def max_variants, do: 6
  @spec max_pages() :: pos_integer()
  def max_pages, do: 12

  alias Aveline.Chat.Grids.Grid
  alias Aveline.Chat.Grids.Grid.Cell

  @typedoc "A grid refused, as data (`Aveline.Chat.Refusal` says it)."
  @type refusal :: {:invalid, :grid, Aveline.Chat.Refusal.grid_reason()}

  @doc """
  A grid as the agent sends it, beside `count` images in order: `%{"variants"
  => [name], "pages" => [name], "cells" => [%{"variant" => name, "page" =>
  name, "image" => index}]}` (or the same as a JSON string, from a
  multipart form). Names are one line of 1 to 40 characters, each once;
  every image stands in exactly one cell; a cell holds one image. `"ask"`
  is `"pick"` (the same as leaving it out) or `"look"`.
  `{:ok, %Grid{variants, pages, cells: [%Cell{variant: i, page: j, image: k}], ask}}`.
  """
  @spec check(term(), non_neg_integer()) :: {:ok, Grid.t()} | {:error, refusal()}
  def check(raw, count) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, map} -> check(map, count)
      _ -> grid(:not_json)
    end
  end

  def check(%{} = g, count) do
    with {:ok, variants} <- names(g["variants"], max_variants(), :variant),
         {:ok, pages} <- names(g["pages"], max_pages(), :page),
         {:ok, cells} <- cells(g["cells"], variants, pages, count),
         {:ok, ask} <- asked(g["ask"]) do
      {:ok, %Grid{variants: variants, pages: pages, cells: cells, ask: ask}}
    end
  end

  def check(_, _), do: grid(:shape)

  defp grid(reason), do: {:error, {:invalid, :grid, reason}}

  defp asked(nil), do: {:ok, :pick}
  defp asked("pick"), do: {:ok, :pick}
  defp asked("look"), do: {:ok, :look}
  defp asked(_), do: grid(:ask)

  @doc """
  What a stored grid asks, from its `ask` column: `:look` only where it
  says so. Null (every grid from before the column, and one an older
  release wrote during a deploy) and anything else is `:pick`.
  """
  @spec ask(term()) :: Grid.ask()
  def ask("look"), do: :look
  def ask(_), do: :pick

  @doc "What a grid asks, as its column and the wire say it."
  @spec ask_word(Grid.ask()) :: String.t()
  def ask_word(:look), do: "look"
  def ask_word(:pick), do: "pick"

  defp names(list, max, what) when is_list(list) and list != [] and length(list) <= max do
    Enum.reduce_while(list, {:ok, []}, fn raw, {:ok, acc} ->
      case name(raw) do
        {:ok, name} ->
          if name in acc,
            do: {:halt, grid({:name, what, {:twice, name}})},
            else: {:cont, {:ok, acc ++ [name]}}

        {:error, line} ->
          {:halt, grid({:name, what, line})}
      end
    end)
  end

  defp names(_, _max, what), do: grid({:names, what, :count})

  defp name(raw) when is_binary(raw), do: Aveline.Line.check(raw, 40)
  defp name(_raw), do: {:error, :not_words}

  defp cells(list, variants, pages, count) when is_list(list) do
    result =
      Enum.reduce_while(list, {:ok, []}, fn
        %{"variant" => v, "page" => p, "image" => k}, {:ok, acc} when is_integer(k) ->
          vi = Enum.find_index(variants, &(&1 == v))
          pi = Enum.find_index(pages, &(&1 == p))

          cond do
            vi == nil or pi == nil ->
              {:halt, grid(:cell_unknown)}

            k < 0 or k >= count ->
              {:halt, grid({:cell_image, count})}

            Enum.any?(acc, &(&1.variant == vi and &1.page == pi)) ->
              {:halt, grid({:cell_twice, v, p})}

            Enum.any?(acc, &(&1.image == k)) ->
              {:halt, grid(:image_twice)}

            true ->
              {:cont, {:ok, acc ++ [%Cell{variant: vi, page: pi, image: k}]}}
          end

        _, _ ->
          {:halt, grid(:cell_shape)}
      end)

    case result do
      {:ok, cells} when length(cells) == count and count > 0 -> {:ok, cells}
      {:ok, _} -> grid(:uncovered)
      error -> error
    end
  end

  defp cells(_, _, _, _), do: grid(:cells_shape)
end
