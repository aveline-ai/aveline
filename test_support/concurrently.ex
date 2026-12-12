defmodule Aveline.Concurrently do
  @moduledoc """
  Run requests at once against the sandbox, for the race tests (two
  spends, two taps, a tap against a withdrawal, ...): each function in a
  task of the test's own (`Task.async`, so it reaches the test's sandbox
  connection through `$callers`), every one awaited before this returns,
  so none outlives the test or its sandbox owner. The answers come back in
  the order given.

  In the sandbox every process of a test shares ONE connection, so the
  database sees these one after another; what races is everything around
  it (the reads before a write, the conditional UPDATE, the replies).
  config/test.exs lets a request wait its turn for that connection
  (`queue_target`) instead of being dropped on a loaded machine.
  """

  @spec run([(-> term())], timeout()) :: [term()]
  def run(funs, timeout \\ 15_000) when is_list(funs) do
    funs |> Enum.map(&Task.async/1) |> Task.await_many(timeout)
  end
end
