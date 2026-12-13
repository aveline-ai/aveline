defmodule Aveline.Tooling.DeployTest do
  @moduledoc """
  `bin/deploy` end to end against a fake `fly` and `curl` on PATH, with the
  real bin/gate in front of a fake bin/check (a scratch world:
  `Aveline.ToolingScratch`): the tip gated once per tree, shipped from a
  clean worktree, and verified (one started machine, on the new image,
  checks passing, the home page answering 200). Its guards are
  deploy_guards_test.exs.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  alias Aveline.ToolingScratch, as: S

  @app [{"AVELINE_FLY_APP", "aveline-v2-test"}]

  setup do
    s = S.new!()
    S.fly_toml!(s, "aveline-v2-test")
    machines = Path.join(s.root, "machines.json")
    %{s: s, machines: machines}
  end

  defp machines!(ctx, list) do
    json =
      Enum.map(list, fn {id, state, tag, checks} ->
        %{
          id: id,
          state: state,
          image_ref: %{registry: "registry.fly.io", repository: "aveline-v2-test", tag: tag},
          checks: Enum.map(checks, &%{name: "http", status: &1})
        }
      end)

    File.write!(ctx.machines, Jason.encode!(json))
  end

  defp deploy(ctx, args, env) do
    S.run(ctx.s, "bin/deploy", args, [{"FLY_MACHINES", ctx.machines}, {"DEPLOY_TRIES", "1"} | env])
  end

  defp fly_deploys(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "fly deploy"))
  defp checks(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "check "))

  test "a deploy gates the tip, ships it from a clean worktree, and verifies one machine on it", ctx do
    tip = S.head(ctx.s)
    machines!(ctx, [{"m1", "started", "git-#{tip}", ["passing"]}])
    {out, 0} = deploy(ctx, ["--expect", tip], @app)

    assert ["check --browser PORT=4788 DB=aveline_gate TEST_DB=aveline_gate_test FRESH=1"] = checks(ctx.s)

    # The pristine worktree is the build context and its Dockerfile the
    # one built; the operator's fly.toml is only the config.
    deploy_dir = Path.join(ctx.s.root, "aveline-deploy")
    config = Path.join(ctx.s.checkout, "fly.toml")

    assert fly_deploys(ctx.s) == [
             "fly deploy #{deploy_dir} --config #{config} --dockerfile #{deploy_dir}/Dockerfile " <>
               "--app aveline-v2-test --ha=false --remote-only --image-label git-#{tip} (in aveline-deploy)"
           ]

    assert "curl -s -o /dev/null -w %{http_code} --max-time 10 https://aveline-v2-test.fly.dev/" in S.calls(ctx.s)
    assert out =~ "aveline-v2-test runs #{String.slice(tip, 0, 12)}"
    assert out =~ "fly.toml: the commit's fly.toml.example but for the app name"
    assert S.git!(deploy_dir, ["rev-parse", "HEAD"]) |> String.trim() == tip

    # The same tree again: the gate is not run twice.
    {_, 0} = deploy(ctx, [], @app)
    assert length(checks(ctx.s)) == 1
    assert length(fly_deploys(ctx.s)) == 2
  end

  test "a .dockerignore at the commit is named as the ignore file, from the worktree", ctx do
    S.write!(ctx.s, ".dockerignore", "_build\n")
    tip = S.commit!(ctx.s, "a .dockerignore")
    S.git!(ctx.s.checkout, ["push", "-q", "origin", "v2"])
    S.pass!(ctx.s)
    machines!(ctx, [{"m1", "started", "git-#{tip}", ["passing"]}])
    {_, 0} = deploy(ctx, [], @app)
    deploy_dir = Path.join(ctx.s.root, "aveline-deploy")
    assert [call] = fly_deploys(ctx.s)
    assert call =~ "--dockerfile #{deploy_dir}/Dockerfile --ignorefile #{deploy_dir}/.dockerignore --app"
  end

  test "a fly.toml changed during the gate ships nothing", ctx do
    machines!(ctx, [{"m1", "started", "git-x", []}])
    # The fake check (the gate) appends a line to it while it runs.
    touch = {"FAKE_CHECK_TOUCH", Path.join(ctx.s.checkout, "fly.toml")}
    {out, 1} = deploy(ctx, [], [touch | @app])
    assert out =~ "fly.toml changed after it was checked"
    assert fly_deploys(ctx.s) == []
  end

  test "a red gate ships nothing", ctx do
    machines!(ctx, [{"m1", "started", "git-x", []}])
    {out, 1} = deploy(ctx, [], [{"FAKE_CHECK_EXIT", "1"} | @app])
    assert out =~ "did not pass the full gate"
    assert fly_deploys(ctx.s) == []
  end

  describe "verification after the rollout" do
    for {name, machines, code} <- [
          {"the old image still runs", [{"m1", "started", "git-old", []}], "200"},
          {"two machines are started", [{"m1", "started", "NEW", []}, {"m2", "started", "git-old", []}], "200"},
          {"the new machine is not started", [{"m1", "stopped", "NEW", []}], "200"},
          {"its checks are failing", [{"m1", "started", "NEW", ["critical"]}], "200"},
          {"the home page does not answer 200", [{"m1", "started", "NEW", ["passing"]}], "503"}
        ] do
      test "#{name}: deployed, not verified, exit 1", ctx do
        tip = S.head(ctx.s)
        S.pass!(ctx.s)

        machines!(
          ctx,
          Enum.map(unquote(Macro.escape(machines)), fn {id, st, tag, c} ->
            {id, st, if(tag == "NEW", do: "git-#{tip}", else: tag), c}
          end)
        )

        {out, 1} = deploy(ctx, [], [{"CURL_CODE", unquote(code)} | @app])
        assert out =~ "deployed, but not verified"
        assert length(fly_deploys(ctx.s)) == 1
      end
    end
  end

  test "AVELINE_HEALTH_URL names the page verified", ctx do
    tip = S.head(ctx.s)
    S.pass!(ctx.s)
    machines!(ctx, [{"m1", "started", "git-#{tip}", []}])
    {_, 0} = deploy(ctx, [], [{"AVELINE_HEALTH_URL", "https://v2.example.com/"} | @app])
    assert Enum.any?(S.calls(ctx.s), &(&1 =~ "https://v2.example.com/"))
  end
end
