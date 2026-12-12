defmodule Aveline.QueryDB do
  @moduledoc """
  The saved queries' test database (the Workshop's `ws_query_test`
  pattern): a second database on the shared local Postgres,
  `<test database>_q`, and ONE login role that saved queries run as,
  `aveline_qt_<hash of the test database's name>` (NOSUPERUSER, NOCREATEDB,
  NOCREATEROLE, its password its name). Roles are the CLUSTER's: a fixed
  name would be shared by every suite running on this Postgres at once (a
  merge check, a gate, a builder's `bin/check`), and the tests that GRANT
  dangerous roles to it would stomp on each other. So every role the suite
  makes or alters is named from its test database (`role/0`,
  `helper_role/1`), made fresh by `setup!/0` (test_helper.exs) and dropped
  by `drop!/0` when the run ends (and by `bin/fresh-test-db`). When the
  test user may not create roles, the tests tagged `:pg_query_role` are
  skipped with the reason printed.

  `admin/0` is a connection to that database as the test user (its
  tables, grants, the catalog); `url/0` the connection template the
  workspaces' connections use; `target/0` that template with its
  password, as `Aveline.Queries.Dial` takes it.
  """

  @doc "The suite's login role: `aveline_qt_` and 10 hex characters of the test database's name."
  @spec role() :: String.t()
  def role do
    db = Keyword.fetch!(Aveline.Repo.config(), :database)
    "aveline_qt_" <> (:crypto.hash(:sha256, db) |> Base.encode16(case: :lower) |> binary_part(0, 10))
  end

  @doc "A helper role a test makes (and drops): `<role>_<name>`, this run's alone."
  @spec helper_role(String.t()) :: String.t()
  def helper_role(name) when is_binary(name), do: role() <> "_" <> name

  # Every role this run made: its login and its helpers (`<role>_...`).
  defp roles_sql,
    do: "SELECT rolname FROM pg_roles WHERE rolname = $1 OR rolname LIKE $1 || '\\_%' ORDER BY rolname DESC"

  @spec database() :: String.t()
  def database, do: Keyword.fetch!(Aveline.Repo.config(), :database) <> "_q"

  defp base, do: Aveline.Repo.config() |> Keyword.take([:hostname, :port, :username, :password])

  @doc "Make the role and the database. `:ok` or `{:skip, why}`."
  @spec setup!() :: :ok | {:skip, String.t()}
  def setup! do
    {:ok, admin} = Postgrex.start_link(base() ++ [database: "postgres"])

    [[super?, createrole?, exists?]] =
      Postgrex.query!(
        admin,
        "SELECT r.rolsuper, r.rolcreaterole, EXISTS (SELECT 1 FROM pg_roles WHERE rolname = $1) " <>
          "FROM pg_roles r WHERE r.rolname = current_user",
        [role()]
      ).rows

    result =
      cond do
        not (super? or createrole?) ->
          if exists?,
            do: {:skip, "the test user may not remake role #{role()} (CREATEROLE)"},
            else: {:skip, "no role #{role()}, and the test user may not create one (CREATEROLE)"}

        true ->
          drop_all(admin)
          Postgrex.query!(admin, ~s|CREATE DATABASE "#{database()}"|, [])

          Postgrex.query!(
            admin,
            "CREATE ROLE #{role()} LOGIN PASSWORD '#{role()}' NOSUPERUSER NOCREATEDB NOCREATEROLE",
            []
          )

          Postgrex.query!(admin, ~s|GRANT CONNECT ON DATABASE "#{database()}" TO #{role()}|, [])
          :ok
      end

    GenServer.stop(admin)
    result
  end

  @doc "Drop the queries' database and every role this run made (the run's end)."
  @spec drop!() :: :ok
  def drop! do
    case Process.whereis(:aveline_query_admin) do
      nil -> :ok
      pid -> GenServer.stop(pid)
    end

    {:ok, admin} = Postgrex.start_link(base() ++ [database: "postgres"])
    drop_all(admin)
    GenServer.stop(admin)
    :ok
  end

  defp drop_all(admin) do
    Postgrex.query!(admin, ~s|DROP DATABASE IF EXISTS "#{database()}" WITH (FORCE)|, [])

    for [name] <- Postgrex.query!(admin, roles_sql(), [role()]).rows do
      Postgrex.query!(admin, ~s|DROP ROLE IF EXISTS "#{name}"|, [])
    end
  end

  @doc "A connection to the queries' database as the test user (started once, kept by the test run)."
  @spec admin() :: pid()
  def admin do
    case Process.whereis(:aveline_query_admin) do
      nil ->
        {:ok, pid} = Postgrex.start_link(base() ++ [database: database(), name: :aveline_query_admin])
        Process.unlink(pid)
        Postgrex.query!(pid, "GRANT USAGE ON SCHEMA public TO #{role()}", [])
        pid

      pid ->
        pid
    end
  end

  @spec host() :: String.t()
  def host, do: Keyword.get(Aveline.Repo.config(), :hostname, "localhost")

  @spec port() :: pos_integer()
  def port, do: Keyword.get(Aveline.Repo.config(), :port, 5432)

  @doc "The template a workspace's connection to the queries' database carries (no TLS: it is allowed)."
  @spec url(String.t()) :: String.t()
  def url(role \\ role()), do: "postgres://#{role}:<password>@#{host()}:#{port()}/#{database()}?sslmode=disable"

  @spec target() :: map()
  def target do
    %{host: host(), port: port(), database: database(), url: url(), password: role()}
  end

  @doc "Allow the local host for the tests (the instance's operator's QUERY_CONNECTION_ALLOW)."
  @spec allow_local!() :: :ok
  def allow_local! do
    {:ok, allow} = Aveline.Queries.AddressRules.parse_allow("localhost,127.0.0.1/32,::1/128")
    Application.put_env(:aveline, :query_connection_allow, allow)
  end
end
