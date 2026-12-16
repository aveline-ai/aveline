defmodule Aveline.Docs.SearchSlots do
  @moduledoc """
  How many docs searches this node runs at once (lifted from the Workshop's `Workshop.Docs.SearchSlots`): at most `per_node/0`, so searches never take
  more than that many of the host's pool connections. A search past it
  waits briefly (`wait_ms/0`, asking again every `@step_ms`), then is
  refused (`:busy`, 429 `search_busy`).

  The counting, and a slot whose process dies, are `Aveline.Slots`'.
  """
  alias Aveline.Slots

  @per_node 2
  @wait_ms 500
  @step_ms 25

  @spec per_node() :: pos_integer()
  def per_node, do: @per_node
  @spec wait_ms() :: pos_integer()
  def wait_ms, do: @wait_ms

  @spec child_spec(term()) :: Supervisor.child_spec()
  def child_spec(_), do: Slots.child_spec(name: __MODULE__, limit: @per_node)

  @doc "Take a slot, waiting up to `wait_ms/0`: `{:ok, ref}` or `:busy`."
  @spec acquire() :: {:ok, reference()} | :busy
  def acquire, do: acquire(System.monotonic_time(:millisecond) + @wait_ms)

  defp acquire(deadline) do
    case Slots.acquire(__MODULE__) do
      {:ok, ref} ->
        {:ok, ref}

      :busy ->
        if System.monotonic_time(:millisecond) + @step_ms > deadline do
          :busy
        else
          Process.sleep(@step_ms)
          acquire(deadline)
        end
    end
  end

  @doc "Give a slot back (once; a second time does nothing)."
  @spec release(reference()) :: :ok
  def release(ref), do: Slots.release(__MODULE__, ref)

  @doc "How many are held now."
  @spec held() :: non_neg_integer()
  def held, do: Slots.held(__MODULE__)
end
