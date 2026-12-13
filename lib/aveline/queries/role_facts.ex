defmodule Aveline.Queries.RoleFacts do
  @moduledoc """
  Pure: data in, data out. What a connection's database said its login
  may do, for the role it is and every role its session can become (one
  catalog query, `Aveline.Queries.Guard`): the facts
  `Aveline.Queries.GuardRules.decide/2` decides on.

    * `login_superuser`: the session (or current) user is a superuser;
    * `superusers`: the roles it can become that are superusers;
    * `replication`, `createrole`, `createdb`, `bypassrls`: it, or a role
      it can become, has that attribute;
    * `roles`: the predefined roles it is or can become that the guard
      refuses (`Aveline.Queries.GuardRules.refused_roles/0`), and
      `pg_read_all_data`;
    * `dblink`, `fdw`: it can use dblink, or a foreign server or wrapper;
    * `emit`: it may call `pg_logical_emit_message`.
  """

  @enforce_keys [
    :login_superuser,
    :superusers,
    :replication,
    :createrole,
    :createdb,
    :bypassrls,
    :roles,
    :dblink,
    :fdw,
    :emit
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          login_superuser: boolean(),
          superusers: [String.t()],
          replication: boolean(),
          createrole: boolean(),
          createdb: boolean(),
          bypassrls: boolean(),
          roles: [String.t()],
          dblink: boolean(),
          fdw: boolean(),
          emit: boolean()
        }

  @doc "A plain login role: none of it (what tests start from)."
  @spec plain() :: t()
  def plain do
    %__MODULE__{
      login_superuser: false,
      superusers: [],
      replication: false,
      createrole: false,
      createdb: false,
      bypassrls: false,
      roles: [],
      dblink: false,
      fdw: false,
      emit: false
    }
  end
end
