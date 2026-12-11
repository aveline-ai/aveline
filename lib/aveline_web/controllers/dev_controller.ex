defmodule AvelineWeb.DevController do
  @moduledoc """
  Development only: the router declares these routes only where
  `:dev_routes` is on (config/dev.exs), so in production and under `mix
  test` there is no route to guess at.

      GET /dev/last-login            the last sign-in mailed: {email, link, code}
      GET /dev/login-as/<who>?to=/p  sign this browser in as an account, by
                                     username or email (made, as a first
                                     sign-in would, if SIGNUP allows)

  `login-as` is the one deliberate exception to "a GET never signs anyone
  in", which is why it exists only here. It mints a real token and spends
  it through the mailed link's own door (`Aveline.SignIn.link/2`).
  """
  use AvelineWeb, :controller

  alias Aveline.Accounts.Users
  alias Aveline.SignIn
  alias Aveline.SignIn.{LoginTokens, Rules, Secrets}
  alias AvelineWeb.Api.AuthController
  alias AvelineWeb.Doors

  @spec last_login(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def last_login(conn, _params) do
    case Aveline.Mail.LastLogin.get() do
      %{email: email, link: link, code: code} -> json(conn, %{ok: true, email: email, link: link, code: code})
      nil -> conn |> put_status(404) |> json(%{ok: false})
    end
  end

  @spec login_as(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def login_as(conn, %{"who" => who} = params) do
    ctx = Doors.sign_in_context(conn)
    to = Rules.where_next(params["to"])

    with {:ok, email} <- email_for(who),
         token = Secrets.token(),
         :ok <-
           LoginTokens.issue(%{
             email: email,
             token_hash: Secrets.hash(token),
             code_hash: nil,
             browser_hash: nil,
             next: to,
             may_create: false,
             now: ctx.now
           }),
         {:ok, signed_in} <- SignIn.link(%{"token" => token}, ctx) do
      {conn, _csrf} = AuthController.apply_sign_in(conn, signed_in)
      redirect(conn, to: to)
    else
      _ -> conn |> put_status(404) |> text("no such account (or SIGNUP does not allow a new one)")
    end
  end

  defp email_for(who) do
    if String.contains?(who, "@") do
      Rules.parse_address(who)
    else
      case Users.by_username(who) do
        nil -> {:error, :unknown}
        user -> {:ok, user.email}
      end
    end
  end
end
