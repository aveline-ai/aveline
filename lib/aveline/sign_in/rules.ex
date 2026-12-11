defmodule Aveline.SignIn.Rules do
  @moduledoc """
  Pure: data in, data out. Every decision of signing in by email
  (docs/identity.md), lifted from ermwut's `handlers/auth.gleam`:

    * **A GET never signs anyone in.** The mailed link's page reads its
      token (`link_flags/1`); only a POST spends it.
    * **A code redeems only from the browser that asked.** The row keeps
      the hash of the browser's key; a code typed anywhere else is `:dead`.
    * **No enumeration.** Starting a sign-in answers the same whether the
      address has an account, has none, is over its limit, or may not make
      one (`decide_start/3` only says whether a mail goes).
    * **Fifteen minutes, one use, five tries.** `ttl_s/0`, `code_attempts/0`,
      `code_verdict/3`.
    * **`next` is a local path or nothing** (`local_path/1`).

  No IO here: the clock, the stores and the randomness are the caller's.
  """

  alias Aveline.Limiter.Bucket
  alias Aveline.SignIn.{Pending, SignupMode}

  @typedoc "An address as stored and compared: trimmed, lower case, shaped like one."
  @type address :: String.t()

  @typedoc "What a sign-in that reached a token goes on to do."
  @type redeem :: {:existing, user_id :: Ecto.UUID.t()} | :create | {:error, :signup_closed}

  @ttl_s 900
  @code_attempts 5
  @max_next 200

  @doc "How long a sign-in is good for: long enough to find the mail."
  @spec ttl_s() :: pos_integer()
  def ttl_s, do: @ttl_s

  @doc "Tries a six-digit code gets before its token is dead."
  @spec code_attempts() :: pos_integer()
  def code_attempts, do: @code_attempts

  @doc """
  What was typed as an address, parsed: trimmed and lower-cased, and loose
  about the shape (the only proof an address works is that the mail
  arrives).
  """
  @spec parse_address(term()) :: {:ok, address()} | {:error, :not_an_address}
  def parse_address(raw) when is_binary(raw) do
    address = raw |> String.trim() |> String.downcase()
    if address_like?(address), do: {:ok, address}, else: {:error, :not_an_address}
  end

  def parse_address(_raw), do: {:error, :not_an_address}

  @spec address_like?(String.t()) :: boolean()
  defp address_like?(email) do
    case String.split(email, "@") do
      [local, domain] ->
        local != "" and String.length(email) <= 254 and String.contains?(domain, ".") and
          not String.starts_with?(domain, ".") and not String.ends_with?(domain, ".") and
          not String.contains?(email, " ")

      _ ->
        false
    end
  end

  @doc """
  Six digits out of whatever was typed (spaces and dashes dropped), or
  `:dead`: a code that cannot be one is answered like any dead sign-in.
  """
  @spec parse_code(term()) :: {:ok, String.t()} | {:error, :dead}
  def parse_code(raw) when is_binary(raw) do
    digits = for <<c <- raw>>, c in ?0..?9, into: "", do: <<c>>
    if byte_size(digits) == 6, do: {:ok, digits}, else: {:error, :dead}
  end

  def parse_code(_raw), do: {:error, :dead}

  @doc """
  A path this site will send a person to, or `nil` (home). Starts with one
  `/`, never `//`, no backslash, no space, no control character (a
  browser drops tabs and newlines before resolving, so `/\\t/evil` would
  be `//evil`), at most 200 characters. `/` itself is `nil`.
  """
  @spec local_path(term()) :: String.t() | nil
  def local_path("/"), do: nil

  def local_path("/" <> _ = path) do
    if not String.starts_with?(path, "//") and not String.contains?(path, ["\\", " "]) and
         printable?(path) and String.length(path) <= @max_next,
       do: path,
       else: nil
  end

  def local_path(_other), do: nil

  @doc "Where a signed-in browser goes: the local path it came from, or home."
  @spec where_next(String.t() | nil) :: String.t()
  def where_next(next), do: local_path(next) || "/"

  defp printable?(text) do
    String.valid?(text) and
      text |> String.to_charlist() |> Enum.all?(fn point -> point > 0x1F and point != 0x7F end)
  end

  @doc """
  The buckets a start reserves, all or none: the browser's, the
  address's, the source's (only when the trusted header gave one) and
  everybody's. `budget` is the configured ceilings.
  """
  @spec buckets(address(), String.t() | nil, String.t() | nil, keyword()) :: [Bucket.t()]
  def buckets(address, browser, source, budget) do
    [
      browser && bucket("start:browser:" <> browser, budget[:browser]),
      bucket("start:address:" <> address, budget[:address]),
      source && bucket("start:source:" <> source, budget[:source]),
      bucket("start:global", budget[:global])
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp bucket(key, ceiling),
    do: %Bucket{key: key, limit: Keyword.fetch!(ceiling, :limit), window_s: Keyword.fetch!(ceiling, :window_s)}

  @doc """
  Whether a start sends a mail. The answer to the asker is the same either
  way: only this says what happens.

    * over a limit: silence;
    * an account exists: a mail;
    * no account, and this instance makes accounts (`SignupMode`): a mail;
    * no account, and it does not: silence.
  """
  @spec decide_start(:allowed | :limited, :exists | :none, SignupMode.t()) :: :send | :silent
  def decide_start(:limited, _account, _mode), do: :silent
  def decide_start(:allowed, :exists, _mode), do: :send

  def decide_start(:allowed, :none, mode),
    do: if(SignupMode.may_create?(mode), do: :send, else: :silent)

  @doc """
  A spent token's sign-in: the account it names, made if the instance (or
  the operator's printed link) allows it.
  """
  @spec decide_redeem(Pending.t(), Ecto.UUID.t() | nil, SignupMode.t()) :: redeem()
  def decide_redeem(%Pending{}, user_id, _mode) when is_binary(user_id), do: {:existing, user_id}
  def decide_redeem(%Pending{may_create: true}, nil, _mode), do: :create

  def decide_redeem(%Pending{may_create: false}, nil, mode),
    do: if(SignupMode.may_create?(mode), do: :create, else: {:error, :signup_closed})

  @doc """
  One try of a code against its live row: `:match` spends it; a miss
  counts on the row, and the try that reaches `max` kills it.
  """
  @spec code_verdict(non_neg_integer(), pos_integer(), boolean()) ::
          :match | {:wrong, pos_integer()} | {:dead, pos_integer()}
  def code_verdict(_attempts, _max, true), do: :match

  def code_verdict(attempts, max, false) do
    tried = attempts + 1
    if tried >= max, do: {:dead, tried}, else: {:wrong, tried}
  end

  @doc """
  What the page behind a mailed link boots with (`<meta name="login">`):
  `%{state: "confirm", email, next}` for a live token, else
  `%{state: "expired"}`.
  """
  @spec link_flags(Pending.t() | nil) :: map()
  def link_flags(%Pending{email: email, next: next}),
    do: %{state: "confirm", email: email, next: where_next(next)}

  def link_flags(nil), do: %{state: "expired"}
end
