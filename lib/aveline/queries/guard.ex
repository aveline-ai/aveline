defmodule Aveline.Queries.Guard do
  @moduledoc """
  Whether saved queries may run at all on a connection's login role (and
  every role its session can become: a member of, inheriting or not, or
  the session user after a `SET ROLE`) (lifted from the Workshop's
  `Workshop.Queries.Guard`; docs/queries.md, "What the guard refuses"),
  asked of the connection itself with one catalog query and kept a node
  per connection id and version (an edit or a rotation asks again).
  This module asks and keeps; the decision is `Aveline.Queries.GuardRules`
  (pure: what is refused, and the one thing `QUERY_READ_ALL_HOSTS`
  accepts) and its sentences `Aveline.Queries.Refusal.guard_off/1`.
  Queries are **off**, with a plain sentence and no switch to override it,
  when the role can do more than read from a read-only transaction: a
  superuser; REPLICATION, CREATEROLE, CREATEDB, BYPASSRLS; a member of
  `pg_read_server_files`, `pg_write_server_files`,
  `pg_execute_server_program`, `pg_signal_backend`, `pg_monitor`,
  `pg_write_all_data` or `pg_checkpoint`; `pg_read_all_data` unless the
  dialled address is a read-all host; able to use dblink or postgres_fdw.

  A role that may EXECUTE `pg_logical_emit_message` (every role, unless
  revoked) can write WAL from a read-only transaction: a warning for the
  owners, not a refusal (docs/queries.md has the REVOKE).
  """

  alias Aveline.Queries.{GuardRules, Refusal, RoleFacts}

  @doc """
  `{:ok, warnings}` or `{:off, sentence}` for the connection `key`
  (`{connection id, version}`), asked with `query` (a function of SQL and
  params answering `{:ok, result}`) the first time and kept in the node's
  table (`Aveline.Queries.Runs` owns it) with whether the address dialled
  was a read-all host (`read_all?`, `Aveline.Queries.Dial`). An unknown
  answer is not kept.
  """
  @spec check(term(), (String.t(), list() -> {:ok, term()} | {:error, term()}), boolean()) ::
          {:ok, [String.t()]} | {:off, String.t()}
  def check(key, query, read_all? \\ false) do
    key = {key, read_all?}

    case lookup(key) do
      nil ->
        case ask(query, read_all?) do
          {:unknown, sentence} ->
            {:off, sentence}

          answer ->
            remember(key, answer)
            answer
        end

      answer ->
        answer
    end
  end

  @doc "Ask again, keep nothing: what a connection's test reports."
  @spec ask_now((String.t(), list() -> {:ok, term()} | {:error, term()}), boolean()) ::
          {:ok, [String.t()]} | {:off, String.t()}
  def ask_now(query, read_all? \\ false) do
    case ask(query, read_all?) do
      {:unknown, sentence} -> {:off, sentence}
      answer -> answer
    end
  end

  @table :aveline_query_guard

  defp lookup(key) do
    case :ets.lookup(@table, key) do
      [{^key, answer}] -> answer
      [] -> nil
    end
  rescue
    ArgumentError -> nil
  end

  defp remember(key, answer) do
    :ets.insert(@table, {key, answer})
  rescue
    ArgumentError -> :ok
  end

  @doc "The table the node keeps its answers in (made by `Aveline.Queries.Runs`)."
  @spec table() :: atom()
  def table, do: @table

  @doc "Forget what was learned (the tests)."
  @spec forget() :: :ok
  def forget do
    :ets.delete_all_objects(@table)
    :ok
  rescue
    ArgumentError -> :ok
  end

  defp ask(query, read_all?) do
    case facts(query) do
      {:ok, facts} ->
        case GuardRules.decide(facts, read_all?) do
          {:ok, warnings} -> {:ok, Enum.map(warnings, &Refusal.guard_warning/1)}
          {:off, reason} -> {:off, Refusal.guard_off(reason)}
        end

      :unknown ->
        {:unknown, Refusal.guard_off(:unknown)}
    end
  end

  # Every role this session can become, not only the one it is now: a
  # query can `set_config('role', ...)` to any role the session user is a
  # member of (inheriting or not, directly or not), or back to the session
  # user. Each is checked.
  @facts_sql """
  WITH r AS (
    SELECT oid, rolname, rolsuper, rolreplication, rolcreaterole, rolcreatedb, rolbypassrls FROM pg_roles
    WHERE pg_has_role(session_user, oid, 'MEMBER') OR rolname IN (session_user, current_user))
  SELECT
    (SELECT bool_or(rolsuper) FROM r WHERE rolname IN (session_user, current_user)),
    (SELECT coalesce(array_agg(rolname::text ORDER BY rolname), '{}') FROM r WHERE rolsuper),
    (SELECT bool_or(rolreplication) FROM r),
    (SELECT bool_or(rolcreaterole) FROM r),
    (SELECT bool_or(rolcreatedb) FROM r),
    (SELECT bool_or(rolbypassrls) FROM r),
    (SELECT coalesce(array_agg(rolname::text ORDER BY rolname), '{}') FROM r WHERE rolname = ANY($1)),
    EXISTS (SELECT 1 FROM r, pg_proc p WHERE p.proname LIKE 'dblink%' AND has_function_privilege(r.oid, p.oid, 'EXECUTE')),
    EXISTS (SELECT 1 FROM r, pg_foreign_server s WHERE has_server_privilege(r.oid, s.oid, 'USAGE'))
      OR EXISTS (SELECT 1 FROM r, pg_foreign_data_wrapper w WHERE w.fdwname <> 'dblink_fdw'
                   AND has_foreign_data_wrapper_privilege(r.oid, w.oid, 'USAGE')),
    EXISTS (SELECT 1 FROM r, pg_proc p WHERE p.proname = 'pg_logical_emit_message'
              AND has_function_privilege(r.oid, p.oid, 'EXECUTE'))
  """

  defp facts(query) do
    case query.(@facts_sql, [GuardRules.asked_roles()]) do
      {:ok, %{rows: [[super?, supers, replication?, createrole?, createdb?, bypassrls?, roles, dblink?, fdw?, emit?]]}}
      when is_list(supers) and is_list(roles) ->
        {:ok,
         %RoleFacts{
           login_superuser: super? == true,
           superusers: names(supers),
           replication: replication? == true,
           createrole: createrole? == true,
           createdb: createdb? == true,
           bypassrls: bypassrls? == true,
           roles: names(roles),
           dblink: dblink? == true,
           fdw: fdw? == true,
           emit: emit? == true
         }}

      _ ->
        :unknown
    end
  end

  # Role names come from the server: only text is kept (the sentence clips it).
  defp names(list), do: Enum.filter(list, &is_binary/1)
end
