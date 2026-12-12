# Tests tagged `slow` (work that waits real seconds on purpose) run only
# under `bin/check --all`. Tests tagged `pg_query_role` need the saved
# queries' own database and login role (Aveline.QueryDB): made here when
# the test user may, else skipped with the reason.
excluded =
  case Aveline.QueryDB.setup!() do
    :ok ->
      Aveline.QueryDB.allow_local!()
      # Its database and roles are this run's alone: gone when it ends.
      ExUnit.after_suite(fn _ -> Aveline.QueryDB.drop!() end)
      [:slow]

    {:skip, why} ->
      IO.puts("Skipping the tests tagged pg_query_role: #{why}.")
      [:slow, :pg_query_role]
  end

# As many cases at a time as the test pool has connections
# (config/test.exs, AVELINE_TEST_POOL_SIZE).
ExUnit.start(
  exclude: excluded,
  assert_receive_timeout: 2_000,
  max_cases: String.to_integer(System.get_env("AVELINE_TEST_POOL_SIZE", "10"))
)

Ecto.Adapters.SQL.Sandbox.mode(Aveline.Repo, :manual)
