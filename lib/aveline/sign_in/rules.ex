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
      one; and it writes the same row for every address within the
      caller's limits (`decide_start/4`), so a code tried after it answers
      the same too. Only whether a mail goes differs, off the request.
    * **Fifteen minutes, one use, five tries.** `ttl_s/0`, `code_attempts/0`,
      `code_verdict/3`; and ten wrong codes an hour per address
      (`strike_verdict/1`).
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

  @doc """
  The `next` a sign-in's row keeps: a local path, but never an invite
  link's (`/invite/...`: its path is its token, a key to join). A sign-in
  that holds an invite goes back to it by `continue_path/0` instead.
  """
  @spec stored_next(term()) :: String.t() | nil
  def stored_next(raw) do
    case local_path(raw) do
      "/invite/" <> _ -> nil
      "/invite" -> nil
      other -> other
    end
  end

  @doc "Where a sign-in that held a still-valid invite continues: the join page, by no token."
  @spec continue_path() :: String.t()
  def continue_path, do: "/invite/continue"

  @doc """
  Whether a finished sign-in carries its invite on to the join page: only
  while the invite is still valid, and only into the browser that started
  the sign-in (its key's hash is the row's).
  """
  @spec carry_invite(boolean(), boolean()) :: :carry | :drop
  def carry_invite(true, true), do: :carry
  def carry_invite(true, false), do: :drop
  def carry_invite(false, _same_browser), do: :drop

  @doc "Where a signed-in browser goes: the local path it came from, or home."
  @spec where_next(String.t() | nil) :: String.t()
  def where_next(next), do: local_path(next) || "/"

  defp printable?(text) do
    String.valid?(text) and
      text |> String.to_charlist() |> Enum.all?(fn point -> point > 0x1F and point != 0x7F end)
  end

  @doc """
  The caller's buckets a start reserves, all or none, for every address
  alike: the browser's, the address's and the source's (only when a
  trusted header gave one). A refusal here writes nothing for any address,
  so it says nothing about who exists.

  A browser that has signed in to this address's account before
  (`:remembered`: it carries the account's remembered tag) skips the
  address's bucket, so a stranger spending that bucket cannot lock the
  account's own browsers out of new mail; their own browser bucket still
  applies.
  """
  @spec caller_buckets(address(), String.t() | nil, String.t() | nil, keyword(), :remembered | :stranger) ::
          [Bucket.t()]
  def caller_buckets(address, browser, source, budget, standing) do
    [
      browser && bucket("start:browser:" <> browser, budget[:browser]),
      address_bucket(address, budget, standing),
      source && bucket("start:source:" <> source, budget[:source])
    ]
    |> Enum.reject(&is_nil/1)
  end

  defp address_bucket(_address, _budget, :remembered), do: nil
  defp address_bucket(address, budget, :stranger), do: bucket("start:address:" <> address, budget[:address])

  @remembered_max 5

  @doc """
  The remembered tags a browser carries (its `avl_known` cookie: up to
  five, joined by `.`), parsed; anything malformed is dropped.
  """
  @spec remembered_tags(term()) :: [String.t()]
  def remembered_tags(raw) when is_binary(raw) do
    raw
    |> String.split(".")
    |> Enum.filter(&Regex.match?(~r/^[A-Za-z0-9_-]{43}$/, &1))
    |> Enum.take(@remembered_max)
  end

  def remembered_tags(_raw), do: []

  @doc "The tags to keep after a sign-in: this account's first, then the others, five at most."
  @spec remember([String.t()], String.t()) :: [String.t()]
  def remember(tags, tag), do: [tag | List.delete(tags, tag)] |> Enum.take(@remembered_max)

  @doc """
  Everybody's bucket: the mail spent on addresses with no account (a new
  account's first mail). It caps the mail an instance sends to strangers;
  an address with an account never touches it, so nobody can lock the
  instance's people out by spending it.
  """
  @spec global_bucket(keyword()) :: Bucket.t()
  def global_bucket(budget), do: bucket("start:global", budget[:global])

  defp bucket(key, ceiling),
    do: %Bucket{key: key, limit: Keyword.fetch!(ceiling, :limit), window_s: Keyword.fetch!(ceiling, :window_s)}

  @typedoc """
  What a start does. `:silent` writes nothing. `{:issue, mail}` writes the
  sign-in's row (with its code, tied to the browser) whatever the address,
  so a code tried after it answers the same for every address; `mail`
  says whether a mail goes: always for an account, within everybody's
  budget for an address that may become one, never for one that may not.
  """
  @type start :: :silent | {:issue, :mail | :mail_within_global | :no_mail}

  @doc """
  What a start does. The answer to the asker is the same either way.
  """
  @spec decide_start(:allowed | :limited, :exists | :none, SignupMode.t(), boolean()) :: start()
  def decide_start(:limited, _account, _mode, _invited), do: :silent
  def decide_start(:allowed, :exists, _mode, _invited), do: {:issue, :mail}

  def decide_start(:allowed, :none, mode, invited),
    do: if(SignupMode.may_create?(mode, invited), do: {:issue, :mail_within_global}, else: {:issue, :no_mail})

  @doc "Whether a mail goes, once everybody's bucket has answered (when it was asked)."
  @spec decide_mail(:mail | :mail_within_global | :no_mail, :allowed | :limited | :not_asked) :: :send | :skip
  def decide_mail(:mail, _global), do: :send
  def decide_mail(:mail_within_global, :allowed), do: :send
  def decide_mail(:mail_within_global, :limited), do: :skip
  def decide_mail(:no_mail, _global), do: :skip

  @strike_limit 10
  @strike_window_s 3_600

  @doc "Wrong codes an address may have in an hour before its codes die, and the hour."
  @spec strikes() :: {pos_integer(), pos_integer()}
  def strikes, do: {@strike_limit, @strike_window_s}

  @doc """
  After a wrong code, the address's count in its hour: the tenth kills
  every live code for that address (its mailed links still work), so
  guessing across many sign-ins gets ten tries an hour, not five a token.
  """
  @spec strike_verdict(pos_integer()) :: :counted | :kill_codes
  def strike_verdict(count) when count >= @strike_limit, do: :kill_codes
  def strike_verdict(_count), do: :counted

  @doc """
  A spent token's sign-in: the account it names, made if the instance (or
  the operator's printed link) allows it.
  """
  @spec decide_redeem(Pending.t(), Ecto.UUID.t() | nil, SignupMode.t(), boolean()) :: redeem()
  def decide_redeem(%Pending{}, user_id, _mode, _invited) when is_binary(user_id), do: {:existing, user_id}
  def decide_redeem(%Pending{may_create: true}, nil, _mode, _invited), do: :create

  def decide_redeem(%Pending{may_create: false}, nil, mode, invited),
    do: if(SignupMode.may_create?(mode, invited), do: :create, else: {:error, :signup_closed})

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
