defmodule Aveline.SandboxQueueTest do
  @moduledoc """
  A test's processes share ONE sandbox connection: a request made while
  another holds it in a transaction waits its turn (config/test.exs,
  `queue_target`), never dropped after ~100 ms as with DBConnection's
  defaults, the cause of the race tests' and channels' "could not checkout
  the connection owned by" failures on a loaded machine.
  """
  use ExUnit.Case, async: false

  @moduletag :slow

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: true)
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(owner) end)
  end

  test "requests that wait for a held connection are served, not dropped" do
    for _ <- 1..8 do
      answers =
        Aveline.Concurrently.run([
          fn -> Aveline.Repo.transaction(fn -> Aveline.Repo.query!("SELECT pg_sleep(0.3)") end) end,
          fn -> Aveline.Repo.query("SELECT 1") end,
          fn -> Aveline.Repo.query("SELECT 1") end
        ])

      assert [{:ok, _}, {:ok, %{rows: [[1]]}}, {:ok, %{rows: [[1]]}}] = answers
    end
  end
end
