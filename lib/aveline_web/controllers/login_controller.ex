defmodule AvelineWeb.LoginController do
  @moduledoc """
  `GET /login/<token>`: the page a mailed sign-in link opens. **It writes
  nothing**: it reads the token and serves the shell with what it names
  (`<meta name="login">`: confirm, or expired). The page's Log in button
  POSTs `/papi/auth/link`, the one thing that spends it, so a mail scanner
  that prefetches the link cannot burn it and no other site can sign a
  visitor in with an image tag. Never indexed; its request line is never
  logged (`AvelineWeb.Endpoint.log_level/1`: the path is the token).
  """
  use AvelineWeb, :controller

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"token" => token}) do
    flags = Aveline.SignIn.link_flags(token, DateTime.utc_now())
    AvelineWeb.SpaController.render_shell(conn, 200, %{title: AvelineWeb.Title.log_in(), no_index: true, login: flags})
  end
end
