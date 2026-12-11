defmodule Aveline.DataCase do
  @moduledoc "Tests that touch the database: each checks out its own sandboxed connection."
  use ExUnit.CaseTemplate

  using do
    quote do
      alias Aveline.Repo
      import Aveline.DataCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    :ok
  end
end
