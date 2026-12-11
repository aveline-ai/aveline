defmodule Aveline.SignIn do
  @moduledoc """
  The sign-in doors (docs/identity.md), each `parse -> load -> decide ->
  write`, deciding through `Aveline.SignIn.Rules` and writing through the
  stores. The controllers render; the cookie is theirs to write.

      start   {email, next?}   a mail with a link and a code (same answer always)
      link    {token}          spend the link's token: signed in
      code    {email, code}    spend the six digits, from the browser that asked
      logout                   this browser's session ends
      rename  {username}       the account's new username

  and for an operator, `operator_link/3`: a printed one-time link.
  """
  alias Aveline.Accounts.{Reader, Sessions, User, UsernameRules, Users}
  alias Aveline.{Limiter, Mail}
  alias Aveline.SignIn.{Context, LoginTokens, Pending, Rules, Secrets, SignedIn}

  @type failure :: :not_an_address | :dead | :wrong_code | :signup_closed

  @doc """
  Ask for a sign-in. Answers `:ok` whatever happens next (a mail, or
  silence for a limit or an address that may not become an account): only
  the shape of what was typed is ever refused.
  """
  @spec start(map(), Context.t()) :: :ok | {:error, :not_an_address}
  def start(params, %Context{} = ctx) do
    with {:ok, address} <- Rules.parse_address(params["email"]) do
      next = Rules.local_path(params["next"])
      buckets = Rules.buckets(address, ctx.browser && tag(ctx.browser), ctx.source, ctx.budget)
      allowance = Limiter.reserve(buckets, DateTime.to_unix(ctx.now))
      account = if Users.by_email(address), do: :exists, else: :none

      case Rules.decide_start(allowance, account, ctx.signup_mode) do
        :send -> mail_sign_in(address, next, ctx)
        :silent -> :ok
      end
    end
  end

  defp mail_sign_in(address, next, ctx) do
    {token, code} = {Secrets.token(), Secrets.code()}

    :ok =
      LoginTokens.issue(%{
        email: address,
        token_hash: Secrets.hash(token),
        code_hash: Secrets.hash(code),
        browser_hash: ctx.browser && Secrets.hash(ctx.browser),
        next: next,
        may_create: false,
        now: ctx.now
      })

    link = login_link(ctx.base_url, token)
    _sent = address |> Mail.sign_in(link, code, ctx.mail) |> Mail.deliver(%{link: link, code: code})
    :ok
  end

  @doc "What the page behind a mailed link boots with; spends nothing."
  @spec link_flags(String.t(), DateTime.t()) :: map()
  def link_flags(token, now), do: token |> Secrets.hash() |> LoginTokens.pending(now) |> Rules.link_flags()

  @doc "Spend the mailed link's token and sign this browser in."
  @spec link(map(), Context.t()) :: {:ok, SignedIn.t()} | {:error, :dead | :signup_closed}
  def link(%{"token" => token}, %Context{} = ctx) when is_binary(token) and token != "" do
    case LoginTokens.consume(Secrets.hash(token), ctx.now) do
      %Pending{} = pending -> redeem(pending, ctx)
      nil -> {:error, :dead}
    end
  end

  def link(_params, _ctx), do: {:error, :dead}

  @doc """
  The six digits, typed in the browser that asked for them. Another
  browser's, an expired one's and a spent one's are all `:dead`.
  """
  @spec code(map(), Context.t()) :: {:ok, SignedIn.t()} | {:error, failure()}
  def code(params, %Context{} = ctx) do
    with {:ok, address} <- dead_unless(Rules.parse_address(params["email"])),
         {:ok, code} <- Rules.parse_code(params["code"]),
         {:ok, browser} <- browser(ctx) do
      case LoginTokens.check_code(address, Secrets.hash(browser), Secrets.hash(code), ctx.now) do
        {:ok, pending} -> redeem(pending, ctx)
        :wrong -> {:error, :wrong_code}
        :dead -> {:error, :dead}
      end
    end
  end

  defp dead_unless({:ok, address}), do: {:ok, address}
  defp dead_unless({:error, :not_an_address}), do: {:error, :dead}

  defp browser(%Context{browser: key}) when is_binary(key), do: {:ok, key}
  defp browser(%Context{browser: nil}), do: {:error, :dead}

  # The account the spent token names, made if it may be, and a new
  # session for this browser.
  defp redeem(%Pending{} = pending, ctx) do
    existing = Users.by_email(pending.email)

    with {:ok, user, new?} <-
           pending
           |> Rules.decide_redeem(existing && existing.id, ctx.signup_mode)
           |> account(pending, existing, ctx.now) do
      session_token = Secrets.token()
      :ok = Sessions.create(user.id, Secrets.hash(session_token), ctx.now)

      {:ok, %SignedIn{user: user, new?: new?, next: Rules.where_next(pending.next), session_token: session_token}}
    end
  end

  defp account({:existing, _id}, _pending, %User{} = user, now) do
    :ok = Users.touch_login(user.id, now)
    {:ok, user, false}
  end

  defp account(:create, pending, _existing, now) do
    case Users.create_named(pending.email, now) do
      {:created, user} -> {:ok, user, true}
      {:existing, user} -> {:ok, user, false}
    end
  end

  defp account({:error, :signup_closed}, _pending, _existing, _now), do: {:error, :signup_closed}

  @doc "This browser's session ends (a nil token, a browser never signed in, is fine)."
  @spec logout(String.t() | nil, DateTime.t()) :: :ok
  def logout(nil, _now), do: :ok
  def logout(session_token, now), do: Sessions.revoke(Secrets.hash(session_token), now)

  @doc "The reader's account takes a new username (the rules, and unique in any case)."
  @spec rename(Reader.t() | nil, map()) ::
          {:ok, User.t()} | {:error, :signed_out | :username_taken | UsernameRules.refusal()}
  def rename(nil, _params), do: {:error, :signed_out}

  def rename(%Reader{user_id: id}, params) do
    with {:ok, name} <- UsernameRules.clean(params["username"]),
         :ok <- Users.claim_username(id, name) do
      {:ok, Users.get(id)}
    end
  end

  @doc """
  An operator's one-time sign-in link for an instance with no mail
  (`Aveline.Release.sign_in_link/2`): no code, no browser, good for fifteen
  minutes, single use. It makes the account only if SIGNUP allows or
  `create?` says so.
  """
  @spec operator_link(String.t(), boolean(), Context.t()) ::
          {:ok, String.t()} | {:error, :not_an_address | :signup_closed}
  def operator_link(email, create?, %Context{} = ctx) do
    with {:ok, address} <- Rules.parse_address(email),
         :ok <- may_reach(Users.by_email(address), create?, ctx.signup_mode) do
      token = Secrets.token()

      :ok =
        LoginTokens.issue(%{
          email: address,
          token_hash: Secrets.hash(token),
          code_hash: nil,
          browser_hash: nil,
          next: nil,
          may_create: create?,
          now: ctx.now
        })

      {:ok, login_link(ctx.base_url, token)}
    end
  end

  defp may_reach(%User{}, _create?, _mode), do: :ok

  defp may_reach(nil, create?, mode) do
    case Rules.decide_redeem(%Pending{email: "", next: nil, may_create: create?}, nil, mode) do
      :create -> :ok
      {:error, :signup_closed} -> {:error, :signup_closed}
    end
  end

  defp login_link(base_url, token), do: base_url <> "/login/" <> token

  # A browser's bucket is named by its key's hash, so no live key sits in
  # the limiter's memory.
  defp tag(browser), do: browser |> Secrets.hash() |> Base.url_encode64(padding: false)
end
