defmodule Aveline.SignIn do
  @moduledoc """
  The sign-in doors (docs/identity.md), each `parse -> load -> decide ->
  write`, deciding through `Aveline.SignIn.Rules` and writing through the
  stores. The controllers render; the cookie is theirs to write.

      start   {email, next?}   a mail with a link and a code (same answer always)
      link    {token}          spend the link's token: signed in
      code    {email, code}    spend the six digits, from the browser that asked
      logout                   this browser's session ends
      logout_everywhere        every session of the account ends
      rename  {username}       the account's new username

  and for an operator, `operator_link/3`: a printed one-time link.
  """
  alias Aveline.Accounts.{Reader, Sessions, User, UsernameRules, Users, ZoneRules}
  alias Aveline.{Limiter, Mail}
  alias Aveline.Workspaces.{MemberRules, Members}
  alias Aveline.SignIn.{CodeStrikes, Context, LoginTokens, Pending, Rules, Secrets, SignedIn}

  @type failure :: :not_an_address | :dead | :wrong_code | :signup_closed

  @doc """
  Ask for a sign-in. Answers `:ok` whatever happens next: only the shape of
  what was typed is ever refused. Within the caller's limits the sign-in's
  row is written for every address alike (so a code tried next answers
  the same whether or not an account exists); only whether a mail goes
  differs, and the mail goes off the request (`Aveline.Mail.dispatch/2`).
  """
  @spec start(map(), Context.t()) :: :ok | {:error, :not_an_address}
  def start(params, %Context{} = ctx) do
    with {:ok, address} <- Rules.parse_address(params["email"]) do
      now_s = DateTime.to_unix(ctx.now)
      user = Users.by_email(address)
      standing = standing(user, ctx)
      caller = address |> Rules.caller_buckets(ctx.tag, ctx.source, ctx.budget, standing) |> Limiter.reserve(now_s)
      account = if user, do: :exists, else: :none

      invite_id = held_invite(params["invite"], ctx.now)

      case Rules.decide_start(caller, account, ctx.signup_mode, invite_id != nil) do
        :silent -> :ok
        {:issue, mail} -> issue(address, Rules.stored_next(params["next"]), mail, invite_id, ctx)
      end
    end
  end

  # A browser that has signed in to this account before carries its tag.
  defp standing(nil, _ctx), do: :stranger

  defp standing(%User{id: id}, ctx) do
    if Secrets.remember_tag(ctx.remember_secret, id) in ctx.remembered, do: :remembered, else: :stranger
  end

  # The invite link this browser holds (the invite page's sign-in sends its
  # token): its id while it is valid, else nil. It goes on this sign-in's
  # row, bound to this start (and so to the browser that holds the link),
  # never to an address someone types later.
  defp held_invite(token, now) when is_binary(token) and token != "" do
    with {_scope, _name, invite} <- Members.by_token(Secrets.hash(token)),
         :valid <- MemberRules.invite_state(invite, now) do
      invite.id
    else
      _ -> nil
    end
  end

  defp held_invite(_token, _now), do: nil

  defp issue(address, next, mail, invite_id, ctx) do
    {token, code} = {Secrets.token(), Secrets.code()}

    :ok =
      LoginTokens.issue(%{
        email: address,
        token_hash: Secrets.hash(token),
        code_hash: Secrets.hash(code),
        browser_hash: ctx.browser && Secrets.hash(ctx.browser),
        next: next,
        may_create: false,
        invite_id: invite_id,
        now: ctx.now
      })

    global =
      case mail do
        :mail_within_global -> Limiter.reserve([Rules.global_bucket(ctx.budget)], DateTime.to_unix(ctx.now))
        _ -> :not_asked
      end

    case Rules.decide_mail(mail, global) do
      :send ->
        link = login_link(ctx.base_url, token)
        address |> Mail.sign_in(link, code, ctx.mail) |> Mail.dispatch(%{link: link, code: code})

      :skip ->
        :ok
    end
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
        :wrong -> strike(address, ctx.now, {:error, :wrong_code})
        :exhausted -> strike(address, ctx.now, {:error, :dead})
        :dead -> {:error, :dead}
      end
    end
  end

  # A wrong code counts against its address for the hour; the tenth kills
  # every live code for it (its mailed links still work). The answer is the
  # one the try already earned.
  defp strike(address, now, answer) do
    case address |> CodeStrikes.record(now) |> Rules.strike_verdict() do
      :counted -> answer
      :kill_codes -> kill_codes(address, now)
    end
  end

  defp kill_codes(address, now) do
    :ok = LoginTokens.kill_codes(address, now)
    {:error, :dead}
  end

  defp dead_unless({:ok, address}), do: {:ok, address}
  defp dead_unless({:error, :not_an_address}), do: {:error, :dead}

  defp browser(%Context{browser: key}) when is_binary(key), do: {:ok, key}
  defp browser(%Context{browser: nil}), do: {:error, :dead}

  # The account the spent token names, made if it may be, and a new
  # session for this browser.
  defp redeem(%Pending{} = pending, ctx) do
    existing = Users.by_email(pending.email)
    invited = Members.valid_invite?(pending.invite_id, ctx.now)

    with {:ok, user, new?} <-
           pending
           |> Rules.decide_redeem(existing && existing.id, ctx.signup_mode, invited)
           |> account(pending, existing, ctx.now) do
      session_token = Secrets.token()
      :ok = Sessions.create(user.id, Secrets.hash(session_token), ctx.now)

      # A sign-in from an invite's page goes back to the join page by no
      # token: the session carries the invite's id, into the browser that
      # started the sign-in only.
      {next, invite_id} =
        case Rules.carry_invite(invited, same_browser?(pending, ctx)) do
          :carry -> {Rules.continue_path(), pending.invite_id}
          :drop -> {Rules.where_next(pending.next), nil}
        end

      {:ok, %SignedIn{user: user, new?: new?, next: next, session_token: session_token, invite_id: invite_id}}
    end
  end

  defp same_browser?(%Pending{browser_hash: hash}, %Context{browser: key}) when is_binary(hash) and is_binary(key),
    do: :crypto.hash_equals(hash, Secrets.hash(key))

  defp same_browser?(_pending, _ctx), do: false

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

  @doc "Every session of the reader's account ends: Log out everywhere."
  @spec logout_everywhere(Reader.t() | nil, DateTime.t()) :: :ok | {:error, :signed_out}
  def logout_everywhere(nil, _now), do: {:error, :signed_out}
  def logout_everywhere(%Reader{user_id: user_id}, now), do: Sessions.revoke_all(user_id, now)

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

  @zone_changes 10
  @zone_window_s 3_600

  @doc """
  The reader's browser says which time zone it is in
  (`Aveline.Accounts.ZoneRules`): kept on the account, so the last browser
  to say one wins. Ten an hour at most: past that the one kept stays.
  """
  @spec set_zone(Reader.t() | nil, map()) ::
          {:ok, :changed | :same} | {:error, :signed_out | :zone_rate | ZoneRules.refusal()}
  def set_zone(nil, _params), do: {:error, :signed_out}

  def set_zone(%Reader{user_id: id}, params) do
    with {:ok, zone} <- ZoneRules.clean(params["zone"]),
         :ok <- zone_allowed(id) do
      {:ok, Users.set_zone(id, zone)}
    end
  end

  defp zone_allowed(id) do
    case Aveline.Chat.Limiter.allow([{"zone:" <> id <> ":hour", @zone_changes, @zone_window_s}]) do
      :ok -> :ok
      {:refused, _key, _after_s} -> {:error, :zone_rate}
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

  @doc """
  What `operator_link/3` would do, writing nothing (an operator's dry
  run): `{:ok, :existing | :create}` for the account the link would sign
  in, or why it would refuse.
  """
  @spec operator_plan(String.t(), boolean(), Context.t()) ::
          {:ok, :existing | :create} | {:error, :not_an_address | :signup_closed}
  def operator_plan(email, create?, %Context{} = ctx) do
    with {:ok, address} <- Rules.parse_address(email) do
      case Users.by_email(address) do
        %User{} -> {:ok, :existing}
        nil -> with(:ok <- may_reach(nil, create?, ctx.signup_mode), do: {:ok, :create})
      end
    end
  end

  defp may_reach(%User{}, _create?, _mode), do: :ok

  defp may_reach(nil, create?, mode) do
    case Rules.decide_redeem(%Pending{email: "", next: nil, may_create: create?, invite_id: nil}, nil, mode, false) do
      :create -> :ok
      {:error, :signup_closed} -> {:error, :signup_closed}
    end
  end

  defp login_link(base_url, token), do: base_url <> "/login/" <> token
end
