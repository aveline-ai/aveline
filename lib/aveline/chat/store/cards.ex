defmodule Aveline.Chat.Store.Cards do
  @moduledoc """
  Approval cards: answering one (an owner, once), spending, withdrawing, and whether a ref was ever carried. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  @doc """
  Answer a pending card, once: the update only matches while the state is
  `pending`, so a second answer (a double tap, another owner's tap, a race
  with a withdrawal) writes nothing. It also writes only while the
  answerer holds the owner role in this workspace at that moment (a role
  taken between the door's check and the write lands nothing). True when
  this call wrote it. The answerer's role is stored as it is now.
  """
  @spec answer(scope(), integer(), String.t(), String.t()) :: boolean()
  def answer(scope, id, state, user_id) when state in ["approved", "declined"] do
    query!(
      scope,
      "UPDATE messages SET approval_state = $2, answered_by = $3::text::uuid, " <>
        "answered_role = (SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $3::text::uuid), " <>
        "answered_at = (clock_timestamp() AT TIME ZONE 'UTC') " <>
        "WHERE workspace_id = $W AND id = $1 AND kind = 'approval' AND approval_state = 'pending' " <>
        "AND EXISTS (SELECT 1 FROM memberships WHERE workspace_id = $W AND user_id = $3::text::uuid AND role = 'owner')",
      [id, state, user_id]
    ).num_rows == 1
  end

  @doc """
  Spend an approved card, once: the update only matches while `spent_at`
  is null, so of two spends at once exactly one writes. True when this
  call wrote it.
  """
  @spec spend(scope(), integer()) :: boolean()
  def spend(scope, id) do
    query!(
      scope,
      "UPDATE messages SET spent_at = (clock_timestamp() AT TIME ZONE 'UTC') " <>
        "WHERE workspace_id = $W AND id = $1 AND kind = 'approval' AND approval_state = 'approved' " <>
        "AND answered_role = 'owner' AND spent_at IS NULL",
      [id]
    ).num_rows == 1
  end

  @doc """
  Withdraw a pending card, once: the update only matches while the state
  is `pending`, so of a withdrawal and an answer at once only one writes.
  True when this call wrote it.
  """
  @spec withdraw(scope(), integer()) :: boolean()
  def withdraw(scope, id) when is_integer(id) do
    query!(
      scope,
      "UPDATE messages SET approval_state = 'withdrawn', withdrawn_at = (clock_timestamp() AT TIME ZONE 'UTC') " <>
        "WHERE workspace_id = $W AND id = $1 AND kind = 'approval' AND approval_state = 'pending'",
      [id]
    ).num_rows == 1
  end

  @doc "Whether a card of this workspace has carried `ref` (in any state: a ref is retired for good)."
  @spec card_ref_taken?(scope(), String.t()) :: boolean()
  def card_ref_taken?(scope, ref) do
    query!(scope, "SELECT 1 FROM messages WHERE workspace_id = $W AND approval_ref = $1", [ref]).num_rows > 0
  end
end
