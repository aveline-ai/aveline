# Tests tagged `slow` (work that waits real seconds on purpose) run only
# under `bin/check --all`.
ExUnit.start(exclude: [:slow], assert_receive_timeout: 2_000)
Ecto.Adapters.SQL.Sandbox.mode(Aveline.Repo, :manual)
