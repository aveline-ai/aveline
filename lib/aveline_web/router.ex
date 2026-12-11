defmodule AvelineWeb.Router do
  use AvelineWeb, :router

  require Logger

  # Every page: the Elm shell, with who is reading.
  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
    plug :protect_from_forgery
    plug :put_secure_browser_headers
  end

  # The JSON the Elm client reads: the session (who is reading) and forgery
  # protection, answered as JSON (the client sends `x-csrf-token`).
  pipeline :papi do
    plug :accepts, ["json"]
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
    plug :protect_api_from_forgery
  end

  # A workspace's JSON: the door BEFORE forgery protection, so a stranger
  # (signed out, not a member, a slug that names nothing) gets the unknown
  # answer, never a 403 saying a route is there.
  pipeline :papi_workspace do
    plug :accepts, ["json"]
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
    plug AvelineWeb.Plugs.WorkspaceDoor, :json
    plug :protect_api_from_forgery
  end

  # The same plugs as `:papi_workspace` before its door, so an address under
  # /papi that names nothing answers exactly as a door that turned a
  # stranger away.
  pipeline :papi_unknown do
    plug :accepts, ["json"]
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
  end

  # A workspace's pages: the door, then the shell.
  pipeline :workspace_page do
    plug AvelineWeb.Plugs.WorkspaceDoor, :page
  end

  # Agents' API (/api/workspaces/<slug>/agent/...): a bearer agent key and
  # no session. Its key plug and its doors arrive in PR 2; until then every
  # address here is the unknown answer.
  pipeline :agent do
    plug :accepts, ["json"]
  end

  scope "/papi", AvelineWeb.Api do
    pipe_through :papi

    # Signing in (docs/identity.md): every one a POST.
    post "/auth/start", AuthController, :start
    post "/auth/link", AuthController, :link
    post "/auth/code", AuthController, :code
    post "/auth/logout", AuthController, :logout
    post "/auth/logout-everywhere", AuthController, :logout_everywhere

    get "/me", AuthController, :me
    post "/me/username", AuthController, :rename

    post "/workspaces", WorkspaceController, :create
  end

  scope "/papi/workspaces/:slug", AvelineWeb.Api do
    pipe_through :papi_workspace

    get "/", WorkspaceController, :show
  end

  scope "/papi", AvelineWeb.Api do
    pipe_through :papi_unknown

    match :*, "/*path", WorkspaceController, :unknown
  end

  scope "/api", AvelineWeb.Api do
    pipe_through :agent

    match :*, "/*path", WorkspaceController, :unknown
  end

  # Development only, compiled out of every build without `:dev_routes`
  # (prod and `mix test` alike; test/aveline_web/dev_routes_test.exs).
  if Application.compile_env(:aveline, :dev_routes) do
    scope "/dev" do
      pipe_through :browser

      forward "/mailbox", Plug.Swoosh.MailboxPreview
      get "/last-login", AvelineWeb.DevController, :last_login
      get "/login-as/:who", AvelineWeb.DevController, :login_as
    end
  end

  scope "/w/:slug", AvelineWeb do
    pipe_through [:browser, :workspace_page]

    get "/", SpaController, :workspace
    get "/*rest", SpaController, :workspace
  end

  scope "/", AvelineWeb do
    pipe_through :browser

    get "/", SpaController, :home
    get "/new", SpaController, :new_workspace

    # The page a mailed link opens: reads the token, writes nothing.
    get "/login/:token", LoginController, :show

    # Anything else: the app's unknown page, 404.
    get "/*path", SpaController, :not_found
  end

  # Forgery protection for the JSON the client reads, answered as JSON: a
  # write whose token matches no session (a tab left open across a lost
  # cookie) is a 403 with code `csrf`, which the client answers by asking
  # /papi/me for a fresh token and trying once more.
  @spec protect_api_from_forgery(Plug.Conn.t(), term()) :: Plug.Conn.t()
  def protect_api_from_forgery(conn, _opts) do
    protect_from_forgery(conn, [])
  rescue
    Plug.CSRFProtection.InvalidCSRFTokenError ->
      Logger.info("stale CSRF token on #{conn.method} #{conn.request_path}")
      {status, body} = AvelineWeb.Envelope.error(:csrf)

      conn
      |> put_resp_content_type("application/json")
      |> send_resp(status, body)
      |> halt()
  end
end
