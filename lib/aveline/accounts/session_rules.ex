defmodule Aveline.Accounts.SessionRules do
  @moduledoc """
  Pure: data in, data out. When a signed-in browser's session is still
  someone (docs/identity.md, "Sessions"):

    * revoked (signed out, here or "everywhere"): nobody, for good;
    * past its year: nobody;
    * unused for 30 days: nobody (idle);
    * otherwise live, and its `last_seen_at` moves forward at most once an
      hour (so reading a session is not a write on every request).
  """
  alias Aveline.Accounts.SessionTimes

  @lifetime_s 365 * 86_400
  @idle_s 30 * 86_400
  @touch_s 3_600

  @spec lifetime_s() :: pos_integer()
  def lifetime_s, do: @lifetime_s

  @spec idle_s() :: pos_integer()
  def idle_s, do: @idle_s

  @spec state(SessionTimes.t(), DateTime.t()) :: :live | :revoked | :expired | :idle
  def state(%SessionTimes{revoked_at: %DateTime{}}, _now), do: :revoked

  def state(%SessionTimes{revoked_at: nil, expires_at: expires_at, last_seen_at: seen}, now) do
    cond do
      DateTime.compare(expires_at, now) != :gt -> :expired
      DateTime.diff(now, seen) >= @idle_s -> :idle
      true -> :live
    end
  end

  @doc "Whether a live session's `last_seen_at` is old enough to move forward."
  @spec touch?(SessionTimes.t(), DateTime.t()) :: boolean()
  def touch?(%SessionTimes{last_seen_at: seen}, now), do: DateTime.diff(now, seen) >= @touch_s
end
