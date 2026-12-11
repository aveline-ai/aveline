defmodule Aveline.Accounts.User do
  @moduledoc """
  The `users` row: an account is an email address and the username it
  goes by. No password, so nothing to reset or leak.
  """
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "users" do
    field :email, :string
    field :username, :string
    field :last_login_at, :utc_datetime_usec
    timestamps(updated_at: false, type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
