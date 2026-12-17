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
    # The workspace `/` opens for this person; it applies only while they
    # hold a role there (`Aveline.Workspaces.Store.places_for/1`).
    field :default_workspace_id, :binary_id
    # Their time zone's name, as their browser last said it (`ZoneRules`);
    # nil while none has.
    field :zone, :string
    timestamps(updated_at: false, type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
