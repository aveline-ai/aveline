defmodule Aveline.GuardRulesTest do
  @moduledoc """
  The role guard's decision (`Aveline.Queries.GuardRules`, docs/queries.md,
  "What the guard refuses"), as a table: every dangerous fact a login can
  have, alone and alongside pg_read_all_data, on a host the operator
  listed in QUERY_READ_ALL_HOSTS and on one it did not. A listed host
  accepts pg_read_all_data alone and nothing else.
  """
  use ExUnit.Case, async: true

  alias Aveline.Queries.{GuardRules, Refusal, RoleFacts}

  @read_all "pg_read_all_data"

  # Every fact that turns queries off, and the reason it is off for.
  @dangerous [
               {:login_superuser, %{login_superuser: true}, :login_superuser},
               {:can_become_superuser, %{superusers: ["admin"]}, {:can_become_superuser, ["admin"]}},
               {:replication, %{replication: true}, {:attribute, :replication}},
               {:createrole, %{createrole: true}, {:attribute, :createrole}},
               {:createdb, %{createdb: true}, {:attribute, :createdb}},
               {:bypassrls, %{bypassrls: true}, {:attribute, :bypassrls}},
               {:dblink, %{dblink: true}, :dblink},
               {:fdw, %{fdw: true}, :fdw}
             ] ++
               for(
                 role <- GuardRules.refused_roles(),
                 do: {String.to_atom(role), %{roles: [role]}, {:roles, [role]}}
               )

  defp facts(fields), do: struct!(RoleFacts.plain(), fields)

  test "the refused predefined roles: every one the brief names, and pg_read_all_data is not among them" do
    for role <- ~w(pg_read_server_files pg_write_server_files pg_execute_server_program pg_signal_backend
                   pg_monitor pg_write_all_data pg_checkpoint),
        do: assert(role in GuardRules.refused_roles(), role)

    refute @read_all in GuardRules.refused_roles()
    assert @read_all in GuardRules.asked_roles()
  end

  test "every dangerous fact x listed or unlisted host: off, with or without pg_read_all_data" do
    for {name, fields, reason} <- @dangerous, listed? <- [false, true] do
      assert GuardRules.decide(facts(fields), listed?) == {:off, reason}, "#{name} listed=#{listed?}"

      with_read_all = Map.update(fields, :roles, [@read_all], &(&1 ++ [@read_all]))

      expected =
        case {reason, listed?} do
          # Unlisted, pg_read_all_data is named among the roles, as before.
          {{:roles, [role]}, false} -> {:roles, Enum.sort([role, @read_all])}
          # Unlisted, the roles are said before dblink and foreign servers (as before).
          {r, false} when r in [:dblink, :fdw] -> :read_all_unlisted
          _ -> reason
        end

      assert GuardRules.decide(facts(with_read_all), listed?) == {:off, expected}, "#{name}+read_all listed=#{listed?}"
    end
  end

  test "pg_read_all_data alone: off on an unlisted host with its own reason, on on a listed one" do
    assert GuardRules.decide(facts(%{roles: [@read_all]}), false) == {:off, :read_all_unlisted}
    assert GuardRules.decide(facts(%{roles: [@read_all]}), true) == {:ok, []}
    assert GuardRules.decide(facts(%{roles: [@read_all], emit: true}), true) == {:ok, [:emit_message]}
  end

  test "a plain login: on anywhere; the log warning when it may emit" do
    for listed? <- [false, true] do
      assert GuardRules.decide(RoleFacts.plain(), listed?) == {:ok, []}
      assert GuardRules.decide(facts(%{emit: true}), listed?) == {:ok, [:emit_message]}
    end
  end

  test "the sentence for a read-all login on an unlisted host tells an owner what the operator can do" do
    sentence = Refusal.guard_off(:read_all_unlisted)
    assert sentence =~ "pg_read_all_data"
    assert sentence =~ "QUERY_READ_ALL_HOSTS"
    assert sentence =~ "operator"
  end
end
