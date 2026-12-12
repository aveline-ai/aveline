import Config

# The database is yours to name (AVELINE_DEV_DATABASE), so two checkouts
# on one machine never share one.
config :aveline, Aveline.Repo,
  username: System.get_env("PGUSER", "postgres"),
  password: System.get_env("PGPASSWORD", "postgres"),
  hostname: System.get_env("PGHOST", "localhost"),
  database: System.get_env("AVELINE_DEV_DATABASE", "aveline_v2_dev"),
  stacktrace: true,
  show_sensitive_data_on_connection_error: true,
  pool_size: 10

config :aveline, AvelineWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: String.to_integer(System.get_env("PORT", "4780"))],
  check_origin: false,
  code_reloader: true,
  debug_errors: true,
  secret_key_base: "dev-only-dev-only-dev-only-dev-only-dev-only-dev-only-dev-only-0000",
  watchers: [
    tailwind: {Tailwind, :install_and_run, [:aveline, ~w(--watch)]},
    node: ["build.js", "--watch", cd: Path.expand("../assets", __DIR__)]
  ]

config :aveline, dev_routes: true, session_secure: false

config :logger, :default_formatter, format: "[$level] $message\n"
config :phoenix, :stacktrace_depth, 20
config :phoenix, :plug_init_mode, :runtime

# Like the suite (config/test.exs): a developer's scratch query database
# lives on the same local Postgres as the dev database, so only the
# instance's exact database is refused here. Compiled in; a release
# (MIX_ENV=prod) refuses the instance's whole server.
config :aveline, :queries_exact_instance_rule, true
