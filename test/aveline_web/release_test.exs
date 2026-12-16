defmodule AvelineWeb.ReleaseTest do
  @moduledoc """
  The operator's tasks (docs/deploy.md, "Operator tasks"): every one a dry
  run unless `write: true`, each printing what it did; the last-owner rule
  held for an operator too.
  """
  use AvelineWeb.ChatCase, async: false

  import ExUnit.CaptureIO

  alias Aveline.Release
  alias Aveline.Repo

  defp quietly(fun) do
    {result, output} = with_io(fun)
    {result, output}
  end

  defp count(table), do: Repo.query!("SELECT count(*) FROM #{table}", []).rows |> hd() |> hd()

  defp role(ws, user) do
    case Repo.query!(
           "SELECT role FROM memberships WHERE workspace_id = $1::text::uuid AND user_id = $2::text::uuid",
           [ws.id, user.id]
         ).rows do
      [[role]] -> role
      [] -> nil
    end
  end

  test "create_workspace: a dry run writes nothing; written, its owner owns it" do
    owner = account("boot")
    {:ok, out} = quietly(fn -> Release.create_workspace("acme", "Acme", owner.name) end)
    assert out =~ "dry run"
    assert count("workspaces") == 0

    {:ok, out} = quietly(fn -> Release.create_workspace("acme", "Acme", owner.name, write: true) end)
    assert out =~ "Made the workspace acme"
    assert Aveline.Agents.scope_of("acme")

    assert {{:error, :slug_taken}, _} =
             quietly(fn -> Release.create_workspace("acme", "Again", owner.name, write: true) end)

    assert {{:error, :no_such_account}, _} = quietly(fn -> Release.create_workspace("b", "B", "nobody") end)
  end

  test "mint_deployer: a dry run mints nothing; written, the key once" do
    ws = workspace(account("own"))
    {:ok, out} = quietly(fn -> Release.mint_deployer(ws.slug) end)
    refute out =~ "wsa_"
    assert count("agents") == 0

    {:ok, out} = quietly(fn -> Release.mint_deployer(ws.slug, write: true) end)
    [key] = Regex.run(~r/wsa_[A-Za-z0-9_-]{43}/, out)
    assert %{"agent" => %{"kind" => "deployer"}} = agent_get(ws, key, "/whoami") |> ok!()
    assert {{:error, :no_such_workspace}, _} = quietly(fn -> Release.mint_deployer("nowhere", write: true) end)
  end

  test "grant and revoke: dry runs change nothing; written, recorded; never the last owner" do
    owner = account("own")
    ws = workspace(owner)
    them = account("them")

    {:ok, out} = quietly(fn -> Release.grant(ws.slug, them.name, "member") end)
    assert out =~ "no role -> member"
    assert role(ws, them) == nil

    {:ok, _} = quietly(fn -> Release.grant(ws.slug, them.name, "member", write: true) end)
    assert role(ws, them) == "member"
    {:ok, out} = quietly(fn -> Release.grant(ws.slug, them.name, "owner", write: true) end)
    assert out =~ "member -> owner (promote)"

    {:ok, _} = quietly(fn -> Release.revoke(ws.slug, owner.name, write: true) end)
    assert role(ws, owner) == nil
    assert {{:error, :last_owner}, out} = quietly(fn -> Release.revoke(ws.slug, them.name, write: true) end)
    assert out =~ "last owner"
    assert role(ws, them) == "owner"

    assert {{:error, :bad_role}, _} = quietly(fn -> Release.grant(ws.slug, them.name, "admin", write: true) end)
    assert {{:error, :no_such_member}, _} = quietly(fn -> Release.revoke(ws.slug, owner.name, write: true) end)

    kinds = Repo.query!("SELECT kind, actor_id FROM membership_events ORDER BY inserted_at", []).rows
    assert Enum.map(kinds, &hd/1) == ["joined", "promoted", "removed"]
    assert Enum.all?(kinds, fn [_, actor] -> actor == nil end)
  end

  test "grant and revoke: every open page is told who is here changed, once it has" do
    owner = account("own")
    ws = workspace(owner)
    them = account("them")
    AvelineWeb.Endpoint.subscribe("w:" <> ws.id <> ":lobby")

    for {task, opts, told?} <- [
          {&Release.grant(ws.slug, them.name, "member", &1), [], false},
          {&Release.grant(ws.slug, them.name, "member", &1), [write: true], true},
          {&Release.grant(ws.slug, them.name, "member", &1), [write: true], false},
          {&Release.revoke(ws.slug, them.name, &1), [write: true], true}
        ] do
      {:ok, _} = quietly(fn -> task.(opts) end)

      if told?,
        do: assert_received(%{event: "activity", payload: %{"kind" => "members", "thread_id" => 0}}),
        else: refute_received(%{event: "activity"})
    end
  end

  test "doctor names what it finds, writes nothing" do
    {result, out} = quietly(fn -> Release.doctor() end)
    assert out =~ "doctor:"
    assert result == :ok or match?({:problems, [_ | _]}, result)
  end

  test "every task's mix twin exists, and says --write" do
    for task <- ~w(sign_in_link mint_deployer create_workspace grant revoke doctor) do
      module = Mix.Task.get("aveline." <> task)
      assert module, task
      doc = Mix.Task.moduledoc(module)
      assert task == "doctor" or doc =~ "--write", task
    end
  end
end
