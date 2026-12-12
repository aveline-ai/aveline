defmodule Aveline.Chat.Uploads do
  @moduledoc """
  Pure: data in, data out. A message's images, judged (lifted from the
  Workshop's `Workshop.Handlers.People`): first their sizes, before a byte
  of them is read (each at most 6 MB, 24 MB together, and a count by who
  sends them), then each file by its bytes (`Aveline.Chat.Image.sniff/1`:
  a PNG, JPEG, WebP or GIF). Refused whole, as a reason
  (`Aveline.Chat.Refusal`).

      :person  a person's message: up to 4
      :agent   an agent's message or card: up to 10
      :grid    an agent's mock grid: up to 24
  """

  alias Aveline.Chat.{Image, Rules}
  alias Aveline.Chat.Grids.Rules, as: GridRules

  @type cap :: :person | :agent | :grid

  @typedoc "An image as the store writes it: its sniffed type and size, and its bytes."
  @type upload :: %{content_type: String.t(), width: pos_integer(), height: pos_integer(), bytes: binary()}

  @type refusal :: {:invalid, :images, Aveline.Chat.Refusal.images_reason()}

  @doc "How many images a message may carry."
  @spec most(cap()) :: pos_integer()
  def most(:person), do: Rules.max_images()
  def most(:agent), do: Rules.max_agent_images()
  def most(:grid), do: GridRules.max_images()

  @doc "The files' sizes, before a byte of them is read."
  @spec check_sizes([non_neg_integer()], cap()) :: :ok | {:error, refusal()}
  def check_sizes(sizes, cap) do
    cond do
      length(sizes) > most(cap) -> {:error, {:invalid, :images, too_many(cap)}}
      Enum.any?(sizes, &(&1 > Rules.max_image_bytes())) -> {:error, {:invalid, :images, :too_big}}
      Enum.sum(sizes) > Rules.max_message_image_bytes() -> {:error, {:invalid, :images, :too_heavy}}
      true -> :ok
    end
  end

  defp too_many(:grid), do: {:too_many_in_grid, most(:grid)}
  defp too_many(cap), do: {:too_many, most(cap)}

  @doc "Every file: the sizes (`check_sizes/2`), then each an image by its bytes, in order."
  @spec check_images([binary()], cap()) :: {:ok, [upload()]} | {:error, refusal()}
  def check_images(files, cap) do
    with :ok <- check_sizes(Enum.map(files, &byte_size/1), cap) do
      files
      |> Enum.reduce_while({:ok, []}, fn bytes, {:ok, acc} ->
        case Image.sniff(bytes) do
          {:ok, s} -> {:cont, {:ok, [Map.put(s, :bytes, bytes) | acc]}}
          :error -> {:halt, {:error, {:invalid, :images, :not_an_image}}}
        end
      end)
      |> reversed()
    end
  end

  defp reversed({:ok, uploads}), do: {:ok, Enum.reverse(uploads)}
  defp reversed(error), do: error

  @doc "The bytes a message's images take."
  @spec bytes([upload()]) :: non_neg_integer()
  def bytes(uploads), do: Enum.reduce(uploads, 0, &(&2 + byte_size(&1.bytes)))
end
