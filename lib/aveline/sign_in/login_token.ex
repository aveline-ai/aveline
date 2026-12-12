defmodule Aveline.SignIn.LoginToken do
  @moduledoc """
  The `login_tokens` row: one sign-in in flight. Only hashes of its two
  secrets (the link's token, the six-digit code) and of the asking
  browser's key are stored.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "login_tokens" do
    field :email, :string
    field :token_hash, :binary
    field :code_hash, :binary
    field :browser_hash, :binary
    field :next, :string
    field :may_create, :boolean, default: false
    field :invite_id, :binary_id
    field :expires_at, :utc_datetime_usec
    field :consumed_at, :utc_datetime_usec
    field :attempts, :integer, default: 0
    timestamps(updated_at: false, type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
