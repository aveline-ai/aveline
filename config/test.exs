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
  # Small: the local Postgres is shared by several projects and checks
  # (bin/check, bin/merge, bin/gate at once). test_helper.exs runs as many
  # cases at a time as there are connections.
  pool_size: String.to_integer(System.get_env("AVELINE_TEST_POOL_SIZE", "10")),
  # A test's processes share ONE sandbox connection: a request that waits
  # for it while another holds it in a transaction is queued, not dropped
  # after ~100 ms (DBConnection's defaults, 50 ms target / 1 s interval),
  # so a race test on a loaded machine waits its turn instead of failing.
  # The same waits in production are DBConnection's defaults.
  queue_target: 2_000,
  queue_interval: 10_000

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

# The suite's queries database lives on the instance's own Postgres
# server: refuse only the instance's exact database there (compiled in;
# prod and dev refuse the whole server, docs/queries.md).
config :aveline, :queries_exact_instance_rule, true
