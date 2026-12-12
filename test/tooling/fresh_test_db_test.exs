defmodule Aveline.Tooling.FreshTestDbTest do
  @moduledoc """
  `bin/fresh-test-db`: the test database is built from the migration as it
  is now. One built from another version of the one migration (its stamp,
  a comment on the database, differs or is missing) is dropped and built
  again, and says so; a current one is reused, rows and all; `--always`
  rebuilds whatever it was. A dev database is never dropped (refused by
  name) and only read: a line says to reset it when its tables differ.

  The build is a stand-in (`FRESH_DB_MIGRATE`, psql), so this runs no mix
  inside mix. The databases are named after this suite's own and dropped
  after.
  """
  use ExUnit.Case, async: true

  # The scripts' own tests: bin/check runs them when bin/, playwright/ or
  # these tests change, and always under --all and --browser.
  @moduletag :tooling

  @script Path.expand("../../bin/fresh-test-db", __DIR__)
  @migrations Path.expand("../../priv/repo/migrations", __DIR__)

  setup do
    base = "#{Aveline.Repo.config()[:database]}_ftdb#{System.unique_integer([:positive])}"
    names = [base, base <> "_dev"]
    on_exit(fn -> Enum.each(names, &drop/1) end)
    %{db: base, dev: base <> "_dev"}
  end

  defp current do
    {out, 0} = System.cmd("bash", ["-c", "cd #{@migrations} && { ls; cat -- *; } | shasum | cut -c1-40"])
    "aveline-migrations:" <> String.trim(out)
  end

  defp run(ctx, args \\ [], env \\ []) do
    System.cmd(@script, args,
      env:
        [
          {"AVELINE_TEST_DATABASE", ctx.db},
          {"AVELINE_DEV_DATABASE", ctx.dev},
          {"MIX_TEST_PARTITION", nil},
          {"FRESH_DB_MIGRATE",
           ~s|psql -d postgres -qc "CREATE DATABASE \\"$AVELINE_TEST_DATABASE\\"" && psql -d "$AVELINE_TEST_DATABASE" -qc 'CREATE TABLE built (n int)'|}
        ] ++ env,
      stderr_to_stdout: true
    )
  end

  test "a database built from another migration is dropped and built again, and says so", ctx do
    psql("postgres", ~s(CREATE DATABASE "#{ctx.db}"))
    psql(ctx.db, "CREATE TABLE stale (n int)")
    psql("postgres", ~s(COMMENT ON DATABASE "#{ctx.db}" IS 'aveline-migrations:0000'))

    {out, 0} = run(ctx)
    assert out =~ "test database #{ctx.db} was built from another version of the migration: dropped, built again"
    assert scalar(ctx.db, "SELECT to_regclass('stale') IS NULL") == "t"
    assert scalar(ctx.db, "SELECT to_regclass('built') IS NOT NULL") == "t"
    assert stamp(ctx.db) == current()
  end

  test "one with no stamp (built by hand, or before stamps) is stale too", ctx do
    psql("postgres", ~s(CREATE DATABASE "#{ctx.db}"))
    {out, 0} = run(ctx)
    assert out =~ "dropped, built again"
    assert stamp(ctx.db) == current()
  end

  test "a current database is reused, rows and all; --always rebuilds it", ctx do
    {_, 0} = run(ctx)
    psql(ctx.db, "INSERT INTO built VALUES (1)")
    {out, 0} = run(ctx)
    refute out =~ "built again"
    assert scalar(ctx.db, "SELECT count(*) FROM built") == "1"

    {_, 0} = run(ctx, ["--always"])
    assert scalar(ctx.db, "SELECT count(*) FROM built") == "0"
    assert stamp(ctx.db) == current()
  end

  test "a dev database is never dropped: refused by name, before anything", ctx do
    for env <- [
          [{"AVELINE_TEST_DATABASE", "aveline_v2_dev"}],
          [{"AVELINE_TEST_DATABASE", "aveline_dev"}],
          [{"AVELINE_TEST_DATABASE", "aveline_v2"}, {"MIX_TEST_PARTITION", "_dev"}]
        ],
        args <- [[], ["--always"]] do
      {out, 2} = run(ctx, args, env)
      assert out =~ "is a dev database; no script drops it"
    end
  end

  test "a dev database whose tables differ gets one line to reset it, and is left as it was", ctx do
    psql("postgres", ~s(CREATE DATABASE "#{ctx.dev}"))
    psql(ctx.dev, "CREATE TABLE old (n int); INSERT INTO old VALUES (7)")
    {out, 0} = run(ctx)
    assert out =~ "your dev database #{ctx.dev} was built from another version of the migration: run"
    assert out =~ "mix ecto.reset"
    assert scalar(ctx.dev, "SELECT count(*) FROM old") == "1"

    psql(ctx.dev, "DROP TABLE old; CREATE TABLE built (n int)")
    {out, 0} = run(ctx)
    refute out =~ "your dev database"
  end

  defp stamp(db),
    do: scalar("postgres", "SELECT shobj_description(oid, 'pg_database') FROM pg_database WHERE datname = '#{db}'")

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
