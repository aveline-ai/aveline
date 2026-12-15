defmodule AvelineWeb.DocsMoveRaceTest do
  @moduledoc """
  A doc moved on a board while somebody else writes it (docs/api.md,
  "Moving a doc"), on REAL connections: the sandbox's one connection
  never waits on a lock, so each side runs unboxed on its own
  (`Ecto.Adapters.SQL.Sandbox.unboxed_run/2`); the rows are committed and
  removed after. The first side holds its write open; the test lets it go
  only once Postgres says the second waits on the doc's lock.
  """
  use ExUnit.Case, async: false

  alias Aveline.Docs
  alias Aveline.Repo
  alias Ecto.Adapters.SQL.Sandbox

  @moduletag timeout: 60_000

  defp unboxed(fun), do: Sandbox.unboxed_run(Repo, fun)

  setup do
    made =
      unboxed(fn ->
        owner = AvelineWeb.ChatCase.account("mover")
        ws = AvelineWeb.ChatCase.workspace(owner, "moving")
        who = {:person, owner.id, :owner}

        for tag <- ~w(stage:todo stage:doing stage:done ops) do
          {:ok, _} = Docs.create_tag_json(ws.scope, who, %{"slug" => tag, "description" => "d"})
        end

        {:ok, _} =
          Docs.create_json(ws.scope, who, %{
            "title" => "Ticket",
            "body" => "Old words.",
            "tags" => ["stage:todo", "ops"],
            "why" => "w"
          })

        %{owner: owner, ws: ws, who: who}
      end)

    on_exit(fn ->
      unboxed(fn ->
        Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [made.ws.id])
        Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [made.owner.id])
      end)
    end)

    made
  end

  defp move(%{ws: ws, who: who}, from, to), do: Docs.move_json(ws.scope, who, "ticket", %{"from" => from, "to" => to})

  # `first` written and held open, `second` started and seen to wait, then
  # the first let go: what each answered, and the doc as it is after.
  defp race(made, first, second) do
    test = self()

    holder =
      Task.async(fn ->
        unboxed(fn ->
          Repo.transaction(fn ->
            result = first.()
            send(test, :held)

            receive do
              :release -> result
            end
          end)
        end)
      end)

    assert_receive :held, 10_000
    waiter = Task.async(fn -> unboxed(second) end)
    await_waiting()
    send(holder.pid, :release)
    {:ok, one} = Task.await(holder, 10_000)
    two = Task.await(waiter, 10_000)
    {one, two, unboxed(fn -> Docs.Store.current(made.ws.scope, "ticket") end)}
  end

  defp await_waiting(tries \\ 500) do
    [[n]] =
      unboxed(fn ->
        Repo.query!(
          "SELECT count(*) FROM pg_stat_activity WHERE datname = current_database() " <>
            "AND wait_event_type = 'Lock' AND query LIKE 'SELECT pg_advisory_xact_lock%'"
        ).rows
      end)

    cond do
      n > 0 ->
        :ok

      tries == 0 ->
        flunk("nothing waits on the doc's lock")

      true ->
        Process.sleep(10)
        await_waiting(tries - 1)
    end
  end

  test "two moves at once: the second sees the first and is refused, never written over it", made do
    {one, two, doc} =
      race(made, fn -> move(made, "stage:todo", "stage:doing") end, fn -> move(made, "stage:todo", "stage:done") end)

    assert {:ok, _} = one
    assert {:error, {:conflict, {:moved, "stage", "stage:doing"}}} = two
    assert %{tags: ["stage:doing", "ops"], version: 2} = doc
  end

  test "a body being saved as the card is moved: both are kept", made do
    edit = fn ->
      Docs.save_json(made.ws.scope, made.who, "ticket", %{"base" => 1, "body" => "New words.", "why" => "w"})
    end

    {one, two, doc} = race(made, edit, fn -> move(made, "stage:todo", "stage:doing") end)
    assert {:ok, _} = one
    assert {:ok, _} = two
    assert %{tags: ["stage:doing", "ops"], version: 3, body: "New words."} = doc
  end

  test "tags changed meanwhile outside the scope are kept by a move", made do
    edit = fn ->
      Docs.save_json(made.ws.scope, made.who, "ticket", %{"base" => 1, "tags" => ["stage:todo"], "why" => "w"})
    end

    {_one, two, doc} = race(made, edit, fn -> move(made, "stage:todo", "stage:done") end)
    assert {:ok, _} = two
    assert %{tags: ["stage:done"], version: 3} = doc
  end
end
