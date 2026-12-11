defmodule Aveline.CardsRulesTest do
  @moduledoc """
  The card state machine (`Aveline.Cards.Rules`), exhaustively: every
  card there can be (every state, spent or not, every recorded role) x
  every action x every caller kind, against the product's rules written
  out here once more, independently, as a table. And the agent's verdict
  and its exit codes, and the script's reading of the server's facts.
  """
  use ExUnit.Case, async: true

  alias Aveline.Cards.Rules

  @cards for state <- [:pending, :approved, :declined, :withdrawn],
             spent <- [false, true],
             role <- [nil, :owner, :member],
             do: %Rules{state: state, spent: spent, answered_role: role}

  # The product's rules (docs/agents.md, "Cards"), as a table.
  defp expected(_card, _action, :stranger), do: {:error, :not_found}
  defp expected(_card, {:answer, _}, {:person, :member}), do: {:error, :not_found}
  defp expected(_card, {:answer, _}, {:agent, _}), do: {:error, :not_found}
  defp expected(%{state: :pending}, {:answer, :approve}, {:person, :owner}), do: {:ok, {:answer, :approved, :owner}}
  defp expected(%{state: :pending}, {:answer, :decline}, {:person, :owner}), do: {:ok, {:answer, :declined, :owner}}
  defp expected(%{state: :withdrawn}, {:answer, _}, {:person, :owner}), do: {:error, :withdrawn}
  defp expected(%{state: s}, {:answer, _}, {:person, :owner}) when s in [:approved, :declined], do: {:error, :answered}
  defp expected(_card, _agent_act, {:person, _}), do: {:error, :not_found}
  defp expected(_card, _agent_act, {:agent, :builder}), do: {:error, :deployer_only}
  defp expected(%{state: :pending}, :withdraw, _deployer), do: {:ok, :withdraw}
  defp expected(%{state: :withdrawn}, :withdraw, _deployer), do: {:ok, :already_withdrawn}
  defp expected(_card, :withdraw, _deployer), do: {:error, :not_pending}
  defp expected(%{state: :approved, answered_role: :owner, spent: false}, :spend, _), do: {:ok, :spend}
  defp expected(%{state: :approved, answered_role: :owner, spent: true}, :spend, _), do: {:ok, :already_spent}
  defp expected(_card, :spend, _deployer), do: {:error, :not_approved}
  defp expected(card, :check, _deployer), do: {:ok, {:verdict, expected_verdict(card)}}

  defp expected_verdict(%{state: :withdrawn}), do: :withdrawn
  defp expected_verdict(%{spent: true}), do: :spent
  defp expected_verdict(%{state: :approved, answered_role: :owner}), do: :approved
  defp expected_verdict(%{state: :approved}), do: :invalid
  defp expected_verdict(%{state: :pending}), do: :pending
  defp expected_verdict(%{state: :declined}), do: :declined

  test "every card x every action x every caller" do
    cases = for card <- @cards, action <- Rules.actions(), caller <- Rules.callers(), do: {card, action, caller}
    assert length(cases) == 24 * 5 * 5

    for {card, action, caller} <- cases do
      assert Rules.decide(card, action, caller) == expected(card, action, caller),
             "#{inspect(card)} #{inspect(action)} by #{inspect(caller)}"
    end
  end

  test "only an owner's tap approves, and the role at the tap is what it records" do
    pending = %Rules{state: :pending, spent: false, answered_role: nil}

    approvals =
      for caller <- Rules.callers(),
          {:ok, {:answer, :approved, role}} <- [Rules.decide(pending, {:answer, :approve}, caller)],
          do: {caller, role}

    assert approvals == [{{:person, :owner}, :owner}]
  end

  test "an approval spends once, then is spent for good" do
    approved = %Rules{state: :approved, spent: false, answered_role: :owner}
    assert Rules.decide(approved, :spend, {:agent, :deployer}) == {:ok, :spend}
    spent = %{approved | spent: true}
    assert Rules.decide(spent, :spend, {:agent, :deployer}) == {:ok, :already_spent}
    assert Rules.verdict(spent) == :spent
  end

  test "withdraw only while pending; a withdrawn card stays withdrawn" do
    for state <- Rules.states() do
      result = Rules.decide(%Rules{state: state, spent: false, answered_role: nil}, :withdraw, {:agent, :deployer})

      case state do
        :pending -> assert result == {:ok, :withdraw}
        :withdrawn -> assert result == {:ok, :already_withdrawn}
        _ -> assert result == {:error, :not_pending}
      end
    end
  end

  test "a ref is the deployer's to post, once in its workspace, whatever became of the first card" do
    assert Rules.post({:agent, :deployer}, false) == :ok
    assert Rules.post({:agent, :deployer}, true) == {:error, :ref_taken}
    assert Rules.post({:agent, :builder}, false) == {:error, :deployer_only}
    assert Rules.post({:person, :owner}, false) == {:error, :not_found}
    assert Rules.post(:stranger, false) == {:error, :not_found}
  end

  test "the verdicts' exit codes" do
    assert Enum.map([:approved, :pending, :declined, :invalid, :spent, :withdrawn], &Rules.exit_code/1) ==
             [0, 10, 11, 12, 13, 14]
  end

  describe "the script's reading of the facts" do
    defp facts(fields),
      do:
        Map.merge(
          %{
            "id" => 7,
            "ref" => "deploy-x",
            "state" => "pending",
            "approved_by_owner" => false,
            "answered_by" => nil,
            "spent" => false,
            "withdrawn" => false
          },
          fields
        )

    test "every shape" do
      owner = %{"role_at_answer" => "owner"}

      assert Rules.verdict_of_facts(facts(%{}), 7, "deploy-x") == :pending
      assert Rules.verdict_of_facts(facts(%{"state" => "declined"}), 7, "deploy-x") == :declined

      approved = %{"state" => "approved", "approved_by_owner" => true, "answered_by" => owner}
      assert Rules.verdict_of_facts(facts(approved), 7, "deploy-x") == :approved
      assert Rules.verdict_of_facts(facts(Map.put(approved, "spent", true)), 7, "deploy-x") == :spent

      assert Rules.verdict_of_facts(facts(%{"state" => "withdrawn", "withdrawn" => true}), 7, "deploy-x") ==
               :withdrawn

      # A member's role at the answer, a false flag, another card, another
      # ref, a missing spent: never an approval.
      member = %{approved | "answered_by" => %{"role_at_answer" => "member"}}
      assert Rules.verdict_of_facts(facts(member), 7, "deploy-x") == :invalid
      assert Rules.verdict_of_facts(facts(%{approved | "approved_by_owner" => false}), 7, "deploy-x") == :invalid
      assert Rules.verdict_of_facts(facts(approved), 8, "deploy-x") == :invalid
      assert Rules.verdict_of_facts(facts(approved), 7, "deploy-y") == :invalid
      assert Rules.verdict_of_facts(facts(approved) |> Map.delete("spent"), 7, "deploy-x") == :invalid
      assert Rules.verdict_of_facts(nil, 7, "deploy-x") == :invalid
    end
  end
end
