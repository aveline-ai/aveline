# Compile-time configuration, every environment. Runtime settings (the
# database URL, the host, SIGNUP, mail) are read in config/runtime.exs.
import Config

# A token, a code, a password and an invite link (`invite`, and `next`, which
# may be one) never reach a log line.
config :phoenix, :filter_parameters, ["password", "token", "code", "secret", "invite", "next", "zone"]

config :aveline,
  env: config_env(),
  ecto_repos: [Aveline.Repo],
  generators: [timestamp_type: :utc_datetime_usec, binary_id: true],
  # Who may create an account (SIGNUP, read at boot in runtime.exs):
  # :open, :invite or :closed. docs/identity.md, "Sign-up mode".
  signup: :open,
  # The development routes (/dev/*): compiled in only where this is true,
  # which only config/dev.exs does (test/aveline_web/dev_routes_test.exs).
  dev_routes: false,
  # The session cookie's `secure` flag, fixed at compile time: on in every
  # build but dev's, and an http-only self-hosted build (docker compose)
  # turns it off with the SESSION_COOKIE_SECURE build argument.
  session_secure: System.get_env("SESSION_COOKIE_SECURE", "true") == "true",
  # The sign-in mail's fixed-window ceilings (Aveline.Limiter, this node's
  # memory): per browser, per address, per source (an HMAC of the trusted
  # client-IP header; without one the bucket is left out) and everybody's.
  sign_in_mail_budget: [
    browser: [limit: 10, window_s: 3_600],
    address: [limit: 30, window_s: 3_600],
    source: [limit: 20, window_s: 3_600],
    global: [limit: 200, window_s: 86_400]
  ]

config :aveline, Aveline.Repo,
  migration_timestamps: [type: :utc_datetime_usec],
  migration_primary_key: [type: :binary_id],
  migration_foreign_key: [type: :binary_id]

config :aveline, AvelineWeb.Endpoint,
  url: [host: "localhost"],
  adapter: Bandit.PhoenixAdapter,
  render_errors: [
    formats: [html: AvelineWeb.ErrorHTML, json: AvelineWeb.ErrorJSON],
    layout: false
  ],
  pubsub_server: Aveline.PubSub

config :swoosh, api_client: Swoosh.ApiClient.Req
config :aveline, Aveline.Mailer, adapter: Swoosh.Adapters.Local

# Tailwind v4 (the version is required): assets/css/app.css in, the one
# stylesheet out.
config :tailwind,
  version: "4.1.7",
  aveline: [
    args: ~w(
      --input=assets/css/app.css
      --output=priv/static/assets/css/app.css
    ),
    cd: Path.expand("..", __DIR__)
  ]

config :logger, :default_formatter,
  format: "$time $metadata[$level] $message\n",
  metadata: [:request_id]

config :phoenix, :json_library, Jason

import_config "#{config_env()}.exs"
