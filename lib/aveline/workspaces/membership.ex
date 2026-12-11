defmodule Aveline.Workspaces.Membership do
  @moduledoc "The `memberships` row: one person's role (owner or member) in one workspace."
  use Ecto.Schema

  @primary_key false
  schema "memberships" do
    field :workspace_id, :binary_id, primary_key: true
    field :user_id, :binary_id, primary_key: true
    field :role, :string
    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
