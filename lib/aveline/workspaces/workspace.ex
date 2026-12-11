defmodule Aveline.Workspaces.Workspace do
  @moduledoc "The `workspaces` row: one project, at `/w/<slug>`. The slug never changes."
  use Ecto.Schema

  @primary_key {:id, :binary_id, autogenerate: true}
  schema "workspaces" do
    field :slug, :string
    field :name, :string
    field :created_by, :binary_id
    field :deleted_at, :utc_datetime_usec
    timestamps(type: :utc_datetime_usec)
  end

  @type t :: %__MODULE__{}
end
