defmodule Aveline.Queries.Guard do
  @moduledoc """
  Whether saved queries may run at all on a connection's login role (and
  every role its session can become: a member of, inheriting or not, or
  the session user after a `SET ROLE`) (lifted from the Workshop's
  `Workshop.Queries.Guard`; docs/queries.md, "What the guard refuses"),
  asked of the connection itself with one catalog query and kept a node
  per connection id and version (an edit or a rotation asks again).
  Queries are **off**, with a plain sentence and no switch to override it,
  when the role can do more than read this app's data from a read-only
  transaction:

    * a **superuser**: server files, other roles' password hashes, ending
      any session, replication slots that outlive the rollback;
    * **REPLICATION**: replication slots and the WAL stream;
    * a member of **pg_read_server_files**, **pg_write_server_files** or
      **pg_execute_server_program** (the server's files and programs),
      **pg_signal_backend** (ending other roles' sessions),
      **pg_monitor** (every session's SQL and the server's settings),
      **pg_read_all_data** (every table of every database the role can
      reach, not only this app's) or **pg_checkpoint** (forcing
      checkpoints);
    * able to use **dblink** or **postgres_fdw** (EXECUTE on a dblink
      function, USAGE on a foreign server or data wrapper): a second
      connection that is not read-only, commits its own writes, can
      outlive the rollback and can reach the database host's network.

  A role that may EXECUTE `pg_logical_emit_message` (every role, unless
  revoked) can write WAL from a read-only transaction: a warning for the
  owners, not a refusal (docs/queries.md has the REVOKE).
  """

  @refused_roles ~w(pg_read_server_files pg_write_server_files pg_execute_server_program
                    pg_signal_backend pg_monitor pg_read_all_data pg_checkpoint)

  @off_prefix "Queries are off: "

  @doc """
  `{:ok, warnings}` or `{:off, sentence}` for the connection `key`
  (`{connection id, version}`), asked with `query` (a function of SQL and
  params answering `{:ok, result}`) the first time and kept in the node's
  table (`Aveline.Queries.Runs` owns it). An unknown answer is not kept.
  """
  @spec check(term(), (String.t(), list() -> {:ok, term()} | {:error, term()})) ::
          {:ok, [String.t()]} | {:off, String.t()}
  def check(key, query) do
    case lookup(key) do
      nil ->
        case ask(query) do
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
  @spec ask_now((String.t(), list() -> {:ok, term()} | {:error, term()})) :: {:ok, [String.t()]} | {:off, String.t()}
  def ask_now(query) do
    case ask(query) do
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

  defp ask(query) do
    # Every role this session can become, not only the one it is now: a
    # query can `set_config('role', ...)` to any role the session user is
    # a member of (inheriting or not, directly or not), or back to the
    # session user. Each is checked.
    sql = """
    WITH r AS (
      SELECT oid, rolname, rolsuper, rolreplication FROM pg_roles
      WHERE pg_has_role(session_user, oid, 'MEMBER') OR rolname IN (session_user, current_user))
    SELECT
      (SELECT bool_or(rolsuper) FROM r WHERE rolname IN (session_user, current_user)),
      (SELECT coalesce(string_agg(rolname, ', ' ORDER BY rolname), '') FROM r WHERE rolsuper),
      (SELECT bool_or(rolreplication) FROM r),
      (SELECT coalesce(string_agg(rolname, ', ' ORDER BY rolname), '') FROM r WHERE rolname = ANY($1)),
      EXISTS (SELECT 1 FROM r, pg_proc p WHERE p.proname LIKE 'dblink%' AND has_function_privilege(r.oid, p.oid, 'EXECUTE')),
      EXISTS (SELECT 1 FROM r, pg_foreign_server s WHERE has_server_privilege(r.oid, s.oid, 'USAGE'))
        OR EXISTS (SELECT 1 FROM r, pg_foreign_data_wrapper w WHERE w.fdwname <> 'dblink_fdw'
                     AND has_foreign_data_wrapper_privilege(r.oid, w.oid, 'USAGE')),
      EXISTS (SELECT 1 FROM r, pg_proc p WHERE p.proname = 'pg_logical_emit_message'
                AND has_function_privilege(r.oid, p.oid, 'EXECUTE'))
    """

    case query.(sql, [@refused_roles]) do
      {:ok, %{rows: [[super?, supers, replication?, roles, dblink?, fdw?, emit?]]}} ->
        # Role names come from the server: kept short, whatever it sends.
        {supers, roles} = {clip(supers), clip(roles)}

        cond do
          super? ->
            off("this connection logs in as a superuser.")

          supers != "" ->
            off("this connection's role can become #{supers}, a superuser.")

          replication? ->
            off("this connection's role, or a role it can become, has REPLICATION.")

          roles != "" ->
            off("this connection's role is or can become #{roles}.")

          dblink? ->
            off("this connection's role can use dblink, a second connection that is not read-only.")

          fdw? ->
            off(
              "this connection's role can use a foreign server (postgres_fdw), a second connection that is not read-only."
            )

          true ->
            {:ok,
             if(emit?,
               do: [
                 "This connection's role can call pg_logical_emit_message, which writes to the database's log even from a read-only query. See docs/queries.md."
               ],
               else: []
             )}
        end

      _ ->
        {:unknown, @off_prefix <> "the database would not say what this connection's role may do. Try again."}
    end
  end

  defp off(why), do: {:off, @off_prefix <> why <> " Connect with a read-only login: see docs/queries.md."}

  defp clip(text) when is_binary(text), do: String.slice(text, 0, 200)
  defp clip(_), do: ""
end
