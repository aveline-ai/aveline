defmodule Aveline.SignIn.RulesTest do
  @moduledoc """
  Every rule of signing in (docs/identity.md), as data: ermwut's
  auth_handler_test rules, translated.
  """
  use ExUnit.Case, async: true

  alias Aveline.Limiter.Bucket
  alias Aveline.SignIn.{Pending, Rules}

  describe "an address" do
    test "is compared trimmed and lower case, and loosely shaped" do
      assert Rules.parse_address("  Her@Example.COM ") == {:ok, "her@example.com"}

      for bad <- ["her@example.", "her@.com", "nobody", "@example.com", "a b@example.com", "a@b@c.com", "", nil, 42] do
        assert Rules.parse_address(bad) == {:error, :not_an_address}, inspect(bad)
      end

      assert Rules.parse_address(String.duplicate("a", 250) <> "@x.io") == {:error, :not_an_address}
    end
  end

  describe "a code" do
    test "is six digits out of whatever was typed, or a dead sign-in" do
      assert Rules.parse_code("482913") == {:ok, "482913"}
      assert Rules.parse_code("482 913") == {:ok, "482913"}
      assert Rules.parse_code("004821") == {:ok, "004821"}

      for bad <- ["48291", "4829134", "abcdef", "", nil] do
        assert Rules.parse_code(bad) == {:error, :dead}, inspect(bad)
      end
    end

    test "five tries: a miss counts, the fifth kills it, a match spends it" do
      assert Rules.code_attempts() == 5
      assert Rules.code_verdict(0, 5, true) == :match
      assert Rules.code_verdict(4, 5, true) == :match

      for attempts <- 0..3 do
        assert Rules.code_verdict(attempts, 5, false) == {:wrong, attempts + 1}
      end

      assert Rules.code_verdict(4, 5, false) == {:dead, 5}
    end

    test "a sign-in lives fifteen minutes" do
      assert Rules.ttl_s() == 900
    end
  end

  describe "next" do
    test "a sign-in can only be aimed at this site" do
      assert Rules.local_path("/somewhere/deep") == "/somewhere/deep"
      assert Rules.where_next("/somewhere/deep") == "/somewhere/deep"

      dropped = [
        "//evil.example.com",
        "https://evil.example.com/",
        "somewhere/deep",
        "/back\\slash",
        "/with space",
        "javascript:alert(1)",
        "/",
        "/\t/evil.example.com",
        "/\n/evil.example.com",
        "/\r/evil.example.com",
        "/" <> String.duplicate("a", 200),
        nil,
        42
      ]

      for path <- dropped, do: assert(Rules.local_path(path) == nil, inspect(path))
      assert Rules.where_next("//evil.example.com") == "/"
      assert Rules.where_next(nil) == "/"
    end
  end

  describe "the buckets a start reserves" do
    @budget [
      browser: [limit: 10, window_s: 3_600],
      address: [limit: 30, window_s: 3_600],
      source: [limit: 20, window_s: 3_600],
      global: [limit: 200, window_s: 86_400]
    ]

    test "browser, address, source and everybody's, each with its own ceiling" do
      assert Rules.buckets("her@example.com", "b1", "s1", @budget) == [
               %Bucket{key: "start:browser:b1", limit: 10, window_s: 3_600},
               %Bucket{key: "start:address:her@example.com", limit: 30, window_s: 3_600},
               %Bucket{key: "start:source:s1", limit: 20, window_s: 3_600},
               %Bucket{key: "start:global", limit: 200, window_s: 86_400}
             ]
    end

    test "no trusted source header: that bucket is left out, not shared by everyone" do
      keys = "her@example.com" |> Rules.buckets("b1", nil, @budget) |> Enum.map(& &1.key)
      assert keys == ["start:browser:b1", "start:address:her@example.com", "start:global"]
    end
  end

  describe "whether a start mails" do
    test "every allowance, account and mode" do
      table = [
        {:limited, :exists, :open, :silent},
        {:limited, :exists, :invite, :silent},
        {:limited, :exists, :closed, :silent},
        {:limited, :none, :open, :silent},
        {:limited, :none, :invite, :silent},
        {:limited, :none, :closed, :silent},
        {:allowed, :exists, :open, :send},
        {:allowed, :exists, :invite, :send},
        {:allowed, :exists, :closed, :send},
        {:allowed, :none, :open, :send},
        # invite is closed until invites exist (PR 7)
        {:allowed, :none, :invite, :silent},
        {:allowed, :none, :closed, :silent}
      ]

      for {allowance, account, mode, expected} <- table do
        assert Rules.decide_start(allowance, account, mode) == expected, inspect({allowance, account, mode})
      end
    end
  end

  describe "a spent token's account" do
    test "every account, mode and operator's create" do
      pending = fn create? -> %Pending{email: "a@b.co", next: nil, may_create: create?} end

      for create? <- [true, false], mode <- [:open, :invite, :closed] do
        assert Rules.decide_redeem(pending.(create?), "id-1", mode) == {:existing, "id-1"}
      end

      for mode <- [:open, :invite, :closed] do
        assert Rules.decide_redeem(pending.(true), nil, mode) == :create
      end

      assert Rules.decide_redeem(pending.(false), nil, :open) == :create
      assert Rules.decide_redeem(pending.(false), nil, :invite) == {:error, :signup_closed}
      assert Rules.decide_redeem(pending.(false), nil, :closed) == {:error, :signup_closed}
    end
  end

  describe "the mailed link's page" do
    test "says confirm for a live token, expired for anything else" do
      assert Rules.link_flags(%Pending{email: "a@b.co", next: "/w/x", may_create: false}) ==
               %{state: "confirm", email: "a@b.co", next: "/w/x"}

      assert Rules.link_flags(%Pending{email: "a@b.co", next: nil, may_create: false}).next == "/"
      assert Rules.link_flags(nil) == %{state: "expired"}
    end
  end
end
