defmodule AvelineWeb.Api.AuthController do
  @moduledoc """
  Signing in, as JSON (docs/identity.md, docs/api.md):

      POST /papi/auth/start    {email, next?}   ask for the mail
      POST /papi/auth/link     {token}          spend the link's token
      POST /papi/auth/code     {email, code}    spend the six digits
      POST /papi/auth/logout                    end this browser's session
      POST /papi/auth/logout-everywhere         end every session of the account
      GET  /papi/me                             who this browser is
      POST /papi/me/username   {username}       rename the account

  Every write is a POST with the page's CSRF token: **a GET never signs
  anyone in**. The doors decide (`Aveline.SignIn`); this writes the
  cookie: the browser's key at a start, a cleared session and a fresh
  session token at a sign-in (so a fixated cookie is worth nothing), a
  cleared session at a log-out.
  """
  use AvelineWeb, :controller

  alias Aveline.SignIn
  alias Aveline.SignIn.{Secrets, SignedIn}
  alias AvelineWeb.{Doors, Who}
  alias AvelineWeb.Plugs.Reader

  @spec start(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def start(conn, params) do
    conn = fresh_browser_key(conn)
    result = SignIn.start(params, Doors.sign_in_context(conn))
    Doors.send_envelope(conn, with(:ok <- result, do: {:ok, %{}}))
  end

  @spec link(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def link(conn, params), do: signed_in(conn, SignIn.link(params, Doors.sign_in_context(conn)))
  @spec code(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def code(conn, params), do: signed_in(conn, SignIn.code(params, Doors.sign_in_context(conn)))

  @spec logout(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def logout(conn, _params) do
    :ok = SignIn.logout(get_session(conn, Reader.session_key()), DateTime.utc_now())
    # Its sockets drop now (the account's others reconnect if still live).
    if conn.assigns.reader, do: AvelineWeb.UserSocket.disconnect(conn.assigns.reader.user_id)

    conn
    |> clear_session()
    |> configure_session(renew: true)
    |> fresh_csrf()
    |> then(fn {conn, csrf} -> Doors.send_envelope(conn, {:ok, %{csrf: csrf}}) end)
  end

  # The account's own email is here: never cached.
  @spec logout_everywhere(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def logout_everywhere(conn, _params) do
    case SignIn.logout_everywhere(conn.assigns.reader, DateTime.utc_now()) do
      :ok ->
        AvelineWeb.UserSocket.disconnect(conn.assigns.reader.user_id)

        conn
        |> clear_session()
        |> configure_session(renew: true)
        |> fresh_csrf()
        |> then(fn {conn, csrf} -> Doors.send_envelope(conn, {:ok, %{csrf: csrf}}) end)

      {:error, reason} ->
        Doors.send_envelope(conn, {:error, reason})
    end
  end

  @spec me(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def me(conn, _params) do
    reader = conn.assigns.reader
    user = reader && told(reader, reader.user_id, Aveline.Workspaces.places(reader))

    conn
    |> put_resp_header("cache-control", "no-store")
    |> Doors.send_envelope({:ok, %{csrf: get_csrf_token(), user: user}})
  end

  @spec rename(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def rename(conn, params) do
    result =
      with {:ok, user} <- SignIn.rename(conn.assigns.reader, params) do
        places = Aveline.Workspaces.places_of(user.id)

        if user.username != conn.assigns.reader.username,
          do: Aveline.Workspaces.Live.tell_renamed(user.id, places)

        {:ok, %{user: told(user, user.id, places)}}
      end

    Doors.send_envelope(conn, result)
  end

  # Where the reader's clock is (docs/api.md, "A person's time zone"): the
  # people they share a workspace with read it again when it changed.
  @spec zone(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def zone(conn, params) do
    result =
      with {:ok, kept} <- SignIn.set_zone(conn.assigns.reader, params) do
        if kept == :changed,
          do: Aveline.Workspaces.Live.tell_zone(Aveline.Workspaces.places(conn.assigns.reader))

        {:ok, %{zone: params["zone"]}}
      end

    Doors.send_envelope(conn, result)
  end

  # Every start mints a fresh random key into this browser's session; the
  # code redeems only where the row's key hash matches it, so only the
  # newest mail's code works here, and a key that leaked before is worth
  # nothing after the next start.
  # The limiter tag is minted once and kept, so the browser's bucket counts
  # its starts across fresh keys.
  defp fresh_browser_key(conn) do
    conn = put_session(conn, Doors.browser_key(), Secrets.browser_key())

    case get_session(conn, Doors.limit_tag()) do
      tag when is_binary(tag) -> conn
      _ -> put_session(conn, Doors.limit_tag(), Secrets.browser_key())
    end
  end

  @doc false
  # What a sign-in does to the cookie before its answer goes: everything
  # the session held (the browser key, an old token) is dropped, the new
  # session's token goes in, and a fresh CSRF token rides back in the body.
  # Public so the dev-only login-as finishes a sign-in exactly as this does.
  @spec apply_sign_in(Plug.Conn.t(), SignedIn.t()) :: {Plug.Conn.t(), String.t()}
  def apply_sign_in(conn, %SignedIn{session_token: token, user: user, invite_id: invite_id}) do
    conn
    |> Doors.remember(user.id)
    |> clear_session()
    |> configure_session(renew: true)
    |> put_session(Reader.session_key(), token)
    |> then(fn conn -> if invite_id, do: put_session(conn, Doors.invite_key(), invite_id), else: conn end)
    |> fresh_csrf()
  end

  defp signed_in(conn, {:ok, %SignedIn{} = signed_in}) do
    {conn, csrf} = apply_sign_in(conn, signed_in)
    user = signed_in.user

    Doors.send_envelope(
      conn,
      {:ok,
       %{
         next: signed_in.next,
         new: signed_in.new?,
         csrf: csrf,
         user: told(user, user.id, Aveline.Workspaces.places_of(user.id))
       }}
    )
  end

  defp signed_in(conn, {:error, reason}), do: Doors.send_envelope(conn, {:error, reason})

  # The account as its own browser is told it, with its photo's version
  # and the time zone it has.
  defp told(account, id, places),
    do: Who.user(account, places, Aveline.Photos.version(id), Aveline.Accounts.Users.zone(id))

  defp fresh_csrf(conn) do
    Plug.CSRFProtection.delete_csrf_token()
    {conn, get_csrf_token()}
  end
end
