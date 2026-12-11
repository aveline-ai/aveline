import Config

config :swoosh, api_client: Swoosh.ApiClient.Finch, finch_name: Aveline.Finch
config :swoosh, local: false

config :logger, level: :info

# Runtime production configuration (DB url, secret key base, host, sentry dsn)
# is in config/runtime.exs and pulled from environment variables / Fly secrets.

# The session cookie is host-only (no domain attribute): an instance never
# shares its cookie with sibling subdomains. Its options are fixed at
# compile time; an http-only self-hosted build (docker compose) turns off
# `secure` with the SESSION_COOKIE_SECURE build arg.
session_secure? = System.get_env("SESSION_COOKIE_SECURE", "true") == "true"

config :aveline,
  session_options: [
    store: :cookie,
    key: "_aveline_key",
    signing_salt: "D5I5dAJs",
    same_site: "Lax",
    secure: session_secure?,
    max_age: 60 * 60 * 24 * 365
  ]

config :sentry,
  environment_name: "prod",
  enable_source_code_context: true,
  root_source_code_paths: [File.cwd!()],
  integrations: [
    oban: [
      capture_errors: true,
      cron: [enabled: true]
    ]
  ]
