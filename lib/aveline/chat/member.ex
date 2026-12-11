defmodule Aveline.Chat.Member do
  @moduledoc """
  A person at the chat's people's doors: the signed-in account and its
  role in this workspace, as the workspace door read them from
  `memberships` for this request (never from anything the request says).
  """
  @enforce_keys [:user_id, :role]
  defstruct [:user_id, :role]

  @type t :: %__MODULE__{user_id: Ecto.UUID.t(), role: Aveline.Workspaces.Rules.role()}
end
