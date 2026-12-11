defmodule Aveline.Accounts.UsernameRulesTest do
  @moduledoc """
  Which usernames a new account tries, and what a typed username may be
  (ermwut's username_test, translated). No candidate counts anybody.
  """
  use ExUnit.Case, async: true

  alias Aveline.Accounts.UsernameRules, as: U

  @id "3f2a9c1e-0000-4000-8000-000000000000"

  defp numbered?("user" <> n) do
    case Integer.parse(n) do
      {n, ""} -> n in 10..99
      _ -> false
    end
  end

  defp numbered?(_), do: false

  test "a new account is a user with drawn numbers, then its id" do
    candidates = U.candidates_for(@id)
    drawn = Enum.take(candidates, 4)
    assert length(candidates) == 5
    assert Enum.all?(drawn, &numbered?/1)
    assert Enum.uniq(drawn) == drawn
    refute "user" in candidates
    for c <- candidates, do: assert(U.clean(c) == {:ok, c})
    assert List.last(candidates) == "user_3f2a9c"
  end

  test "the numbers are drawn, never a count, and the same account draws the same" do
    candidates = U.candidates_for(@id)
    refute "user1" in candidates
    refute "user2" in candidates
    numbers = candidates |> Enum.take(4) |> Enum.map(fn "user" <> n -> String.to_integer(n) end)
    refute numbers |> Enum.chunk_every(2, 1, :discard) |> Enum.all?(fn [a, b] -> b == a + 1 end)
    assert U.candidates_for("9b0d7e44-1111-4000-8000-000000000000") != candidates
    assert U.candidates_for(@id) == candidates
  end

  test "a username is three to twenty-four characters, trimmed, counted in graphemes" do
    assert U.clean("ab") == {:error, :too_short}
    assert U.clean(" a ") == {:error, :too_short}
    assert U.clean("Abe") == {:ok, "Abe"}
    assert U.clean("  Abe  ") == {:ok, "Abe"}
    assert U.clean("é́x") == {:error, :too_short}
    assert U.clean(String.duplicate("a", 24)) == {:ok, String.duplicate("a", 24)}
    assert U.clean(String.duplicate("a", 25)) == {:error, :too_long}
    assert U.clean("   ") == {:error, :blank}
    assert U.clean(nil) == {:error, :blank}
  end

  test "a username is printable" do
    for bad <- ["ab\u200Bcd", "ab\u202Ecd", "ab\tcd"], do: assert(U.clean(bad) == {:error, :unprintable})
    assert U.clean("Юлия") == {:ok, "Юлия"}
  end

  test "no username holds an @" do
    for bad <- ["zeta.search@example.com", "ana@", "ana＠x", "ana﹫x"],
        do: assert(U.clean(bad) == {:error, :has_at})

    assert U.clean("ana at home") == {:ok, "ana at home"}
  end

  test "the site's voices are never usernames, whatever their case, separators or lookalikes" do
    voices = [
      "agent",
      "Claude",
      "AVELINE",
      "system",
      "admin",
      "Support",
      "moderator",
      "deployer",
      "builder",
      " Agent ",
      "the_agent",
      "aveline-team",
      "Aveline.Official",
      "admin_staff",
      "Cl4ude",
      "adm1n",
      "suppor7",
      "agеnt",
      "сlaude",
      "ādmin",
      "adrnin",
      "a g e n t",
      "AGENT_BOT",
      "ádmin",
      "ＡＧＥＮＴ",
      "𝐀𝐠𝐞𝐧𝐭",
      "aɡent",
      "ꭺgent",
      "ꓮꓖꓰꓠꓔ",
      "aꓖent",
      "Ⲁgent",
      "ⲁgent",
      "agⴻnt",
      "4vel1ne"
    ]

    for name <- voices, do: assert(U.clean(name) == {:error, :site_voice}, name)
  end

  test "names near a voice are still names" do
    for name <- ["agent42", "Claudette", "avelinefan", "sysadmin2", "Charlie", "Юлия", "张伟明"],
        do: assert(U.clean(name) == {:ok, name}, name)
  end
end
