defmodule Aveline.Agents.BuilderRulesTest do
  @moduledoc """
  Builder agents' rules as tables (docs/agents.md, "Builder agents"):
  who adds, asks, answers, reveals, revokes and moves, how a new thread is
  routed, what a role change does to a builder, which events a bell shows,
  and what each kind of agent may call. The expectations are written from
  the rules as a person says them.
  """
  use ExUnit.Case, async: true

  alias Aveline.Agents.BuilderRules, as: R

  test "adding your own: an owner with none; a member asks instead" do
    for role <- [:owner, :member], has <- [true, false] do
      expected =
        case {role, has} do
          {:owner, false} -> :mint
          {:owner, true} -> {:error, :has_agent}
          {:member, _} -> {:error, :ask_instead}
        end

      assert R.add(role, has) == expected, inspect({role, has})
    end
  end

  test "asking: a member with no builder and no open request" do
    for role <- [:owner, :member], has <- [true, false], open <- [true, false] do
      expected =
        cond do
          role == :owner -> {:error, :owner_adds}
          has -> {:error, :has_agent}
          open -> {:error, :request_open}
          true -> :file
        end

      assert R.ask(role, has, open) == expected, inspect({role, has, open})
    end
  end

  test "answering a request: an owner, once, while it is pending" do
    for role <- [:owner, :member], state <- [:pending, :approved, :declined, :revealed, :void] do
      expected =
        cond do
          role == :member -> {:error, :owners_only}
          state == :pending -> :answer
          true -> {:error, :answered}
        end

      assert R.answer(role, state) == expected, inspect({role, state})
    end
  end

  test "revealing: approved, its approver an owner now, the member in, no builder yet" do
    for approved <- [true, false],
        approver <- [:owner, :member, nil],
        member <- [:owner, :member, nil],
        has <- [true, false] do
      expected =
        cond do
          not approved -> {:error, :not_approved}
          member == nil -> {:error, :no_role}
          approver != :owner -> {:error, :approver_gone}
          has -> {:error, :has_agent}
          true -> :mint
        end

      facts = %{approved: approved, approver_role: approver, member_role: member, has_agent: has}
      assert R.reveal(facts) == expected, inspect(facts)
    end
  end

  test "revoking: its own person, or any owner" do
    for actor <- ["me", "other"], role <- [:owner, :member] do
      expected = if actor == "me" or role == :owner, do: :revoke, else: {:error, :owners_only}
      assert R.revoke(actor, role, "me") == expected, inspect({actor, role})
    end
  end

  test "moving a thread: its starter or an owner; mine (the starter's builder) or main; never twice" do
    for actor <- ["starter", "other"],
        role <- [:owner, :member],
        agent <- [nil, 7, 9],
        starter_builder <- [nil, 7],
        to <- [:mine, :main] do
      thread = %{created_by: "starter", agent_id: agent, starter_builder: starter_builder}

      expected =
        cond do
          actor != "starter" and role != :owner -> {:error, :not_found}
          to == :main and agent == nil -> {:error, :already}
          to == :main -> {:ok, nil}
          starter_builder == nil -> {:error, :no_builder}
          agent == starter_builder -> {:error, :already}
          true -> {:ok, starter_builder}
        end

      assert R.move(actor, role, thread, to) == expected, inspect({actor, role, thread, to})
    end
  end

  test "a thread nobody started (an agent's) moves only by an owner" do
    thread = %{created_by: nil, agent_id: 7, starter_builder: nil}
    assert R.move("anyone", :member, thread, :main) == {:error, :not_found}
    assert R.move("anyone", :owner, thread, :main) == {:ok, nil}
  end

  test "routing a new thread: every choice x builder x online" do
    for pref <- R.routes(), builder <- [nil, 5], online <- [true, false] do
      expected =
        cond do
          builder == nil -> nil
          pref == "main" -> nil
          pref == "mine" -> builder
          online -> builder
          true -> nil
        end

      assert R.route(pref, builder, online) == expected, inspect({pref, builder, online})
    end
  end

  test "a role change: removed or gone revokes the builder; promoted or demoted keeps it (same powers)" do
    assert Enum.map([:leave, :remove, :promote, :demote, :unchanged], &R.after_role_change/1) ==
             [:revoke, :revoke, :keep, :keep, :keep]
  end

  test "whose bell shows an event: someone else's act; an owner every one, anyone those about them" do
    for role <- [:owner, :member], actor <- ["me", "other", nil], subject <- ["me", "other", nil] do
      expected = actor != "me" and (role == :owner or subject == "me")

      assert R.sees_event?(role, "me", %{actor_id: actor, subject_id: subject}) == expected,
             inspect({role, actor, subject})
    end
  end

  test "a few a day" do
    assert R.per_day() == %{adds: 3, requests: 3}
    assert R.within_day(2, 3) == :ok
    assert R.within_day(3, 3) == {:error, :over_budget}
  end

  test "what each kind of agent may call: every route kind x agent kind" do
    alias Aveline.Agents.Rules, as: Gate

    for route <- [:both, :builder, :deployer, nil], kind <- ["deployer", "builder"] do
      expected =
        case {route, kind} do
          {:both, _} -> :ok
          {:builder, "builder"} -> :ok
          {:builder, "deployer"} -> {:error, :builder_only}
          {_deployer, "deployer"} -> :ok
          {_deployer, "builder"} -> {:error, :deployer_only}
        end

      assert Gate.gate(route, kind) == expected, inspect({route, kind})
    end
  end

  test "the bell's lines" do
    assert R.event_line("added", "ann", "ann") == "ann added their agent"
    assert R.event_line("requested", "bob", "bob") == "bob asked for an agent"
    assert R.event_line("approved", "ann", "bob") == "ann approved bob's agent"
    assert R.event_line("declined", "ann", "bob") == "ann declined bob's agent"
    assert R.event_line("removed", "ann", "bob") == "ann removed bob's agent"
    assert R.event_line("removed", "bob", "bob") == "bob removed their agent"
    assert R.event_line("removed", nil, nil) == "Someone removed someone's agent"
  end

  describe "parse and closed sets" do
    test "a route and a move's target are parsed into their closed sets, else not a request" do
      for route <- ~w(auto mine main), do: assert(R.parse_route(%{"route" => route}) == {:ok, String.to_atom(route)})
      assert R.parse_route(%{"route" => "elsewhere"}) == {:error, :not_a_request}
      assert R.parse_route(nil) == {:error, :not_a_request}
      assert R.parse_move_to(%{"to" => "mine"}) == {:ok, :mine}
      assert R.parse_move_to(%{"to" => "main"}) == {:ok, :main}
      assert R.parse_move_to(%{"to" => "auto"}) == {:error, :not_a_request}
      assert R.parse_move_to(%{}) == {:error, :not_a_request}
    end

    test "a stored request state reads back into the closed set the rules answer over" do
      for state <- R.request_states() do
        assert R.request_state!(Atom.to_string(state)) == state
        assert R.answer(:owner, state) in [:answer, {:error, :answered}]
        assert R.answer(:member, state) == {:error, :owners_only}
      end

      assert_raise FunctionClauseError, fn -> R.request_state!("lost") end
    end
  end
end
