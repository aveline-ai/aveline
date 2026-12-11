defmodule Aveline.Mail.LastLogin do
  @moduledoc """
  The last sign-in this node mailed, held in memory for the development
  endpoint `GET /dev/last-login` (how a browser script reads a link with
  no mailbox). Started only where `:dev_routes` is on; everywhere else
  `put/1` is a no-op, so a live token is never held anywhere but its own
  hashed row.
  """
  use Agent

  @spec start_link(keyword()) :: Agent.on_start()
  def start_link(_opts), do: Agent.start_link(fn -> nil end, name: __MODULE__)

  @spec put(map()) :: :ok
  def put(mail) do
    if Process.whereis(__MODULE__), do: Agent.update(__MODULE__, fn _ -> mail end)
    :ok
  end

  @spec get() :: map() | nil
  def get, do: if(Process.whereis(__MODULE__), do: Agent.get(__MODULE__, & &1))
end
