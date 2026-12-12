defmodule Aveline.Releases.RulesTest do
  @moduledoc """
  What a release entry may hold (`Aveline.Releases.Rules`), ported from
  the Workshop's `Workshop.ReleasesRulesTest`: versions, shas, words,
  threads, ISO 8601 times and what is live. (Its tests of the handler on
  a stubbed store are `AvelineWeb.Chat.ReleasesTest`, on the database.)
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.Rules
  alias Aveline.Releases.Rules, as: Releases

  @sha "a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1a1"
  @other "b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2b2"
  # 2026-11-29T12:40:00Z.
  @now 1_795_956_000_000

  defp entry(n, sha) do
    %{
      id: n,
      version: "v#{n}",
      number: n,
      sha: sha,
      body: "Entry.",
      threads: [%{id: 7, title: "Point numbers"}],
      shipped_ms: @now - (600 - n) * 1000,
      inserted_ms: @now
    }
  end

  test "versions are v and a number" do
    assert Releases.check_version("v553") == {:ok, {"v553", 553}}
    assert Releases.check_version(" v7 ") == {:ok, {"v7", 7}}
    assert Releases.check_version("v007") == {:ok, {"v7", 7}}

    for bad <- ~w(553 v v0 v-1 v+1 v55a v1234567890) do
      assert {:error, _} = Releases.check_version(bad), bad
    end
  end

  test "a sha is the full commit" do
    assert Releases.check_sha(String.upcase(@sha)) == {:ok, @sha}
    assert {:error, _} = Releases.check_sha("a1a1a1a")
    assert {:error, _} = Releases.check_sha(String.duplicate("g", 40))
    assert {:error, _} = Releases.check_sha(@sha <> "a")
  end

  test "a SHA-256 repository's commit is 64 hex; nothing between, nothing over" do
    sha256 = String.duplicate("c3", 32)
    assert Releases.check_sha(sha256) == {:ok, sha256}
    assert Releases.check_sha(String.upcase(sha256)) == {:ok, sha256}
    assert Releases.check_sha(" " <> sha256 <> "\n") == {:ok, sha256}

    for n <- [39, 41, 50, 63, 65, 80] do
      assert {:error, _} = Releases.check_sha(String.slice(String.duplicate("ab", 40), 0, n)),
             "#{n}"
    end

    assert {:error, _} = Releases.check_sha(String.duplicate("g", 64))
    assert {:error, _} = Releases.check_sha(String.duplicate("c3", 32) <> "c3")
  end

  test "the words are plain and capped" do
    assert Releases.check_body("  Shipped.\r\nTwo lines.  ") == {:ok, "Shipped.\nTwo lines."}
    assert {:error, {:invalid, :release, :body_empty}} = Releases.check_body(" \n ")
    assert {:error, _} = Releases.check_body("a\0b")
    assert {:ok, _} = Releases.check_body(String.duplicate("x", 2000))
    assert {:error, _} = Releases.check_body(String.duplicate("x", 2001))
    # Few characters, many bytes: the byte cap holds too.
    family = "\u{1F468}\u{200D}\u{1F469}\u{200D}\u{1F467}\u{200D}\u{1F466}"
    assert String.length(String.duplicate(family, 400)) == 400
    assert {:error, _} = Releases.check_body(String.duplicate(family, 400))
    assert {:ok, _} = Releases.check_body(String.duplicate(family, 300))
    # Markup is only characters: kept as written, drawn as text.
    assert Releases.check_body("<b>hi</b>") == {:ok, "<b>hi</b>"}
  end

  test "threads are each named once and few" do
    assert Releases.check_thread_ids([3, 3, 4]) == {:ok, [3, 4]}
    assert {:error, _} = Releases.check_thread_ids([0])
    assert {:ok, _} = Releases.check_thread_ids([Rules.max_number()])
    assert {:error, _} = Releases.check_thread_ids([Rules.max_number() + 1])
    assert {:error, _} = Releases.check_thread_ids([99_999_999_999_999_999_999_999])
    assert {:error, _} = Releases.check_thread_ids(Enum.to_list(1..11))
  end

  test "times are ISO 8601 with a zone" do
    assert Releases.parse_time("2026-11-29T12:40:00Z") == {:ok, @now}
    assert Releases.parse_time("2026-11-29T07:40:00-05:00") == {:ok, @now}
    assert Releases.parse_time("2026-11-29T13:40:00+0100") == {:ok, @now}
    assert Releases.parse_time("2026-11-29 12:40Z") == {:ok, @now}
    assert Releases.parse_time("2026-11-29t12:40z") == {:ok, @now}
    assert Releases.parse_time("2026-11-29T12:40:00.250Z") == {:ok, @now + 250}
    assert Releases.parse_time("2026-11-29T12:40:00.2Z") == {:ok, @now + 200}
    assert Releases.parse_time("2024-02-29T23:59:59Z") == {:ok, 1_709_251_199_000}
    assert Releases.parse_time("1970-01-01T00:00:00Z") == {:ok, 0}

    for bad <- [
          "2026-11-29T12:40:00",
          "2026-02-30T12:40:00Z",
          "2025-02-29T12:40:00Z",
          "2026-11-29T24:00:00Z",
          "2026-11-29T12:40.5Z",
          "2026-11-29T12:40:00+15:00",
          "yesterday",
          "2026-11-29",
          "Z"
        ] do
      assert Releases.parse_time(bad) == :error, bad
    end

    assert Releases.check_time(nil, @now) == {:ok, @now}

    assert {:error, {:invalid, :release, :future}} =
             Releases.check_time("2026-11-29T13:40:00Z", @now)

    assert {:error, {:invalid, :release, :too_early}} =
             Releases.check_time("2025-01-01T00:00:00Z", @now)

    assert {:error, {:invalid, :release, :time_format}} = Releases.check_time("soon", @now)
  end

  test "the live version and the unrecorded build" do
    newest = entry(553, @sha)
    # This node runs the newest entry's commit: it is live, no note.
    l = Releases.live(newest, Releases.build(@sha))
    assert l.version == "v553" and l.matches and not l.unrecorded
    # A build no entry speaks for: a deploy not written up, or a rollback.
    l = Releases.live(newest, Releases.build(@other))
    assert not l.matches and l.unrecorded
    # A build that knows no commit (dev, "unknown"): nothing claimed.
    l = Releases.live(newest, Releases.build("unknown"))
    assert l.build == nil and not l.matches and not l.unrecorded
    # No entries yet: a known build has none.
    l = Releases.live(nil, Releases.build(@sha))
    assert l.version == nil and l.unrecorded
  end
end
