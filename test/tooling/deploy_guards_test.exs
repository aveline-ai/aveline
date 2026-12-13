defmodule Aveline.Tooling.DeployGuardsTest do
  @moduledoc """
  `bin/deploy`'s guards: what it refuses before anything reaches Fly (no
  app, the v1 app, a dirty checkout, a gatekeeper unlike the trunk's, an
  --expect that is not the tip, any other argument), and that a dry run
  passes them and does nothing. A fake `fly` on PATH notes every call (a
  scratch world: `Aveline.ToolingScratch`); the deploy itself is
  deploy_test.exs.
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

  defp deploy(ctx, args, env \\ []) do
    S.run(ctx.s, "bin/deploy", args, [{"FLY_MACHINES", ctx.machines}, {"DEPLOY_TRIES", "1"} | env])
  end

  defp fly_deploys(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "fly deploy"))
  defp checks(s), do: Enum.filter(S.calls(s), &String.starts_with?(&1, "check "))

  describe "refusals before anything reaches Fly" do
    test "no app named: refused, and there is no default", ctx do
      {out, 1} = deploy(ctx, ["--dry-run"])
      assert out =~ "refusing to deploy: no app named"
      assert out =~ "there is no default"
      assert S.calls(ctx.s) == []
    end

    test "the app `aveline` is the v1 instance, refused by name", ctx do
      for args <- [[], ["--dry-run"]] do
        {out, 1} = deploy(ctx, args, [{"AVELINE_FLY_APP", "aveline"}])
        assert out =~ "the app 'aveline' is the v1 instance; v2 never deploys there"
      end

      S.write!(ctx.s, ".aveline-deploy", "AVELINE_FLY_APP=aveline\n")
      {out, 1} = deploy(ctx, [])
      assert out =~ "is the v1 instance"
      assert fly_deploys(ctx.s) == []
      assert checks(ctx.s) == []
    end

    test "an app name Fly would not have is refused", ctx do
      {out, 1} = deploy(ctx, ["--dry-run"], [{"AVELINE_FLY_APP", "Some App;rm"}])
      assert out =~ "is not a Fly app name"
    end

    test "the app is read from the untracked .aveline-deploy", ctx do
      S.write!(ctx.s, ".aveline-deploy", "# mine\nAVELINE_FLY_APP=my-v2  # the comment is not the name\n")
      S.fly_toml!(ctx.s, "my-v2")
      {out, 0} = deploy(ctx, ["--dry-run"])
      assert out =~ "app:      my-v2"
    end

    test "a tracked .aveline-deploy is refused: the repo names nobody's instance", ctx do
      S.write!(ctx.s, ".gitignore", "")
      S.write!(ctx.s, ".aveline-deploy", "AVELINE_FLY_APP=my-v2\n")
      S.commit!(ctx.s, "track it")
      {out, 1} = deploy(ctx, ["--dry-run"])
      assert out =~ ".aveline-deploy is tracked by git"
    end

    test "no fly.toml: refused, naming the fix", ctx do
      File.rm!(Path.join(ctx.s.checkout, "fly.toml"))

      for args <- [[], ["--dry-run"]] do
        {out, 1} = deploy(ctx, args, @app)
        assert out =~ "refusing to deploy: no fly.toml"
        assert out =~ "cp fly.toml.example fly.toml and set app = 'aveline-v2-test' in it"
      end

      assert S.calls(ctx.s) == []
    end

    test "a fly.toml that names another app is refused", ctx do
      S.fly_toml!(ctx.s, "someone-else")
      {out, 1} = deploy(ctx, [], @app)
      assert out =~ "fly.toml: its app is 'someone-else', not 'aveline-v2-test'"
      assert S.calls(ctx.s) == []
    end

    test "a fly.toml that changes what is built is refused: any key under [build]", ctx do
      for {edit, key} <- [
            {&String.replace(&1, "[build]\n", "[build]\n  image = 'registry.fly.io/other:latest'\n"), "build.image"},
            {&String.replace(&1, "[build]\n", "[ \"build\" ]  # quoted\n  dockerfile = 'Other.Dockerfile'\n"),
             "build.dockerfile"},
            {&String.replace(&1, "[build]\n", "[build]\n  build-target = 'debug'\n"), "build.build-target"},
            {&(&1 <> "\n[build.args]\n  MIX_ENV = 'dev'\n"), "build.args.MIX_ENV"},
            {&String.replace(&1, "primary_region", "build.image = 'x'\nprimary_region"), "build.image"}
          ] do
        S.fly_toml!(ctx.s, "aveline-v2-test", edit)
        {out, 1} = deploy(ctx, ["--dry-run"], @app)
        assert out =~ "fly.toml: it sets #{key}: nothing in fly.toml may change what is built", out
      end

      assert S.calls(ctx.s) == []
    end

    test "a fly.toml with a multi-line string, a line it cannot read, or tracked by git is refused", ctx do
      S.fly_toml!(ctx.s, "aveline-v2-test", &(&1 <> "\n[env]\n  X = '''\n[env]\n'''\n"))
      {out, 1} = deploy(ctx, ["--dry-run"], @app)
      assert out =~ "holds a multi-line string"

      S.fly_toml!(ctx.s, "aveline-v2-test", &(&1 <> "\nnot toml\n"))
      {out, 1} = deploy(ctx, ["--dry-run"], @app)
      assert out =~ "is not a table, a key = value or a comment"

      S.fly_toml!(ctx.s, "aveline-v2-test")
      S.write!(ctx.s, ".gitignore", ".aveline-deploy\n")
      S.commit!(ctx.s, "track it")
      {out, 1} = deploy(ctx, ["--dry-run"], @app)
      assert out =~ "fly.toml is tracked by git"
      assert S.calls(ctx.s) == []
    end

    test "a dirty checkout is refused", ctx do
      S.write!(ctx.s, "README.md", "changed\n")
      {out, 1} = deploy(ctx, ["--dry-run"], @app)
      assert out =~ "your checkout has uncommitted changes"
      assert fly_deploys(ctx.s) == []
    end

    test "a bin/deploy that differs from the trunk's is refused", ctx do
      S.write!(ctx.s, "bin/lib/trunk", File.read!(Path.join(ctx.s.checkout, "bin/lib/trunk")) <> "# local\n")
      S.commit!(ctx.s, "a local gatekeeper")
      {out, 1} = deploy(ctx, ["--dry-run"], @app)
      assert out =~ "differ from origin/v2's"
    end

    test "--expect that is not the trunk's tip is refused before the gate", ctx do
      other = String.duplicate("a", 40)
      {out, 1} = deploy(ctx, ["--expect", other], @app)
      assert out =~ "origin/v2 is at #{S.head(ctx.s)}, not #{other}"
      assert checks(ctx.s) == []
      assert fly_deploys(ctx.s) == []
    end

    test "arguments other than --expect SHA and --dry-run exit 2, and nothing is asked", ctx do
      for {args, says} <- [
            {["--expect"], "--expect needs a commit"},
            {["--expect", "abc"], "full 40-character lowercase commit sha"},
            {["--expect=" <> String.duplicate("A", 40)], "full 40-character lowercase commit sha"},
            {["--expect", String.duplicate("a", 40), "--expect", String.duplicate("b", 40)], "--expect is given once"},
            {["--image", "x"], "unknown argument '--image'"},
            {["--app", "other"], "unknown argument '--app'"},
            {["now"], "unknown argument 'now'"}
          ] do
        {out, 2} = deploy(ctx, args, @app)
        assert out =~ says, "#{inspect(args)}: #{out}"
      end

      assert S.calls(ctx.s) == []
    end
  end

  test "a fly.toml that differs from the example otherwise is the operator's: listed, not refused", ctx do
    S.fly_toml!(ctx.s, "aveline-v2-test", fn toml ->
      toml
      |> String.replace("memory = '1gb'", "memory = \"2gb\"  # bigger")
      |> String.replace("primary_region = 'sjc'", "primary_region = \"sjc\"")
      |> String.replace("  SIGNUP = 'closed'\n", "")
      |> Kernel.<>("\n[[mounts]]\n  source = 'data'\n  destination = '/data'\n")
    end)

    {out, 0} = deploy(ctx, ["--dry-run"], @app)

    assert out =~
             "differs from the commit's fly.toml.example in env.SIGNUP (not in yours), " <>
               "mounts[1].destination (yours only), mounts[1].source (yours only), vm[1].memory (changed) " <>
               "(your config: listed, not refused)"

    refute out =~ "2gb"
  end

  test "--help says what it guarantees and exits 0", ctx do
    {out, 0} = deploy(ctx, ["--help"])
    assert out =~ "It refuses, before anything reaches Fly"
  end

  test "a dry run passes the guards, says what it would do, and does none of it", ctx do
    tip = S.head(ctx.s)
    {out, 0} = deploy(ctx, ["--dry-run", "--expect", tip], @app)
    assert out =~ "dry run: every guard passed"
    assert out =~ "commit:   #{tip} (origin/v2)"
    assert out =~ "gate:     the full gate: bin/gate --commit #{tip}"
    assert out =~ "promote:  none"
    deploy_dir = Path.join(ctx.s.root, "aveline-deploy")
    config = Path.join(ctx.s.checkout, "fly.toml")
    assert out =~ "config:   #{config}: the commit's fly.toml.example but for the app name"

    assert out =~
             "deploy:   fly deploy #{deploy_dir} --config #{config} --dockerfile #{deploy_dir}/Dockerfile " <>
               "--app aveline-v2-test --ha=false --remote-only --image-label git-#{tip}"

    assert S.calls(ctx.s) == []
    refute File.exists?(Path.join(ctx.s.root, "aveline-deploy"))
    refute File.exists?(Path.join(ctx.s.root, "aveline-gate"))
  end
end
