defmodule Aveline.Tooling.SmokeDbsTest do
  @moduledoc """
  `bin/smoke-dbs`, the smokes' databases: fresh every run. A row a smoke
  left in a lane, or in the template, is gone after the next run; a lane is
  a copy of a template migrated from empty; the base database is never
  touched; the owner's databases are refused as a base.

  The migration is a stand-in (`SMOKE_DBS_MIGRATE`, one psql statement), so
  this runs no mix inside mix; Postgres is the real one. The databases are
  named after this suite's own (AVELINE_TEST_DATABASE) and dropped after.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  @script Path.expand("../../bin/smoke-dbs", __DIR__)

  setup do
    test_db = Aveline.Repo.config()[:database]
    base = "#{test_db}_sdb#{System.unique_integer([:positive])}"
    names = [base, "#{base}_tmpl", "#{base}_l1", "#{base}_l2"]
    on_exit(fn -> Enum.each(names, &drop/1) end)
    %{base: base}
  end

  test "a lane's leftovers and the template's are gone; the base is left alone", %{base: base} do
    psql("postgres", ~s(CREATE DATABASE "#{base}"))
    psql(base, "CREATE TABLE keep (n int)")
    psql("postgres", ~s(CREATE DATABASE "#{base}_l1"))
    psql(base <> "_l1", "CREATE TABLE stale (n int)")
    psql("postgres", ~s(CREATE DATABASE "#{base}_tmpl"))
    psql(base <> "_tmpl", "CREATE TABLE stale (n int)")

    assert {out, 0} = run([base, "2"])
    assert out =~ "fresh: #{base}_tmpl migrated from empty"

    for lane <- ["#{base}_l1", "#{base}_l2"] do
      assert scalar(lane, "SELECT count(*) FROM migrated") == "1"
      assert scalar(lane, "SELECT to_regclass('stale') IS NULL") == "t"
    end

    assert scalar(base, "SELECT to_regclass('keep') IS NOT NULL") == "t"
    assert scalar(base, "SELECT to_regclass('migrated') IS NULL") == "t"

    # A smoke's row, then the next run: gone, not accumulated.
    psql(base <> "_l1", "INSERT INTO migrated VALUES (2)")
    assert {_, 0} = run([base])
    assert scalar(base <> "_l1", "SELECT count(*) FROM migrated") == "1"
  end

  test "one lane by default, a copy, never the base itself", %{base: base} do
    assert {_, 0} = run([base])
    assert scalar(base <> "_l1", "SELECT count(*) FROM migrated") == "1"
    assert scalar("postgres", "SELECT count(*) FROM pg_database WHERE datname = '#{base}'") == "0"
    assert scalar("postgres", "SELECT count(*) FROM pg_database WHERE datname = '#{base}_l2'") == "0"
  end

  test "a lane that will not drop stops the run; it is never migrated in place", %{base: base} do
    # Postgres will not drop a template database, FORCE or no FORCE.
    psql("postgres", ~s(CREATE DATABASE "#{base}_l1"))
    psql(base <> "_l1", "CREATE TABLE stale (n int)")
    psql("postgres", ~s(ALTER DATABASE "#{base}_l1" IS_TEMPLATE true))

    try do
      assert {out, status} = run([base])
      assert status != 0
      assert out =~ "could not drop #{base}_l1, so it cannot be made fresh"
      assert scalar(base <> "_l1", "SELECT to_regclass('migrated') IS NULL") == "t"
    after
      psql("postgres", ~s(ALTER DATABASE "#{base}_l1" IS_TEMPLATE false))
    end
  end

  for {args, says} <- [
        {["aveline_v2_dev"], "someone's own database"},
        {["aveline_dev"], "someone's own database"},
        {["Bad-Name"], "lowercase letters"},
        {["aveline_x", "0"], "LANES must be a positive integer"},
        {["aveline_x", "two"], "LANES must be a positive integer"}
      ] do
    test "#{inspect(args)} is refused" do
      assert {out, 2} = run(unquote(args))
      assert out =~ unquote(says)
    end
  end

  defp run(args) do
    System.cmd(@script, args,
      env: [
        {"SMOKE_DBS_MIGRATE",
         ~s|psql -d "$AVELINE_DEV_DATABASE" -qc 'CREATE TABLE migrated (n int); INSERT INTO migrated VALUES (1)'|}
      ],
      stderr_to_stdout: true
    )
  end

  defp psql(db, sql) do
    {out, status} = System.cmd("psql", ["-d", db, "-v", "ON_ERROR_STOP=1", "-qc", sql], stderr_to_stdout: true)
    if status != 0, do: flunk("psql #{db}: #{sql}\n#{out}")
    out
  end

  defp scalar(db, sql) do
    {out, 0} = System.cmd("psql", ["-d", db, "-tAc", sql], stderr_to_stdout: true)
    String.trim(out)
  end

  defp drop(db) do
    System.cmd("psql", ["-d", "postgres", "-qc", ~s|DROP DATABASE IF EXISTS "#{db}" WITH (FORCE)|],
      stderr_to_stdout: true
    )
  end
end
