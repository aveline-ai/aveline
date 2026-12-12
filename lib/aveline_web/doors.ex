defmodule AvelineWeb.Doors do
  @moduledoc """
  What the doors share at the edge: a sign-in's context built from a
  request (`sign_in_context/1`, reading the session's browser key, the
  client source and the instance's settings), the time, and writing an
  envelope.
  """
  import Plug.Conn

  alias Aveline.SignIn.{Context, Rules}
  alias AvelineWeb.Envelope

  @browser_key "browser"
  @limit_tag "limit_tag"

  @doc "Where the session keeps the key of the browser's newest sign-in."
  @spec browser_key() :: String.t()
  def browser_key, do: @browser_key

  @doc """
  Where the session keeps the invite a sign-in carried on to the join page
  (`/invite/continue`): the invite's id, never its token.
  """
  @spec invite_key() :: String.t()
  def invite_key, do: "invite"

  @doc "Where the session keeps the browser's limiter tag (stable across starts; not a credential)."
  @spec limit_tag() :: String.t()
  def limit_tag, do: @limit_tag

  @doc "The remembered-accounts cookie's name in this build (`AvelineWeb.SessionCookie`)."
  @spec remembered_cookie() :: String.t()
  def remembered_cookie, do: AvelineWeb.SessionCookie.remembered(secure?())

  @doc "Whether this build's cookies are Secure."
  @spec secure?() :: boolean()
  def secure?, do: AvelineWeb.Endpoint.session_options()[:secure]

  @doc """
  After a sign-in, this browser remembers the account (`avl_known`: up to
  five tags, host-only, HttpOnly, Lax, a year; not a credential), so a
  stranger spending the address's sign-in bucket cannot lock this browser
  out (docs/identity.md, "Rate limits").
  """
  @spec remember(Plug.Conn.t(), String.t()) :: Plug.Conn.t()
  def remember(conn, user_id) do
    conn = fetch_cookies(conn)
    tag = Aveline.SignIn.Secrets.remember_tag(conn.secret_key_base, user_id)
    tags = conn.cookies |> Map.get(remembered_cookie()) |> Rules.remembered_tags() |> Rules.remember(tag)

    put_resp_cookie(conn, remembered_cookie(), Enum.join(tags, "."),
      http_only: true,
      secure: secure?(),
      same_site: "Lax",
      path: "/",
      max_age: 365 * 86_400
    )
  end

  @spec sign_in_context(Plug.Conn.t()) :: Context.t()
  def sign_in_context(conn) do
    %Context{
      now: DateTime.utc_now(),
      browser: get_session(conn, @browser_key),
      tag: get_session(conn, @limit_tag),
      remembered:
        conn |> fetch_cookies() |> Map.get(:cookies) |> Map.get(remembered_cookie()) |> Rules.remembered_tags(),
      remember_secret: conn.secret_key_base,
      source: AvelineWeb.ClientSource.key(conn),
      signup_mode: Aveline.Settings.signup_mode(),
      budget: Aveline.Settings.sign_in_mail_budget(),
      base_url: Aveline.Settings.base_url(),
      mail: Aveline.Settings.mail()
    }
  end

  @doc "Send an envelope: a success's payload, or a refusal's reason."
  @spec send_envelope(Plug.Conn.t(), {:ok, map()} | {:error, Envelope.reason()}) :: Plug.Conn.t()
  def send_envelope(conn, {:ok, payload}), do: send_json(conn, Envelope.ok(payload))
  def send_envelope(conn, {:error, reason}), do: send_json(conn, Envelope.error(reason))

  defp send_json(conn, {status, body}) do
    conn
    |> put_resp_content_type("application/json")
    |> send_resp(status, body)
  end
end
