defmodule Aveline.Tooling.SmokeGuardTest do
  @moduledoc """
  The smokes' guard (playwright/lib/guard.js) and bin/check's own copy of
  it: a smoke runs only on a port of the smokes' (4786-4789, or another
  with AVELINE_SMOKE_PORT_OK=1), never on 4780 (the owner's), and only on a
  fresh lane database (`<base>_l<N>`, made by bin/smoke-dbs), never the
  owner's. Every case is one environment, asked of the guard through node.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  @root Path.expand("../..", __DIR__)
  @guard Path.join(@root, "playwright/lib/guard.js")

  @ok_db "aveline_v2t_l1"

  # {environment, nil when allowed | what the refusal says}
  @cases [
    {%{"PORT" => "4786", "AVELINE_DEV_DATABASE" => @ok_db}, nil},
    {%{"PORT" => "4789", "AVELINE_DEV_DATABASE" => "x_l12"}, nil},
    {%{"PORT" => "5123", "AVELINE_DEV_DATABASE" => @ok_db, "AVELINE_SMOKE_PORT_OK" => "1"}, nil},
    {%{"AVELINE_DEV_DATABASE" => @ok_db}, "PORT is unset, which means 4780"},
    {%{"PORT" => "4780", "AVELINE_DEV_DATABASE" => @ok_db}, "PORT is 4780, the owner's own server"},
    {%{"PORT" => "4780", "AVELINE_DEV_DATABASE" => @ok_db, "AVELINE_SMOKE_PORT_OK" => "1"},
     "PORT is 4780, the owner's own server"},
    {%{"PORT" => "4785", "AVELINE_DEV_DATABASE" => @ok_db}, "outside the smokes' ports"},
    {%{"PORT" => "4790", "AVELINE_DEV_DATABASE" => @ok_db}, "outside the smokes' ports"},
    {%{"PORT" => "47a6", "AVELINE_DEV_DATABASE" => @ok_db}, "PORT is not a port"},
    {%{"PORT" => "4786"}, "AVELINE_DEV_DATABASE is unset"},
    {%{"PORT" => "4786", "AVELINE_DEV_DATABASE" => "aveline_v2_dev"}, "the owner's own"},
    {%{"PORT" => "4786", "AVELINE_DEV_DATABASE" => "aveline_dev"}, "the owner's own"},
    {%{"PORT" => "4786", "AVELINE_DEV_DATABASE" => "aveline_v2t"}, "not a fresh lane database"},
    {%{"PORT" => "4786", "AVELINE_DEV_DATABASE" => "aveline_v2t_tmpl"}, "not a fresh lane database"}
  ]

  test "the guard allows and refuses exactly these environments" do
    for {env, refusal} <- @cases do
      script =
        ~s|const { refusal } = require(#{Jason.encode!(@guard)}); console.log(JSON.stringify(refusal(#{Jason.encode!(env)})))|

      {out, 0} = System.cmd("node", ["-e", script], env: [{"AVELINE_GUARD_TEST", "1"}])

      case {refusal, Jason.decode!(out)} do
        {nil, got} -> assert got == nil, "#{inspect(env)} should run, was refused: #{got}"
        {says, got} -> assert is_binary(got) and got =~ says, "#{inspect(env)}: wanted #{says}, got #{inspect(got)}"
      end
    end
  end

  test "a smoke without its own port and database stops before any page" do
    {out, 1} =
      System.cmd("node", [Path.join(@root, "playwright/test-signin/test.js")],
        env: [{"PORT", "4780"}, {"AVELINE_DEV_DATABASE", nil}],
        stderr_to_stdout: true
      )

    assert out =~ "refusing to run a smoke: PORT is 4780"
  end

  test "bin/check refuses --browser and --smokes off the smokes' footing, before any suite" do
    for {env, says} <- [
          {[{"PORT", nil}, {"AVELINE_DEV_DATABASE", "aveline_v2t"}], "PORT is unset"},
          {[{"PORT", "4780"}, {"AVELINE_DEV_DATABASE", "aveline_v2t"}], "PORT 4780 is the owner's"},
          {[{"PORT", "4700"}, {"AVELINE_DEV_DATABASE", "aveline_v2t"}], "outside the smokes' ports"},
          {[{"PORT", "4786"}, {"AVELINE_DEV_DATABASE", nil}], "AVELINE_DEV_DATABASE is unset"},
          {[{"PORT", "4786"}, {"AVELINE_DEV_DATABASE", "aveline_v2_dev"}], "the owner's own"}
        ],
        mode <- ["--browser", "--smokes"] do
      # AVELINE_SMOKE_PORT_OK from the caller's own run (a port of theirs
      # on purpose) would let "4700" through and run every suite inside.
      env = [{"AVELINE_SMOKE_PORT_OK", nil} | env]
      {out, 2} = System.cmd(Path.join(@root, "bin/check"), [mode], env: env, stderr_to_stdout: true)
      assert out =~ says
      refute out =~ "=="
    end
  end
end
