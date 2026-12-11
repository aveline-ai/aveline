import Config

# AVELINE_TEST_DATABASE names the database; MIX_TEST_PARTITION suffixes it.
config :aveline, Aveline.Repo,
  username: System.get_env("PGUSER", "postgres"),
  password: System.get_env("PGPASSWORD", "postgres"),
  hostname: System.get_env("PGHOST", "localhost"),
  database:
    System.get_env("AVELINE_TEST_DATABASE", "aveline_v2_test") <>
      System.get_env("MIX_TEST_PARTITION", ""),
  pool: Ecto.Adapters.SQL.Sandbox,
  pool_size: System.schedulers_online() * 2

config :aveline, AvelineWeb.Endpoint,
  http: [ip: {127, 0, 0, 1}, port: 4002],
  secret_key_base: "test-only-test-only-test-only-test-only-test-only-test-only-test-0000",
  server: false

config :aveline, Aveline.Mailer, adapter: Swoosh.Adapters.Test
config :swoosh, :api_client, false
# The daily sweep of spent sign-ins is not started under `mix test`.
config :aveline, sweeper: false

config :logger, level: :warning
config :phoenix, :plug_init_mode, :runtime
