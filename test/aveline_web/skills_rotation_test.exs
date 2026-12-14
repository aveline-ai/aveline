defmodule AvelineWeb.SkillsRotationTest do
  @moduledoc """
  A sync and a rotation of the deployer's key at the same moment
  (docs/api.md, "Skills": "The key is read again at the write"), on REAL
  connections: the sandbox gives a test one connection and one
  transaction, where no lock ever waits, so each side here runs unboxed
  (`Ecto.Adapters.SQL.Sandbox.unboxed_run/2`), each on its own
  connection. Rows are committed to the test database and removed after
  (`on_exit`).

  Nothing here sleeps and hopes. Each step is held where it is by a lock
  the test itself holds, and the test goes on only once Postgres says
  the other side is waiting on a lock (`pg_stat_activity`):

    * a sync that has read its key holds the key's row (`FOR SHARE`): a
      rotation that starts then waits until the sync has ended, and the
      sync is written by a key that was live for the whole of it;
    * a sync that starts while a rotation is uncommitted waits for it,
      then reads the row again, revoked, and writes nothing.
  """
  use ExUnit.Case, async: false

  alias Aveline.Repo
  alias Aveline.Skills.{Rules, Store}
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag timeout: 60_000

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  defp command(skills) do
    {:ok, command} = Rules.parse_sync(%{"commit" => String.duplicate("a", 40), "skills" => skills})
    command
  end

  defp skill(name, body) do
    sha = :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower)
    %{"name" => name, "sha256" => sha, "body" => body}
  end

  setup do
    made =
      unboxed(fn ->
        owner = AvelineWeb.ChatCase.account("rot")
        ws = AvelineWeb.ChatCase.workspace(owner, "rotation")
        {:ok, %{agent: agent}} = Aveline.Agents.mint_deployer(ws.scope, nil, DateTime.utc_now())
        {:ok, _request, true} = Store.ask(ws.scope, owner.id, DateTime.utc_now())
        %{owner: owner, ws: ws, key_id: agent.id}
      end)

    on_exit(fn ->
      unboxed(fn ->
        Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [made.ws.id])
        Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [made.owner.id])
      end)
    end)

    made
  end

  # Runs `fun` unboxed in its own process, inside a transaction it keeps
  # open until `release/1`.
  defp hold(fun) do
    test = self()

    task =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transaction(fn ->
            result = fun.()
            send(test, {:held, self()})

            receive do
              :release -> result
            end
          end)
        end)
      end)

    assert_receive {:held, _pid}, 10_000
    task
  end

  defp release(task) do
    send(task.pid, :release)
    Task.await(task, 10_000)
  end

  # Waits until a statement starting with `sql` is waiting on a lock in this database.
  defp await_waiting(sql, tries \\ 500) do
    waiting =
      unboxed(fn ->
        Repo.query!(
          "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() " <>
            "AND wait_event_type = 'Lock' AND query LIKE $1",
          [sql <> "%"]
        ).rows
      end)

    cond do
      waiting != [[0]] ->
        :ok

      tries == 0 ->
        flunk("nothing is waiting on a lock in: " <> sql)

      true ->
        Process.sleep(10)
        await_waiting(sql, tries - 1)
    end
  end

  defp live_key(ws) do
    unboxed(fn ->
      Repo.query!(
        "SELECT id FROM agents WHERE workspace_id = $1::text::uuid AND kind = 'deployer' AND revoked_at IS NULL",
        [ws.id]
      ).rows
    end)
  end

  defp syncs(ws) do
    unboxed(fn ->
      Repo.query!("SELECT agent_id FROM skill_syncs WHERE workspace_id = $1::text::uuid ORDER BY id", [ws.id]).rows
    end)
  end

  test "a rotation that starts during a sync waits for it: the sync is written by a key live to its end", ctx do
    # The sync will stop where it clears the pending request: the test holds that row.
    holder =
      hold(fn ->
        Repo.query!("SELECT id FROM skill_sync_requests WHERE workspace_id = $1::text::uuid FOR UPDATE", [ctx.ws.id])
      end)

    syncing =
      Task.async(fn ->
        unboxed(fn -> Store.sync(ctx.ws.scope, ctx.key_id, command([skill("pdf", "x")]), DateTime.utc_now()) end)
      end)

    # It has read its key (and holds the row) and now waits on the request's row.
    await_waiting("DELETE FROM skill_sync_requests")

    rotating =
      Task.async(fn ->
        unboxed(fn -> Aveline.Agents.mint_deployer(ctx.ws.scope, nil, DateTime.utc_now()) end)
      end)

    # The rotation waits on the key's row: it cannot commit while the sync is open.
    await_waiting("UPDATE agents SET revoked_at")
    assert Task.yield(rotating, 0) == nil
    assert live_key(ctx.ws) == [[ctx.key_id]]

    release(holder)

    assert {:ok, sync, _plan} = Task.await(syncing, 10_000)
    assert sync.agent.id == ctx.key_id
    assert {:ok, %{revoked: revoked, agent: fresh}} = Task.await(rotating, 10_000)
    assert revoked == ctx.key_id
    assert live_key(ctx.ws) == [[fresh.id]]
    assert syncs(ctx.ws) == [[ctx.key_id]]

    # The old key writes nothing more.
    assert unboxed(fn -> Store.sync(ctx.ws.scope, ctx.key_id, command([]), DateTime.utc_now()) end) ==
             {:error, :not_found}

    assert syncs(ctx.ws) == [[ctx.key_id]]
  end

  test "a sync that starts during a rotation waits for it, then writes nothing", ctx do
    # The rotation is done and not yet committed.
    rotation = hold(fn -> Aveline.Agents.mint_deployer(ctx.ws.scope, nil, DateTime.utc_now()) end)

    syncing =
      Task.async(fn ->
        unboxed(fn -> Store.sync(ctx.ws.scope, ctx.key_id, command([skill("pdf", "x")]), DateTime.utc_now()) end)
      end)

    # The old key's sync waits on its own row, which the rotation holds.
    await_waiting("SELECT 1 FROM agents")
    assert Task.yield(syncing, 0) == nil

    assert {:ok, {:ok, %{revoked: revoked, agent: fresh}}} = release(rotation)
    assert revoked == ctx.key_id

    assert Task.await(syncing, 10_000) == {:error, :not_found}
    assert syncs(ctx.ws) == []

    unboxed(fn ->
      assert Repo.query!("SELECT count(*) FROM skills WHERE workspace_id = $1::text::uuid", [ctx.ws.id]).rows == [[0]]
      # The request the old key's sync would have cleared is still pending, for the new key.
      assert %Aveline.Skills.Request{} = Store.pending(ctx.ws.scope)
      assert {:ok, sync, _plan} = Store.sync(ctx.ws.scope, fresh.id, command([skill("pdf", "x")]), DateTime.utc_now())
      assert sync.agent.id == fresh.id
    end)
  end
end
