defmodule Aveline.Limiter do
  @moduledoc """
  The counts behind every rate limit, in this node's memory (a runtime
  concern, so a process): the sign-in mail's buckets (docs/identity.md,
  "Rate limits") and workspace creation (5 an hour an account). The arithmetic is
  `Aveline.Limiter.Rules`; this process only serialises reservations and
  keeps the counts, so a reservation is all its buckets or none.

  Best effort: per node, emptied by a restart. A refusal logs only the
  policy ("sign-in mail limited: address"), never a key. A limiter that
  does not answer fails open: being unable to sign in is worse than a few
  extra mails. Nothing here is a security control on its own: a token is
  still hashed, single use, fifteen minutes and five tries.
  """
  use GenServer
  require Logger

  alias Aveline.Limiter.{Bucket, Rules}

  @call_timeout 250

  @spec start_link(keyword()) :: GenServer.on_start()
  def start_link(opts), do: GenServer.start_link(__MODULE__, opts, name: __MODULE__)

  @doc "Reserve one use from every bucket at `now` (unix seconds), or none."
  @spec reserve([Bucket.t()], integer()) :: :allowed | :limited
  def reserve(buckets, now) do
    GenServer.call(__MODULE__, {:reserve, buckets, now}, @call_timeout)
  catch
    :exit, _ -> :allowed
  end

  @doc "Forget every count. Tests only."
  @spec reset() :: :ok
  def reset, do: GenServer.call(__MODULE__, :reset)

  @impl true
  def init(_opts), do: {:ok, %{}}

  @impl true
  def handle_call({:reserve, buckets, now}, _from, entries) do
    case Rules.reserve(entries, buckets, now) do
      {:ok, updated} ->
        {:reply, :allowed, Map.merge(prune(entries, now), updated)}

      {:refused, key, _retry_after_s} ->
        Logger.warning("#{policy(key)} limited")
        {:reply, :limited, entries}
    end
  end

  def handle_call(:reset, _from, _entries), do: {:reply, :ok, %{}}

  # Entries a day past their start can hold no live window (the longest
  # window is a day): dropped as new ones are written.
  defp prune(entries, now), do: Map.filter(entries, fn {_key, {started, _count}} -> now - started < 86_400 end)

  defp policy("start:global"), do: "sign-in mail: global"
  defp policy("start:browser:" <> _), do: "sign-in mail: browser"
  defp policy("start:address:" <> _), do: "sign-in mail: address"
  defp policy("start:source:" <> _), do: "sign-in mail: source"
  defp policy("workspaces:create:" <> _), do: "workspace creation"
  defp policy("workspaces:default:" <> _), do: "default workspace"
  defp policy("news:" <> _), do: "workspace news"
  defp policy(_other), do: "unknown bucket"
end
