defmodule Aveline.QueryDB do
  @moduledoc """
  The saved queries' test database (the Workshop's `ws_query_test`
  pattern): a second database on the shared local Postgres,
  `<test database>_q`, made fresh for each `mix test`, and ONE login role
  of the suite's own, `aveline_query_test` (NOSUPERUSER, NOCREATEDB,
  NOCREATEROLE, password `aveline_query_test`), made once and kept, that
  saved queries run as. `setup!/0` (test_helper.exs) makes them when the
  test user may; otherwise the tests tagged `:pg_query_role` are skipped
  with the reason printed.

  `admin/0` is a connection to that database as the test user (its
  tables, grants, the catalog); `url/0` the connection template the
  workspaces' connections use; `target/0` that template with its
  password, as `Aveline.Queries.Dial` takes it.
  """

  @role "aveline_query_test"

  @spec role() :: String.t()
  def role, do: @role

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
        [@role]
      ).rows

    result =
      cond do
        not (super? or createrole? or exists?) ->
          {:skip, "no role #{@role}, and the test user may not create one (CREATEROLE)"}

        true ->
          unless exists?,
            do:
              Postgrex.query!(
                admin,
                "CREATE ROLE #{@role} LOGIN PASSWORD '#{@role}' NOSUPERUSER NOCREATEDB NOCREATEROLE",
                []
              )

          Postgrex.query!(admin, ~s|DROP DATABASE IF EXISTS "#{database()}" WITH (FORCE)|, [])
          Postgrex.query!(admin, ~s|CREATE DATABASE "#{database()}"|, [])
          Postgrex.query!(admin, ~s|GRANT CONNECT ON DATABASE "#{database()}" TO #{@role}|, [])
          :ok
      end

    GenServer.stop(admin)
    result
  end

  @doc "A connection to the queries' database as the test user (started once, kept by the test run)."
  @spec admin() :: pid()
  def admin do
    case Process.whereis(:aveline_query_admin) do
      nil ->
        {:ok, pid} = Postgrex.start_link(base() ++ [database: database(), name: :aveline_query_admin])
        Process.unlink(pid)
        Postgrex.query!(pid, "GRANT USAGE ON SCHEMA public TO #{@role}", [])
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
  def url(role \\ @role), do: "postgres://#{role}:<password>@#{host()}:#{port()}/#{database()}?sslmode=disable"

  @spec target() :: map()
  def target do
    %{host: host(), port: port(), database: database(), url: url(), password: @role}
  end

  @doc "Allow the local host for the tests (the instance's operator's QUERY_CONNECTION_ALLOW)."
  @spec allow_local!() :: :ok
  def allow_local! do
    {:ok, allow} = Aveline.Queries.AddressRules.parse_allow("localhost,127.0.0.1/32,::1/128")
    Application.put_env(:aveline, :query_connection_allow, allow)
  end
end
