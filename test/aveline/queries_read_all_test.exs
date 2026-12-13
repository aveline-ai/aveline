defmodule Aveline.QueriesReadAllTest do
  @moduledoc """
  QUERY_READ_ALL_HOSTS and QUERY_OWN_SERVER end to end (docs/queries.md,
  "Managed Postgres whose read-only logins read everything"): a real
  login in the suite's queries database (`Aveline.QueryDB`) that is a
  member of `pg_read_all_data` only (what Fly Managed Postgres's reader
  logins are), run through `Aveline.Queries.Runner` as a saved query is.
  Refused when its server is not listed; runs, reading a table it was
  never granted, when 127.0.0.1 is listed (QUERY_CONNECTION_ALLOW allows
  loopback, as `test_helper.exs` arranges); refused though listed when it
  is also in `pg_signal_backend`. And the instance's own database stays
  refused with the own server listed as a read-all host, with
  QUERY_OWN_SERVER unset or set.
  """
  use ExUnit.Case, async: false

  @moduletag :pg_query_role
  @moduletag :pg_superuser

  alias Aveline.QueryDB
  alias Aveline.Queries.{AddressRules, Guard, Refusal, Runner, Runs}

  defp r(sql), do: Postgrex.query!(QueryDB.admin(), sql, [])

  setup_all do
    login = QueryDB.helper_role("readall")
    r("DROP TABLE IF EXISTS ws_read_all_probe")
    # Never granted to anyone: only pg_read_all_data reads it.
    r("CREATE TABLE ws_read_all_probe (word text)")
    r("INSERT INTO ws_read_all_probe VALUES ('hidden')")
    r(~s|DROP ROLE IF EXISTS "#{login}"|)
    r("CREATE ROLE #{login} LOGIN PASSWORD '#{login}' NOSUPERUSER NOCREATEDB NOCREATEROLE")
    r(~s|GRANT CONNECT ON DATABASE "#{QueryDB.database()}" TO #{login}|)
    r("GRANT pg_read_all_data TO #{login}")

    on_exit(fn ->
      r("DROP TABLE IF EXISTS ws_read_all_probe")
      r(~s|DROP OWNED BY "#{login}"|)
      r(~s|DROP ROLE IF EXISTS "#{login}"|)
    end)

    {:ok, login: login}
  end

  setup do
    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: true)
    previous = {Application.get_env(:aveline, :query_read_all_hosts), Application.get_env(:aveline, :query_own_server)}

    on_exit(fn ->
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
      Application.put_env(:aveline, :query_read_all_hosts, elem(previous, 0) || [])
      Application.put_env(:aveline, :query_own_server, elem(previous, 1) || :refuse)
    end)

    Runs.clear()
    Guard.forget()
    :ok
  end

  defp read_all!(text) do
    {:ok, list} = AddressRules.parse_allow(text)
    Application.put_env(:aveline, :query_read_all_hosts, list)
  end

  defp target(login) do
    %{QueryDB.target() | url: QueryDB.url(login), password: login}
  end

  defp run(sql, target) do
    tag = Base.encode16(:crypto.strong_rand_bytes(8), case: :lower)
    Task.async(fn -> Runner.run(target, {:test, make_ref()}, sql, tag) end) |> Task.await(20_000)
  end

  test "a login in pg_read_all_data alone, its server not listed: off, and told what the operator can do", %{
    login: login
  } do
    read_all!("")
    assert {:off, sentence} = run("SELECT word FROM ws_read_all_probe", target(login))
    assert sentence == Refusal.guard_off(:read_all_unlisted)

    # Another server listed changes nothing here.
    read_all!("10.0.0.0/8,db.internal")
    assert {:off, ^sentence} = run("SELECT word FROM ws_read_all_probe", target(login))
  end

  test "its server listed (127.0.0.1): it runs, and reads what it was never granted, still read-only", %{
    login: login
  } do
    read_all!("127.0.0.1")
    assert {:ok, %{rows: [["hidden"]]}} = run("SELECT word FROM ws_read_all_probe", target(login))

    # Still the read-only wrapper: a write is refused before it runs.
    assert {:error, _} = run("DELETE FROM ws_read_all_probe RETURNING word", target(login))
    assert r("SELECT count(*) FROM ws_read_all_probe").rows == [[1]]
  end

  test "listed, but also in pg_signal_backend: off, naming only that role", %{login: login} do
    read_all!("127.0.0.1")
    r("GRANT pg_signal_backend TO #{login}")

    try do
      assert {:off, sentence} = run("SELECT 1", target(login))
      assert sentence == Refusal.guard_off({:roles, ["pg_signal_backend"]})
    after
      r("REVOKE pg_signal_backend FROM #{login}")
    end

    read_all!("")
    r("GRANT pg_signal_backend TO #{login}")

    try do
      assert {:off, sentence} = run("SELECT 1", target(login))
      assert sentence =~ "is or can become pg_read_all_data, pg_signal_backend."
    after
      r("REVOKE pg_signal_backend FROM #{login}")
    end
  end

  test "the instance's own database: refused with its server listed as a read-all host, QUERY_OWN_SERVER unset or set",
       %{login: login} do
    read_all!("127.0.0.1,localhost")
    own = Aveline.Repo.config()[:database]
    own_target = %{target(login) | database: own, url: String.replace(QueryDB.url(login), QueryDB.database(), own)}
    instance = AddressRules.sentence(:instance)

    for setting <- [:refuse, :other_databases] do
      Application.put_env(:aveline, :query_own_server, setting)
      assert {:error, ^instance} = run("SELECT 1", own_target), inspect(setting)
    end
  end
end
