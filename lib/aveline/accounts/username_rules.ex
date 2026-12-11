defmodule Aveline.Accounts.UsernameRules do
  @moduledoc """
  Pure: data in, data out. An account's username: what every page shows
  instead of its email. Given at the first sign-in, changeable after,
  unique regardless of case (the citext column decides a race; this
  decides what to try and what a typed name may be). Lifted from ermwut's
  `guests/username.gleam`.

  No candidate counts anything: "user1, user2" would tell every visitor how
  few accounts there are. A new account is `user` with a two-digit number
  drawn from its id (`user42`), and last a piece of the id (`user_3f2a9c`).
  """

  @type refusal :: :blank | :too_long | :unprintable | :too_short | :has_at | :site_voice

  @min_length 3
  @max_length 24
  @tries 4
  @base "user"

  @doc "The fewest and most characters (graphemes) a username has."
  @spec bounds() :: {pos_integer(), pos_integer()}
  def bounds, do: {@min_length, @max_length}

  @doc """
  The names to try, in order, for a new account with this id: `user` and
  two-digit numbers drawn from the id, none twice, then one with a few of
  the id's characters, so a new account always gets a name. Deterministic.
  """
  @spec candidates_for(String.t()) :: [String.t()]
  def candidates_for(account_id) do
    numbered =
      1..(@tries * 6)
      |> Enum.map(fn n -> rem(draw(account_id <> "/number/" <> Integer.to_string(n)), 90) + 10 end)
      |> Enum.uniq()
      |> Enum.take(@tries)
      |> Enum.map(&(@base <> Integer.to_string(&1)))

    case account_id |> String.replace("-", "") |> String.slice(0, 6) do
      "" -> numbered
      tag -> numbered ++ [@base <> "_" <> tag]
    end
  end

  @doc """
  A typed username, trimmed, or why not: 3 to 24 characters, printable,
  no `@` in any form, and not a voice of the site's (`impostor?/1`).
  """
  @spec clean(term()) :: {:ok, String.t()} | {:error, refusal()}
  def clean(typed) when is_binary(typed) do
    name = String.trim(typed)

    cond do
      name == "" -> {:error, :blank}
      String.length(name) > @max_length -> {:error, :too_long}
      not printable?(name) -> {:error, :unprintable}
      String.length(name) < @min_length -> {:error, :too_short}
      email_like?(name) -> {:error, :has_at}
      impostor?(name) -> {:error, :site_voice}
      true -> {:ok, name}
    end
  end

  def clean(_typed), do: {:error, :blank}

  @doc "Whether a name holds an `@` (the full-width and small forms too)."
  @spec email_like?(String.t()) :: boolean()
  def email_like?(name), do: String.contains?(name, ["@", "\u{FF20}", "\u{FE6B}"])

  @doc """
  No Unicode "other": control, formatting (bidi overrides, zero-width
  joiners) or private-use characters.
  """
  @spec printable?(String.t()) :: boolean()
  def printable?(name) do
    String.valid?(name) and name |> String.to_charlist() |> Enum.all?(&(not control?(&1)))
  end

  @control_ranges [
    # Cc
    {0x0000, 0x001F},
    {0x007F, 0x009F},
    # Cf
    {0x00AD, 0x00AD},
    {0x0600, 0x0605},
    {0x061C, 0x061C},
    {0x06DD, 0x06DD},
    {0x070F, 0x070F},
    {0x08E2, 0x08E2},
    {0x180E, 0x180E},
    {0x200B, 0x200F},
    {0x202A, 0x202E},
    {0x2060, 0x2064},
    {0x2066, 0x206F},
    {0xFEFF, 0xFEFF},
    {0xFFF9, 0xFFFB},
    {0x110BD, 0x110BD},
    {0x110CD, 0x110CD},
    {0x13430, 0x1343F},
    {0x1BCA0, 0x1BCA3},
    {0x1D173, 0x1D17A},
    {0xE0001, 0xE007F},
    # Co (private use)
    {0xE000, 0xF8FF},
    {0xF0000, 0xFFFFD},
    {0x100000, 0x10FFFD}
  ]

  defp control?(point), do: Enum.any?(@control_ranges, fn {lo, hi} -> point >= lo and point <= hi end)

  # A non-negative number read off every character of the seed: a
  # polynomial hash, then SplitMix64's finalizer, so seeds a character
  # apart land far apart. Deterministic for a seed.
  @prime 2_305_843_009_213_693_951
  @mask64 0xFFFFFFFFFFFFFFFF

  defp draw(seed) do
    seed
    |> String.to_charlist()
    |> Enum.reduce(7, fn point, acc -> rem(acc * 131 + point, @prime) end)
    |> mix()
  end

  defp mix(z) do
    z = Bitwise.band(Bitwise.bxor(z, Bitwise.bsr(z, 30)) * 0xBF58476D1CE4E5B9, @mask64)
    z = Bitwise.band(Bitwise.bxor(z, Bitwise.bsr(z, 27)) * 0x94D049BB133111EB, @mask64)
    Bitwise.bxor(z, Bitwise.bsr(z, 31))
  end

  @doc "Names that speak for the site: an agent, the model behind it, the site and its staff."
  @spec voices() :: [String.t()]
  def voices, do: ~w(agent claude aveline system admin support moderator deployer builder)

  # Words that, beside a voice, still read as the voice ("aveline_team",
  # "the_agent"); a number is a person's ("admin1" is not one).
  @voice_affixes ["", "the", "team", "official", "staff", "hq", "bot"]

  @doc """
  Is this name a voice of the site's, or close enough to pass for one?
  Compared on `fold/1`: case, separators, invisible characters and common
  lookalikes (`0` for `o`, Cyrillic `а` for `a`) do not make a new name.
  """
  @spec impostor?(String.t()) :: boolean()
  def impostor?(name) do
    {folded, dropped} = fold_counting(name)

    forms =
      for voice <- voices(),
          affix <- @voice_affixes,
          form <- [fold(affix) <> fold(voice), fold(voice) <> fold(affix)],
          do: form

    case {folded, dropped} do
      {"", 0} ->
        false

      {_, 0} ->
        folded in forms

      # Lookalike-script letters this could not read: a voice it could
      # still spell with them in its letters' places is one.
      {_, d} ->
        Enum.any?(forms, fn form ->
          String.length(form) == String.length(folded) + d and
            subsequence?(String.graphemes(folded), String.graphemes(form))
        end)
    end
  end

  defp subsequence?([], _whole), do: true
  defp subsequence?(_part, []), do: false
  defp subsequence?([p | ps], [p | ws]), do: subsequence?(ps, ws)
  defp subsequence?(part, [_ | ws]), do: subsequence?(part, ws)

  @doc """
  A name reduced to what it looks like: NFKC, lower case, only letters and
  digits, lookalikes folded to one Latin letter.
  """
  @spec fold(String.t()) :: String.t()
  def fold(name), do: name |> fold_counting() |> elem(0)

  defp fold_counting(name) do
    pieces =
      name
      |> :unicode.characters_to_nfkc_binary()
      |> String.downcase()
      |> String.replace("rn", "m")
      |> String.graphemes()
      |> Enum.map(&fold_grapheme/1)

    {pieces |> Enum.map_join(fn {letters, _unread} -> letters end), Enum.count(pieces, fn {_, unread} -> unread end)}
  end

  # One grapheme folded: its lookalike letter, itself if plain, or (for a
  # letter with combining marks) the letter it is built on; else nothing,
  # noting when it was a letter of a lookalike script left unread.
  defp fold_grapheme(g) do
    case fold_one(g) do
      "" ->
        case String.to_charlist(g) do
          [first, _ | _] ->
            case fold_one(List.to_string([first])) do
              "" -> {"", lookalike_script?(g)}
              folded -> {folded, false}
            end

          _ ->
            {"", lookalike_script?(g)}
        end

      folded ->
        {folded, false}
    end
  end

  defp fold_one(g) do
    case look_alike(g) do
      {:ok, letter} -> letter
      :none -> if plain?(g), do: g, else: ""
    end
  end

  defp plain?(<<c>>) when c in ?a..?z or c in ?0..?9, do: true
  defp plain?(_g), do: false

  @lookalike_ranges [
    {0x00C0, 0x024F},
    {0x0250, 0x02AF},
    {0x0370, 0x03FF},
    {0x0400, 0x052F},
    {0x0530, 0x058F},
    {0x13A0, 0x13FF},
    {0x1D00, 0x1DBF},
    {0x1E00, 0x1EFF},
    {0x2100, 0x214F},
    {0x2C80, 0x2CFF},
    {0x2D30, 0x2D7F},
    {0xA4D0, 0xA4FF},
    {0xA640, 0xA69F},
    {0xA720, 0xA7FF},
    {0xAB30, 0xAB6F},
    {0xAB70, 0xABBF}
  ]

  defp lookalike_script?(g) do
    case String.to_charlist(g) do
      [point | _] -> Enum.any?(@lookalike_ranges, fn {lo, hi} -> point >= lo and point <= hi end)
      [] -> false
    end
  end

  @look_alikes %{
    "o" => ~w(0 о ο ө ó ò ô ö õ ø ō),
    "l" => ~w(1 l i | ! і ӏ ι ı í ì î ï ī),
    "e" => ~w(3 е ε ё é è ê ë ē),
    "a" => ~w(4 @ а α á à â ä ã å ā),
    "s" => ~w(5 $ ѕ),
    "t" => ~w(7 т τ),
    "c" => ~w(с ϲ ç),
    "p" => ~w(р ρ),
    "x" => ~w(х χ),
    "y" => ~w(у γ ý ÿ),
    "k" => ~w(к κ),
    "m" => ~w(м),
    "n" => ~w(н η ñ),
    "d" => ~w(ԁ),
    "g" => ~w(ց),
    "v" => ~w(ν),
    "w" => ~w(ѡ ω),
    "u" => ~w(ú ù û ü ū)
  }
  @look_alike_index for {letter, forms} <- @look_alikes, form <- forms, into: %{}, do: {form, letter}

  defp look_alike(g) do
    case Map.fetch(@look_alike_index, g) do
      {:ok, letter} -> {:ok, letter}
      :error -> :none
    end
  end
end
