defmodule Aveline.OrientationRaceTest do
  @moduledoc """
  A workspace's orientation is made on its first read
  (`Aveline.Docs.Store.ensure_orientation/1`). Two first reads at once, on
  two real connections (outside the sandbox, which would put them one
  after the other on its one connection): one row, the same doc for both,
  no error. What it makes is deleted after (its workspace and account).
  """
  use ExUnit.Case, async: false

  alias Aveline.Repo

  setup do
    :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, sandbox: false)
    owner = AvelineWeb.ChatCase.account("orient")
    ws = AvelineWeb.ChatCase.workspace(owner, "orient")

    on_exit(fn ->
      :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, sandbox: false)
      Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [ws.id])
      Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [owner.id])
      Ecto.Adapters.SQL.Sandbox.checkin(Repo)
    end)

    %{ws: ws}
  end

  test "two first reads at once: one orientation, the same for both, no error", %{ws: ws} do
    for _round <- 1..5 do
      Repo.query!("DELETE FROM docs WHERE workspace_id = $1::text::uuid", [ws.id])
      parent = self()

      readers =
        for _ <- 1..2 do
          Task.async(fn ->
            :ok = Ecto.Adapters.SQL.Sandbox.checkout(Repo, sandbox: false)
            send(parent, {:ready, self()})
            receive do: (:go -> :ok)
            doc = Aveline.Docs.Store.orientation(ws.scope)
            Ecto.Adapters.SQL.Sandbox.checkin(Repo)
            doc
          end)
        end

      for _ <- readers, do: assert_receive({:ready, _})
      for %{pid: pid} <- readers, do: send(pid, :go)
      [a, b] = Task.await_many(readers, 10_000)

      assert a.id != nil and a.id == b.id

      assert [[1]] =
               Repo.query!("SELECT count(*)::int FROM docs WHERE workspace_id = $1::text::uuid AND orientation", [ws.id]).rows
    end
  end
end
