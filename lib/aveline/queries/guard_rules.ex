defmodule Aveline.Queries.GuardRules do
  @moduledoc """
  Pure: data in, data out. The role guard's decision (docs/queries.md,
  "What the guard refuses"): from what the database said its login may do
  (`Aveline.Queries.RoleFacts`) and whether the address dialled is one the
  operator listed in `QUERY_READ_ALL_HOSTS`, whether saved queries may run
  on that connection. `{:ok, warnings}` or `{:off, reason}`; the sentences
  are `Aveline.Queries.Refusal.guard_off/1` and `guard_warning/1`.

  Off everywhere, listed host or not: a superuser (logging in as one, or
  able to become one); REPLICATION, CREATEROLE, CREATEDB or BYPASSRLS on
  the role or a role it can become; membership of any of
  `refused_roles/0`; dblink; a foreign server or wrapper.

  `pg_read_all_data` is off unless the host is listed, and then accepted
  alone: a listed host changes nothing else.
  """

  alias Aveline.Queries.RoleFacts

  @read_all "pg_read_all_data"

  @refused_roles ~w(pg_read_server_files pg_write_server_files pg_execute_server_program
                    pg_signal_backend pg_monitor pg_write_all_data pg_checkpoint)

  @type attribute :: :replication | :createrole | :createdb | :bypassrls

  @type reason ::
          :login_superuser
          | {:can_become_superuser, [String.t()]}
          | {:attribute, attribute()}
          | {:roles, [String.t()]}
          | :read_all_unlisted
          | :dblink
          | :fdw
          | :unknown

  @type warning :: :emit_message

  @doc "The predefined roles that turn queries off everywhere."
  @spec refused_roles() :: [String.t()]
  def refused_roles, do: @refused_roles

  @doc "Every predefined role the guard asks about: `refused_roles/0` and pg_read_all_data."
  @spec asked_roles() :: [String.t()]
  def asked_roles, do: @refused_roles ++ [@read_all]

  @doc "The decision on what the database said, and whether the host dialled is a read-all host."
  @spec decide(RoleFacts.t(), boolean()) :: {:ok, [warning()]} | {:off, reason()}
  def decide(%RoleFacts{} = f, read_all_host?) when is_boolean(read_all_host?) do
    dangerous = Enum.sort(f.roles -- if(read_all_host?, do: [@read_all], else: []))

    cond do
      f.login_superuser -> {:off, :login_superuser}
      f.superusers != [] -> {:off, {:can_become_superuser, Enum.sort(f.superusers)}}
      f.replication -> {:off, {:attribute, :replication}}
      f.createrole -> {:off, {:attribute, :createrole}}
      f.createdb -> {:off, {:attribute, :createdb}}
      f.bypassrls -> {:off, {:attribute, :bypassrls}}
      dangerous == [@read_all] -> {:off, :read_all_unlisted}
      dangerous != [] -> {:off, {:roles, dangerous}}
      f.dblink -> {:off, :dblink}
      f.fdw -> {:off, :fdw}
      f.emit -> {:ok, [:emit_message]}
      not f.emit -> {:ok, []}
    end
  end
end
