defmodule Aveline.Docs.PinRules do
  @moduledoc """
  Pure: data in, data out. What a press of a pin does to a person's own
  pinned docs or views (docs/api.md, "Pins of docs and views"): a pin
  twice is once, an unpin of what is not pinned is nothing, and a person
  pins so many of each in a workspace at most.
  """

  @max 30

  @type thing :: :docs | :views
  @type facts :: %{pinned: boolean(), count: non_neg_integer()}
  @type act :: :pin | :unpin | :nothing

  @doc "The docs, and the views, one person may have pinned in a workspace."
  @spec max_pins() :: pos_integer()
  def max_pins, do: @max

  @doc """
  What to do, the person wanting it pinned or not, by whether it is now
  and how many of its kind they have.
  """
  @spec decide(thing(), boolean(), facts()) :: {:ok, act()} | {:error, {:conflict, {:pins_full, thing()}}}
  def decide(_thing, true, %{pinned: true}), do: {:ok, :nothing}
  def decide(thing, true, %{pinned: false, count: n}) when n >= @max, do: {:error, {:conflict, {:pins_full, thing}}}
  def decide(_thing, true, %{pinned: false}), do: {:ok, :pin}
  def decide(_thing, false, %{pinned: true}), do: {:ok, :unpin}
  def decide(_thing, false, %{pinned: false}), do: {:ok, :nothing}
end
