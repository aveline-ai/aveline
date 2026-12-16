defmodule Aveline.Chat.Bell.Page do
  @moduledoc """
  Pure: data in, data out. A page of the bell from its two lists, the
  threads' entries (`Aveline.Chat.Bell.Rules.note/2`) and the agent events'
  (`Aveline.Agents.MyAgentDoors.bell_items/4`).
  """

  @doc """
  The newest `size` of both, and whether there are more. The first page
  also holds the unread agent events past it: the reader's mark on those is
  one moment for them all, so a busy week of threads must not keep the
  badge on with nothing new to see. They go before the page's last entry,
  whose moment is where the next page is asked from.
  """
  @spec of([map()], [map()], pos_integer(), boolean()) :: {[map()], boolean()}
  def of(threads, agents, size, first?) do
    {page, past} = Enum.sort_by(threads ++ agents, & &1.latest_ms, :desc) |> Enum.split(size)
    held = if first?, do: Enum.filter(past, &(&1.kind == "agent" and &1.unread)), else: []
    {front, last} = Enum.split(page, -1)
    {front ++ held ++ last, past != []}
  end
end
