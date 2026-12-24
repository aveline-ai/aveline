defmodule AvelineWeb.Endpoint do
  use Phoenix.Endpoint, otp_app: :aveline

  # The session cookie: encrypted and signed, host-only (no domain),
  # SameSite=Lax, `secure` in every build but dev's (config :aveline,
  # :session_secure), a year long, and named `__Host-avl_session` wherever
  # it is secure (the browser then refuses it a Domain, a non-/ path, or
  # plain http: `AvelineWeb.SessionCookie`). It holds a signed-in browser's session
  # token (the `sessions` row is the truth), a signing-in browser's key,
  # and the CSRF token. docs/identity.md, "Sessions".
  @secure Application.compile_env(:aveline, :session_secure, true)

  @session_options [
    store: :cookie,
    key: AvelineWeb.SessionCookie.name(@secure),
    path: "/",
    signing_salt: "avl-sign-v2",
    encryption_salt: "avl-encrypt-v2",
    same_site: "Lax",
    secure: @secure,
    http_only: true,
    max_age: 60 * 60 * 24 * 365
  ]

  @doc false
  @spec session_options() :: keyword()
  def session_options, do: @session_options

  # A refusal's unread body: read away, or the connection closed.
  plug AvelineWeb.Plugs.BodyEnd
  plug AvelineWeb.Plugs.ForceSSL
  # A page whose query cannot be read is the page without it.
  plug AvelineWeb.Plugs.PlainQuery

  # The one socket: the session cookie names who it is (connect info).
  socket "/socket", AvelineWeb.UserSocket,
    websocket: [connect_info: [session: @session_options]],
    longpoll: false

  plug Plug.Static,
    at: "/",
    from: :aveline,
    gzip: not code_reloading?,
    only: AvelineWeb.static_paths()

  if code_reloading? do
    plug Phoenix.CodeReloader
    plug Phoenix.Ecto.CheckRepoStatus, otp_app: :aveline
  end

  plug Plug.RequestId
  # The page a mailed link opens has its token in the path: its request
  # line is never logged (`log_level/1`), nor an invite link's.
  plug Plug.Telemetry, event_prefix: [:phoenix, :endpoint], log: {__MODULE__, :log_level, []}

  # A workspace's chat bodies are read after its door (AvelineWeb.Plugs.ChatBody).
  plug AvelineWeb.Plugs.Parsers,
    parsers: [
      {:urlencoded, [length: AvelineWeb.BodyLimits.outside_bytes()] ++ AvelineWeb.BodyLimits.json_read()},
      {:json, [length: AvelineWeb.BodyLimits.outside_bytes()] ++ AvelineWeb.BodyLimits.json_read()}
    ],
    pass: ["*/*"],
    json_decoder: Phoenix.json_library()

  plug Plug.MethodOverride
  plug Plug.Head
  plug Plug.Session, @session_options
  plug AvelineWeb.Router

  @doc "Never log the request line of `/login/<token>`; `:info` otherwise."
  @spec log_level(Plug.Conn.t()) :: false | :info
  def log_level(%Plug.Conn{path_info: ["login" | _]}), do: false
  # An invite link's path is its token, a key to join for fourteen days.
  def log_level(%Plug.Conn{path_info: ["invite" | _]}), do: false
  def log_level(%Plug.Conn{path_info: ["papi", "invites" | _]}), do: false
  def log_level(_conn), do: :info
end
