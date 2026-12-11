defmodule Aveline.Accounts.SessionRulesTest do
  use ExUnit.Case, async: true

  alias Aveline.Accounts.{SessionRules, SessionTimes}
  alias AvelineWeb.SessionCookie

  @now ~U[2026-12-11 12:00:00Z]

  defp times(opts) do
    %SessionTimes{
      id: "s",
      expires_at: Keyword.get(opts, :expires_at, DateTime.add(@now, 86_400)),
      revoked_at: Keyword.get(opts, :revoked_at),
      last_seen_at: Keyword.get(opts, :last_seen_at, @now)
    }
  end

  test "every state: revoked, expired, idle, live" do
    day = 86_400

    table = [
      {[revoked_at: @now], :revoked},
      {[revoked_at: @now, expires_at: DateTime.add(@now, -1)], :revoked},
      {[expires_at: @now], :expired},
      {[expires_at: DateTime.add(@now, -1)], :expired},
      {[expires_at: DateTime.add(@now, -1), last_seen_at: DateTime.add(@now, -40 * day)], :expired},
      {[last_seen_at: DateTime.add(@now, -30 * day)], :idle},
      {[last_seen_at: DateTime.add(@now, -30 * day + 1)], :live},
      {[], :live}
    ]

    for {opts, expected} <- table, do: assert(SessionRules.state(times(opts), @now) == expected, inspect(opts))
  end

  test "a live session's last use moves forward at most once an hour" do
    refute SessionRules.touch?(times(last_seen_at: DateTime.add(@now, -3_599)), @now)
    assert SessionRules.touch?(times(last_seen_at: DateTime.add(@now, -3_600)), @now)
  end

  test "a year's life, thirty idle days" do
    assert SessionRules.lifetime_s() == 365 * 86_400
    assert SessionRules.idle_s() == 30 * 86_400
  end

  test "the cookie is __Host- wherever it is Secure" do
    assert SessionCookie.name(true) == "__Host-avl_session"
    assert SessionCookie.name(false) == "avl_session"
  end
end
