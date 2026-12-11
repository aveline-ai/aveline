defmodule Aveline.Limiter.Rules do
  @moduledoc """
  Pure: data in, data out. The arithmetic of a fixed-window rate limit,
  all buckets or none: given what each bucket has used in its live window
  and the time, either every bucket has room (and these are their new
  counts) or the request is refused, naming the full bucket that frees up
  last and how long until it does. `Aveline.Limiter` holds the counts.

  A window starts at a bucket's first use and lasts `window_s`.
  """

  alias Aveline.Limiter.Bucket

  @typedoc "What a bucket has used: when its window started, and how many."
  @type entry :: {started :: integer(), count :: non_neg_integer()}

  @spec reserve(%{optional(String.t()) => entry()}, [Bucket.t()], integer()) ::
          {:ok, %{String.t() => entry()}} | {:refused, String.t(), pos_integer()}
  def reserve(entries, buckets, now) do
    live = Enum.map(buckets, fn bucket -> {bucket, live(Map.get(entries, bucket.key), bucket, now)} end)

    case Enum.filter(live, fn {bucket, {_started, count}} -> count >= bucket.limit end) do
      [] ->
        {:ok, Map.new(live, fn {bucket, {started, count}} -> {bucket.key, {started, count + 1}} end)}

      full ->
        {bucket, {started, _count}} =
          Enum.max_by(full, fn {bucket, {started, _count}} -> started + bucket.window_s end)

        {:refused, bucket.key, max(started + bucket.window_s - now, 1)}
    end
  end

  # The bucket's count in its live window, or a fresh window from now.
  @spec live(entry() | nil, Bucket.t(), integer()) :: entry()
  defp live({started, count}, %Bucket{window_s: window_s}, now) when now - started < window_s,
    do: {started, count}

  defp live(_stale_or_nil, _bucket, now), do: {now, 0}
end
