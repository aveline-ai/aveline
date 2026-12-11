defmodule Aveline.Chat.Grids.Rules do
  @moduledoc """
  Pure: data in, data out. Mock grids (lifted from the Workshop's
  `Workshop.Grids`; docs/api.md, "Mock grids"): an agent's message whose
  images are a table, the variants as columns and the pages as rows, each
  image in one cell (a cell may be missing). The images are the message's
  own (`files`); `grids` holds only the layout.
  """

  @doc "The most images a grid's message carries (under the same 6 MB each, 24 MB together)."
  @spec max_images() :: pos_integer()
  def max_images, do: 24

  @doc "The most variants (columns) and pages (rows) a grid has."
  @spec max_variants() :: pos_integer()
  def max_variants, do: 6
  @spec max_pages() :: pos_integer()
  def max_pages, do: 12

  @doc """
  A grid as the agent sends it, beside `count` images in order: `%{"variants"
  => [name], "pages" => [name], "cells" => [%{"variant" => name, "page" =>
  name, "image" => index}]}` (or the same as a JSON string, from a
  multipart form). Names are one line of 1 to 40 characters, each once;
  every image stands in exactly one cell; a cell holds one image.
  `{:ok, %{variants, pages, cells: [%{variant: i, page: j, image: k}]}}`.
  """
  @spec check(term(), non_neg_integer()) :: {:ok, map()} | {:error, String.t()}
  def check(raw, count) when is_binary(raw) do
    case Jason.decode(raw) do
      {:ok, map} -> check(map, count)
      _ -> {:error, "A grid is JSON: {variants, pages, cells}."}
    end
  end

  def check(%{} = g, count) do
    with {:ok, variants} <- names(g["variants"], max_variants(), "variant"),
         {:ok, pages} <- names(g["pages"], max_pages(), "page"),
         {:ok, cells} <- cells(g["cells"], variants, pages, count) do
      {:ok, %{variants: variants, pages: pages, cells: cells}}
    end
  end

  def check(_, _), do: {:error, "A grid is {variants, pages, cells}."}

  defp names(list, max, what) when is_list(list) and list != [] and length(list) <= max do
    Enum.reduce_while(list, {:ok, []}, fn raw, {:ok, acc} ->
      case is_binary(raw) && Aveline.Chat.Rules.check_line(raw, 40, "A #{what}'s name") do
        {:ok, name} ->
          if name in acc,
            do: {:halt, {:error, "Each #{what} once: #{name} twice."}},
            else: {:cont, {:ok, acc ++ [name]}}

        {:error, sentence} ->
          {:halt, {:error, sentence}}

        _ ->
          {:halt, {:error, "A #{what}'s name is words."}}
      end
    end)
  end

  defp names(_, max, what), do: {:error, "A grid has 1 to #{max} #{what}s."}

  defp cells(list, variants, pages, count) when is_list(list) do
    result =
      Enum.reduce_while(list, {:ok, []}, fn
        %{"variant" => v, "page" => p, "image" => k}, {:ok, acc} when is_integer(k) ->
          vi = Enum.find_index(variants, &(&1 == v))
          pi = Enum.find_index(pages, &(&1 == p))

          cond do
            vi == nil or pi == nil ->
              {:halt, {:error, "A cell names a variant and a page of the grid."}}

            k < 0 or k >= count ->
              {:halt, {:error, "A cell's image is one of the images sent (0 to #{count - 1})."}}

            Enum.any?(acc, &(&1.variant == vi and &1.page == pi)) ->
              {:halt, {:error, "One image a cell: #{v} · #{p} twice."}}

            Enum.any?(acc, &(&1.image == k)) ->
              {:halt, {:error, "Each image in one cell."}}

            true ->
              {:cont, {:ok, acc ++ [%{variant: vi, page: pi, image: k}]}}
          end

        _, _ ->
          {:halt, {:error, "A cell is {variant, page, image}."}}
      end)

    case result do
      {:ok, cells} when length(cells) == count and count > 0 -> {:ok, cells}
      {:ok, _} -> {:error, "Every image stands in one cell of the grid."}
      error -> error
    end
  end

  defp cells(_, _, _, _), do: {:error, "A grid's cells are a list."}
end
