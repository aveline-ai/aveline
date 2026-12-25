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
    plug AvelineWeb.Plugs.ContentSecurity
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
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
    plug AvelineWeb.Plugs.WorkspaceDoor, :json
    plug :accepts, ["json"]
    plug :protect_api_from_forgery
    # A member at an owner's upload door: the unknown answer before
    # anything is spent on them (routes with `owners_only: true`).
    plug AvelineWeb.Plugs.OwnersOnly
    # A chat upload's minute and slot are spent before its body is read;
    # the body is read only now, past the door (AvelineWeb.Plugs.Parsers).
    plug AvelineWeb.Plugs.ChatUploads
    plug AvelineWeb.Plugs.ChatBody
  end

  # The same plugs as `:papi_workspace` before its door, so an address under
  # /papi that names nothing answers exactly as a door that turned a
  # stranger away.
  pipeline :papi_unknown do
    plug :accepts, ["json"]
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
  end

  # An invite link's JSON: its door (a valid link only) BEFORE forgery
  # protection, so a wrong, revoked or expired token answers as an address
  # that names nothing.
  pipeline :papi_invite do
    plug :accepts, ["json"]
    plug :fetch_session
    plug AvelineWeb.Plugs.Reader
    plug AvelineWeb.Plugs.InviteDoor, :json
    plug :protect_api_from_forgery
  end

  pipeline :invite_page do
    plug AvelineWeb.Plugs.InviteDoor, :page
  end

  # A workspace's pages: the door, then the shell.
  pipeline :workspace_page do
    plug AvelineWeb.Plugs.WorkspaceDoor, :page
  end

  # Agents' API (/api/workspaces/<slug>/agent/...): a bearer agent key of
  # that workspace and no session (so no forgery protection), then the
  # kind gate, the upload slot and the body (docs/agents.md).
  pipeline :agent do
    plug AvelineWeb.Plugs.AgentDoor
    plug :accepts, ["json"]
    plug AvelineWeb.Plugs.ChatUploads, agent: true
    plug AvelineWeb.Plugs.ChatBody
  end

  # Everything else under /api: no door to pass, the unknown answer.
  pipeline :api_unknown do
  end

  # The heartbeat: JSON, no session, no key.
  pipeline :api_open do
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
    # The time zone this browser is in, said by the page itself.
    post "/me/zone", AuthController, :zone
    # "Revoke my agent keys": every builder of the reader's, every workspace
    # (Log out everywhere ends sessions, never agent keys).
    post "/me/agents/revoke", MyAgentController, :revoke_all

    # One's own photo (docs/api.md, "A person's photo"): the body of a set
    # is the JPEG, which the endpoint's parsers pass over unread.
    post "/me/photo", PhotoController, :set
    delete "/me/photo", PhotoController, :remove
    get "/me/photo/:version", PhotoController, :own

    post "/workspaces", WorkspaceController, :create
    # The reader's own default workspace (the one `/` opens for them).
    post "/me/default-workspace", WorkspaceController, :set_default
    # What each of the reader's workspaces' bells says (the switcher's badges).
    get "/me/news", WorkspaceController, :news
  end

  scope "/papi/workspaces/:slug", AvelineWeb.Api do
    pipe_through :papi_workspace

    # The workspace overview: the Workshop's thread list (`Aveline.Chat.People`),
    # with the workspace itself.
    get "/", ChatController, :index

    post "/threads", ChatController, :create, private: %{chat_files: true}
    get "/threads", ChatController, :search
    get "/threads/:id", ChatController, :show
    # Docs, threads and messages in one search, and a thread's matching
    # messages for the page that opens it at one (`Aveline.Search`).
    get "/search", ChatController, :search_all
    get "/threads/:id/matches", ChatController, :matches
    post "/threads/:id/messages", ChatController, :post_message, private: %{chat_files: true}
    post "/threads/:id/title", ChatController, :rename
    post "/threads/:id/archive", ChatController, :archive
    post "/threads/:id/unarchive", ChatController, :unarchive
    # One agent's search, as its thread shows it (docs/api.md, "An agent's searches in a thread").
    get "/agent-searches/:id", ChatController, :agent_search
    post "/threads/:id/read", ChatController, :read
    post "/threads/:id/forms/:form_id/answer", ChatController, :answer_form
    post "/threads/:id/archive-card", ChatController, :archive_ask
    post "/threads/:id/archive-cards/:card_id/answer", ChatController, :archive_answer
    post "/threads/:id/record", ChatController, :record
    # A person's review of a mock grid (docs/api.md, "A review of a grid").
    post "/threads/:id/grids/:message_id/review", ChatController, :review_grid
    post "/threads/:id/pin", ChatController, :pin
    post "/threads/:id/unpin", ChatController, :unpin
    post "/messages/:id/answer", ChatController, :answer
    post "/messages/:id/react", ChatController, :react
    get "/files/:id", ChatController, :file
    # The workspace's logo (docs/api.md, "A workspace's logo"): any member
    # reads it; an owner sets (an upload, as a chat image is) and removes it.
    get "/logo", LogoController, :facts
    post "/logo", LogoController, :set, private: %{chat_files: :logo, owners_only: true}
    delete "/logo", LogoController, :remove, private: %{owners_only: true}
    get "/logo/:version", LogoController, :image

    # The photo of someone who is in the workspace now (docs/api.md, "A
    # person's photo"), under the version it has now.
    get "/people/:user/photo/:version", PhotoController, :person
    get "/releases", ChatController, :releases
    # Skills (docs/api.md, "Skills"): any member reads them and may ask the
    # deployer for a sync; only the deployer's key writes them (below).
    get "/skills", SkillsController, :list
    post "/skills/sync-request", SkillsController, :ask
    get "/skills/:skill", SkillsController, :show
    get "/bell", ChatController, :bell
    post "/bell/read", ChatController, :bell_read
    # Members and the invite link (docs/api.md, "Members"): owners' doors
    # but the list and leave.
    get "/members", MembersController, :index
    get "/members/events", MembersController, :events
    post "/members/:user_id/role", MembersController, :role
    delete "/members/:user_id", MembersController, :remove
    post "/leave", MembersController, :leave
    get "/invites", MembersController, :invite
    post "/invites", MembersController, :make_invite
    delete "/invites", MembersController, :revoke_invite
    post "/agents/deployer", ChatController, :mint_deployer

    # "My agent": builders (docs/agents.md, "Builder agents").
    get "/agents", MyAgentController, :panel
    post "/agents/mine", MyAgentController, :mine
    post "/agents/mine/revoke", MyAgentController, :revoke_mine
    post "/agents/requests", MyAgentController, :ask
    post "/agents/requests/:id/approve", MyAgentController, :approve
    post "/agents/requests/:id/decline", MyAgentController, :decline
    post "/agents/reveal", MyAgentController, :reveal
    post "/agents/route", MyAgentController, :route
    post "/agents/:id/revoke", MyAgentController, :revoke
    post "/threads/:id/agent", MyAgentController, :move

    # Docs (docs/api.md, "Docs").
    get "/docs", DocsController, :list
    post "/docs", DocsController, :create
    get "/docs/:doc", DocsController, :show
    get "/docs/:doc/history", DocsController, :history
    post "/docs/:doc", DocsController, :save
    post "/docs/:doc/edit", DocsController, :edit
    post "/docs/:doc/restore", DocsController, :restore
    post "/docs/:doc/questions", DocsController, :questions
    post "/docs/:doc/move", DocsController, :move
    post "/docs/:doc/delete", DocsController, :delete
    post "/docs/:doc/undelete", DocsController, :undelete
    # One's own pins: people's alone (no agent's door has them).
    post "/docs/:doc/pin", DocsController, :pin
    post "/docs/:doc/unpin", DocsController, :unpin
    get "/doc-questions", DocsController, :question_search
    get "/doc-links", DocsController, :links
    get "/doc-tags", DocsController, :tags
    post "/doc-tags", DocsController, :create_tag
    post "/doc-tags/:doc", DocsController, :update_tag
    post "/doc-tags/:doc/delete", DocsController, :delete_tag
    get "/docs-board", DocsController, :board
    get "/doc-views", DocsController, :views
    post "/doc-views", DocsController, :create_view
    post "/doc-views/:doc", DocsController, :update_view
    post "/doc-views/:doc/delete", DocsController, :delete_view
    post "/doc-views/:doc/pin", DocsController, :pin_view
    post "/doc-views/:doc/unpin", DocsController, :unpin_view

    # Connections (an owner's writes) and saved queries (docs/api.md, "Queries").
    get "/connections", QueriesController, :connections
    post "/connections", QueriesController, :create_connection
    post "/connections/:name", QueriesController, :update_connection
    post "/connections/:name/password", QueriesController, :rotate
    post "/connections/:name/delete", QueriesController, :delete_connection
    post "/connections/:name/test", QueriesController, :test_connection
    get "/queries", QueriesController, :list
    post "/queries", QueriesController, :create
    get "/queries/:name", QueriesController, :show
    get "/queries/:name/history", QueriesController, :history
    get "/queries/:name/docs", QueriesController, :docs
    post "/queries/:name", QueriesController, :save
    post "/queries/:name/restore", QueriesController, :restore
    post "/queries/:name/delete", QueriesController, :delete
    post "/queries/:name/undelete", QueriesController, :undelete
    post "/queries/:name/run", QueriesController, :run
  end

  # The agents' doors (docs/agents.md). Each route says which kinds of
  # agent it admits (`agent_kinds`: :both or :builder); an unmarked route
  # is the deployer's alone (AvelineWeb.Plugs.AgentDoor), and the handlers
  # ask again.
  scope "/api/workspaces/:slug/agent", AvelineWeb.Api do
    pipe_through :agent

    get "/whoami", AgentController, :whoami, private: %{agent_kinds: :both}
    get "/inbox", AgentController, :inbox, private: %{agent_kinds: :both}
    post "/messages", AgentController, :post_message, private: %{chat_files: true, agent_kinds: :both}
    post "/approvals", AgentController, :approval, private: %{chat_files: true, agent_kinds: :deployer}
    put "/status", AgentController, :status, private: %{agent_kinds: :both}
    get "/threads", AgentController, :threads, private: %{agent_kinds: :both}
    get "/threads/:id", AgentController, :thread, private: %{agent_kinds: :both}
    post "/threads/:id/title", AgentController, :rename, private: %{agent_kinds: :both}
    get "/files/:id", AgentController, :file, private: %{agent_kinds: :both}
    post "/handover", AgentController, :handover, private: %{agent_kinds: :builder}
    get "/approvals/:id", AgentController, :card, private: %{agent_kinds: :deployer}
    post "/approvals/:id/spend", AgentController, :spend, private: %{agent_kinds: :deployer}
    post "/approvals/:id/withdraw", AgentController, :withdraw, private: %{agent_kinds: :deployer}
    post "/forms", AgentController, :ask, private: %{agent_kinds: :both}
    post "/forms/:id/withdraw", AgentController, :withdraw_form, private: %{agent_kinds: :both}
    post "/archive-cards", AgentController, :archive_card, private: %{agent_kinds: :both}
    post "/archive-cards/withdraw", AgentController, :withdraw_archive_card, private: %{agent_kinds: :both}
    get "/releases", AgentController, :releases, private: %{agent_kinds: :both}
    post "/releases", AgentController, :post_release, private: %{agent_kinds: :deployer}

    # Docs (docs/api.md, "Docs"): both kinds read and write.
    get "/orientation", DocsController, :orientation, private: %{agent_kinds: :both}
    get "/docs", DocsController, :list, private: %{agent_kinds: :both}
    post "/docs", DocsController, :create, private: %{agent_kinds: :both}
    get "/docs/:doc", DocsController, :show, private: %{agent_kinds: :both}
    get "/docs/:doc/history", DocsController, :history, private: %{agent_kinds: :both}
    post "/docs/:doc", DocsController, :save, private: %{agent_kinds: :both}
    post "/docs/:doc/edit", DocsController, :edit, private: %{agent_kinds: :both}
    post "/docs/:doc/restore", DocsController, :restore, private: %{agent_kinds: :both}
    post "/docs/:doc/questions", DocsController, :questions, private: %{agent_kinds: :both}
    post "/docs/:doc/delete", DocsController, :delete, private: %{agent_kinds: :both}
    post "/docs/:doc/undelete", DocsController, :undelete, private: %{agent_kinds: :both}
    get "/doc-questions", DocsController, :question_search, private: %{agent_kinds: :both}
    get "/doc-links", DocsController, :links, private: %{agent_kinds: :both}
    get "/doc-tags", DocsController, :tags, private: %{agent_kinds: :both}
    post "/doc-tags", DocsController, :create_tag, private: %{agent_kinds: :both}
    post "/doc-tags/:doc", DocsController, :update_tag, private: %{agent_kinds: :both}
    post "/doc-tags/:doc/delete", DocsController, :delete_tag, private: %{agent_kinds: :both}
    get "/docs-board", DocsController, :board, private: %{agent_kinds: :both}
    get "/doc-views", DocsController, :views, private: %{agent_kinds: :both}
    post "/doc-views", DocsController, :create_view, private: %{agent_kinds: :both}
    post "/doc-views/:doc", DocsController, :update_view, private: %{agent_kinds: :both}
    post "/doc-views/:doc/delete", DocsController, :delete_view, private: %{agent_kinds: :both}

    # Skills (docs/api.md, "Skills"): both kinds search them (`?q=`) and
    # read one; the deployer alone reads what the instance holds (no
    # `q`: the handler refuses a builder) and syncs it. A sync's body is
    # read no further than a sync's own length, with an upload slot held
    # (`chat_files: :skills`).
    get "/skills", SkillsController, :held, private: %{agent_kinds: :both}
    get "/skills/:skill", SkillsController, :read, private: %{agent_kinds: :both}
    post "/skills/sync", SkillsController, :sync, private: %{chat_files: :skills, agent_kinds: :deployer}

    # Connections (names to use) and saved queries: both kinds.
    get "/connections", QueriesController, :connections, private: %{agent_kinds: :both}
    get "/queries", QueriesController, :list, private: %{agent_kinds: :both}
    post "/queries", QueriesController, :create, private: %{agent_kinds: :both}
    get "/queries/:name", QueriesController, :show, private: %{agent_kinds: :both}
    get "/queries/:name/history", QueriesController, :history, private: %{agent_kinds: :both}
    get "/queries/:name/docs", QueriesController, :docs, private: %{agent_kinds: :both}
    post "/queries/:name", QueriesController, :save, private: %{agent_kinds: :both}
    post "/queries/:name/restore", QueriesController, :restore, private: %{agent_kinds: :both}
    post "/queries/:name/delete", QueriesController, :delete, private: %{agent_kinds: :both}
    post "/queries/:name/undelete", QueriesController, :undelete, private: %{agent_kinds: :both}
    post "/queries/:name/run", QueriesController, :run, private: %{agent_kinds: :both}
  end

  scope "/papi/invites/:token", AvelineWeb.Api do
    pipe_through :papi_invite

    get "/", InviteController, :info
    post "/accept", InviteController, :accept
  end

  scope "/papi", AvelineWeb.Api do
    pipe_through :papi_unknown

    match :*, "/*path", WorkspaceController, :unknown
  end

  # Whether this address is an Aveline, and the CLI handshake (no key).
  scope "/api", AvelineWeb.Api do
    pipe_through :api_open

    get "/heartbeat", HeartbeatController, :show
  end

  scope "/api", AvelineWeb.Api do
    pipe_through :api_unknown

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

  # An invite link's page: the workspace's name for whoever holds a valid
  # link; the unknown page for any other token. It writes nothing.
  scope "/invite/:token", AvelineWeb do
    pipe_through [:browser, :invite_page]

    get "/", SpaController, :invite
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
