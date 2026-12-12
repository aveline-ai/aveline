# Tests tagged `slow` (work that waits real seconds on purpose) run only
# under `bin/check --all`.
# As many cases at a time as the test pool has connections
# (config/test.exs, AVELINE_TEST_POOL_SIZE).
ExUnit.start(
  exclude: [:slow],
  assert_receive_timeout: 2_000,
  max_cases: String.to_integer(System.get_env("AVELINE_TEST_POOL_SIZE", "10"))
)

Ecto.Adapters.SQL.Sandbox.mode(Aveline.Repo, :manual)
