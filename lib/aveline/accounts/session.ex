defmodule Aveline.Accounts.Session do
  @moduledoc """
  The `sessions` row: one signed-in browser. Its cookie holds a random
  token whose sha256 is `token_hash`; the row is the truth, so a revoked
  or expired row is nobody whatever the cookie says.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "sessions" do
    field :user_id, :binary_id
    field :token_hash, :binary
    field :expires_at, :utc_datetime_usec
    field :revoked_at, :utc_datetime_usec
    field :last_seen_at, :utc_datetime_usec
    timestamps(updated_at: false, type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
