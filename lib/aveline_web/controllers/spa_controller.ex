defmodule AvelineWeb.SpaController do
  @moduledoc """
  Serves the Elm SPA shell. One HTML page for every browser route; Elm
  reads the injected bootstrap (csrf + current user) and owns everything
  after that.
  """
  use AvelineWeb, :controller

  alias Aveline.Accounts

  def index(conn, _params) do
    user =
      case get_session(conn, :user_id) do
        nil -> nil
        id -> Accounts.get_user(id)
      end

    bootstrap = %{
      csrf: Plug.CSRFProtection.get_csrf_token(),
      user: user && %{id: user.id, username: user.username},
      # "open" | "invite" | "closed": which sign-up links the pages show.
      # The server enforces it either way (SignupApiController).
      signup: Atom.to_string(Aveline.Config.signup_mode()),
      # This instance's host, for copy that shows its own address.
      host: String.replace(Aveline.Config.base_url(), ~r{^https?://}, ""),
      # ...and its full address, for the CLI's `aveline login --api-url`.
      url: Aveline.Config.base_url()
    }

    conn
    |> put_root_layout(false)
    |> put_layout(false)
    |> render(:index, bootstrap: bootstrap, page_title: "Aveline")
  end
end
