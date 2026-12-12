defmodule Aveline.Workspaces.MemberRulesTest do
  @moduledoc """
  Who may change who holds a role, as a table over every actor role x
  action x target role (or nobody) x owners counted (0 to 3): the
  expectations come from the product's rules (docs/api.md, "Members"),
  written here once, independently of the module.
  """
  use ExUnit.Case, async: true

  alias Aveline.Workspaces.MemberRules, as: R

  @owner_actions [:invite, :remove, {:set_role, :owner}, {:set_role, :member}, :read_events]

  # The rules, as a person would say them.
  defp expected(:member, :leave, _target, _n), do: {:ok, :leave}
  defp expected(:owner, :leave, _target, n), do: if(n > 1, do: {:ok, :leave}, else: {:error, :last_owner})
  defp expected(:member, action, _target, _n) when action in @owner_actions, do: {:error, :owners_only}
  defp expected(:owner, :invite, _target, _n), do: {:ok, :invite}
  defp expected(:owner, :read_events, _target, _n), do: {:ok, :read_events}
  defp expected(:owner, _action, nil, _n), do: {:error, :no_such_member}
  defp expected(:owner, :remove, :member, _n), do: {:ok, :remove}
  defp expected(:owner, :remove, :owner, n), do: if(n > 1, do: {:ok, :remove}, else: {:error, :last_owner})
  defp expected(:owner, {:set_role, role}, role, _n), do: {:ok, :unchanged}
  defp expected(:owner, {:set_role, :owner}, :member, _n), do: {:ok, :promote}
  defp expected(:owner, {:set_role, :member}, :owner, n), do: if(n > 1, do: {:ok, :demote}, else: {:error, :last_owner})

  test "every actor x action x target x owners count" do
    cases =
      for actor <- R.roles(), action <- R.actions(), target <- [nil | R.roles()], owners <- 0..3 do
        assert R.decide(actor, action, target, owners) == expected(actor, action, target, owners),
               inspect({actor, action, target, owners})
      end

    assert length(cases) == 2 * 6 * 3 * 4
  end

  test "no change ever leaves a workspace with no owner" do
    for action <- R.actions(), target <- [nil | R.roles()], owners <- 0..3 do
      case R.decide(:owner, action, target, owners) do
        {:ok, effect} when effect in [:leave] -> assert owners - 1 >= 1
        {:ok, effect} when effect in [:remove, :demote] and target == :owner -> assert owners - 1 >= 1
        _ -> :ok
      end
    end
  end

  test "what each effect leaves, and records" do
    assert R.role_after(:leave, :owner) == nil
    assert R.role_after(:remove, :member) == nil
    assert R.role_after(:promote, :member) == :owner
    assert R.role_after(:demote, :owner) == :member
    assert R.role_after(:unchanged, :member) == :member

    assert Enum.map([:leave, :remove, :promote, :demote, :unchanged, :invite, :read_events], &R.event/1) ==
             ["left", "removed", "promoted", "demoted", nil, nil, nil]
  end

  test "a role from a request is owner or member" do
    assert R.parse_role("owner") == {:ok, :owner}
    assert R.parse_role("member") == {:ok, :member}
    for bad <- ["admin", "Owner", "", nil, 1], do: assert(R.parse_role(bad) == {:error, :bad_role})
  end

  test "an invite: valid until revoked or past its 14 days" do
    now = ~U[2026-12-11 12:00:00Z]
    assert R.invite_ttl_s() == 14 * 86_400
    assert R.invite_state(%{revoked_at: nil, expires_at: DateTime.add(now, 1)}, now) == :valid
    assert R.invite_state(%{revoked_at: nil, expires_at: now}, now) == :expired
    assert R.invite_state(%{revoked_at: now, expires_at: DateTime.add(now, 60)}, now) == :revoked
  end

  test "joining by a link: every state x role" do
    for state <- [:valid, :revoked, :expired], role <- [nil, :owner, :member] do
      expected =
        case {state, role} do
          {:valid, nil} -> {:ok, :join}
          {:valid, _} -> {:ok, :already_in}
          _ -> {:error, :unknown}
        end

      assert R.decide_join(state, role) == expected, inspect({state, role})
    end
  end

  describe "parse" do
    test "a role change names a member by id, then a role of the two" do
      id = "6f0c1c4e-5b8a-4c69-9e0a-2f1f0b1d2c3e"

      assert {:ok, %R.RoleChange{target: ^id, role: :owner}} =
               R.parse_role_change(id, %{"role" => "owner"})

      assert {:error, :not_found} = R.parse_role_change("nobody", %{"role" => "owner"})
      assert {:error, :not_found} = R.parse_role_change(5, %{"role" => "owner"})
      assert {:error, {:invalid, :role}} = R.parse_role_change(id, %{"role" => "boss"})
      assert {:error, {:invalid, :role}} = R.parse_role_change(id, %{})
    end

    test "a stored role and event kind read back into their closed sets" do
      for role <- R.roles(), do: assert(R.role!(Atom.to_string(role)) == role)
      assert R.role!(nil) == nil
      for kind <- R.event_kinds(), do: assert(R.event_kind!(Atom.to_string(kind)) == kind)
      assert_raise FunctionClauseError, fn -> R.role!("admin") end
    end

    test "every effect's event is one of the kinds the table allows" do
      for effect <- [:leave, :remove, :promote, :demote], do: assert(R.event_kind!(R.event(effect)))
    end
  end
end
