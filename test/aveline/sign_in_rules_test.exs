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

    test "the caller's buckets: browser, address and source, each with its own ceiling" do
      assert Rules.caller_buckets("her@example.com", "b1", "s1", @budget, :stranger) == [
               %Bucket{key: "start:browser:b1", limit: 10, window_s: 3_600},
               %Bucket{key: "start:address:her@example.com", limit: 30, window_s: 3_600},
               %Bucket{key: "start:source:s1", limit: 20, window_s: 3_600}
             ]
    end

    test "no trusted source header and no browser tag: those buckets are left out" do
      keys = "her@example.com" |> Rules.caller_buckets(nil, nil, @budget, :stranger) |> Enum.map(& &1.key)
      assert keys == ["start:address:her@example.com"]
    end

    test "a browser that signed in to the account before skips the address's bucket, never its own" do
      keys = "her@example.com" |> Rules.caller_buckets("b1", "s1", @budget, :remembered) |> Enum.map(& &1.key)
      assert keys == ["start:browser:b1", "start:source:s1"]
    end

    test "remembered tags: parsed from the cookie, five at most, newest first" do
      tag = fn n -> String.pad_leading(Integer.to_string(n), 43, "a") end
      assert Rules.remembered_tags(nil) == []
      assert Rules.remembered_tags("junk.#{tag.(1)}.also junk") == [tag.(1)]
      six = Enum.map_join(1..6, ".", tag)
      assert length(Rules.remembered_tags(six)) == 5
      assert Rules.remember([tag.(1), tag.(2)], tag.(2)) == [tag.(2), tag.(1)]
      assert Rules.remember(Enum.map(1..5, tag), tag.(9)) == [tag.(9) | Enum.map(1..4, tag)]
    end

    test "everybody's bucket is its own, asked only for a stranger's mail" do
      assert Rules.global_bucket(@budget) == %Bucket{key: "start:global", limit: 200, window_s: 86_400}
    end
  end

  describe "what a start does" do
    test "every caller allowance, account, mode and held invite" do
      expected = fn
        :limited, _account, _mode, _invited -> :silent
        :allowed, :exists, _mode, _invited -> {:issue, :mail}
        :allowed, :none, :open, _invited -> {:issue, :mail_within_global}
        # invite: only a browser holding a valid invite may make an account
        :allowed, :none, :invite, true -> {:issue, :mail_within_global}
        :allowed, :none, :invite, false -> {:issue, :no_mail}
        # closed: never, invite or not
        :allowed, :none, :closed, _invited -> {:issue, :no_mail}
      end

      for allowance <- [:allowed, :limited],
          account <- [:exists, :none],
          mode <- [:open, :invite, :closed],
          invited <- [true, false] do
        assert Rules.decide_start(allowance, account, mode, invited) == expected.(allowance, account, mode, invited),
               inspect({allowance, account, mode, invited})
      end
    end

    test "within the caller's limits every address gets a row: only the mail differs" do
      for account <- [:exists, :none], mode <- [:open, :invite, :closed], invited <- [true, false] do
        assert {:issue, _mail} = Rules.decide_start(:allowed, account, mode, invited)
      end
    end

    test "whether the mail goes, once everybody's bucket has answered" do
      table = [
        {:mail, :not_asked, :send},
        {:mail, :allowed, :send},
        {:mail, :limited, :send},
        {:mail_within_global, :allowed, :send},
        {:mail_within_global, :limited, :skip},
        {:no_mail, :not_asked, :skip},
        {:no_mail, :allowed, :skip}
      ]

      for {mail, global, expected} <- table, do: assert(Rules.decide_mail(mail, global) == expected)
      assert_raise FunctionClauseError, fn -> apply(Rules, :decide_mail, [:mail_within_global, :not_asked]) end
    end
  end

  describe "wrong codes across sign-ins" do
    test "the tenth in an hour kills every live code for the address" do
      assert Rules.strikes() == {10, 3_600}
      for n <- 1..9, do: assert(Rules.strike_verdict(n) == :counted)
      for n <- [10, 11, 50], do: assert(Rules.strike_verdict(n) == :kill_codes)
    end
  end

  describe "a spent token's account" do
    test "every account, mode, operator's create and held invite" do
      pending = fn create? -> %Pending{email: "a@b.co", next: nil, may_create: create?, invite_id: nil} end

      for create? <- [true, false], mode <- [:open, :invite, :closed], invited <- [true, false] do
        assert Rules.decide_redeem(pending.(create?), "id-1", mode, invited) == {:existing, "id-1"}
        if create?, do: assert(Rules.decide_redeem(pending.(true), nil, mode, invited) == :create)
      end

      table = [
        {:open, false, :create},
        {:open, true, :create},
        {:invite, true, :create},
        {:invite, false, {:error, :signup_closed}},
        {:closed, true, {:error, :signup_closed}},
        {:closed, false, {:error, :signup_closed}}
      ]

      for {mode, invited, expected} <- table,
          do: assert(Rules.decide_redeem(pending.(false), nil, mode, invited) == expected, inspect({mode, invited}))
    end
  end

  describe "the mailed link's page" do
    test "says confirm for a live token, expired for anything else" do
      assert Rules.link_flags(%Pending{email: "a@b.co", next: "/w/x", may_create: false, invite_id: nil}) ==
               %{state: "confirm", email: "a@b.co", next: "/w/x"}

      assert Rules.link_flags(%Pending{email: "a@b.co", next: nil, may_create: false, invite_id: nil}).next == "/"
      assert Rules.link_flags(nil) == %{state: "expired"}
    end
  end
end
