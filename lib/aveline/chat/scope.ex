defmodule Aveline.Chat.Scope do
  @moduledoc """
  The workspace a chat request is in: every store function takes it
  first, and every statement on a scoped table carries its
  `workspace_id` (docs/testing.md, "Tenancy"). Made only by the doors,
  from the workspace the slug names (`from_place/1`, `of/2`).
  """
  @enforce_keys [:workspace_id, :slug]
  defstruct [:workspace_id, :slug]

  @type t :: %__MODULE__{workspace_id: Ecto.UUID.t(), slug: String.t()}

  @doc "The scope of a place the workspace door let a reader into."
  @spec from_place(Aveline.Workspaces.Place.t()) :: t()
  def from_place(%Aveline.Workspaces.Place{id: id, slug: slug}), do: %__MODULE__{workspace_id: id, slug: slug}

  @spec of(Ecto.UUID.t(), String.t()) :: t()
  def of(workspace_id, slug), do: %__MODULE__{workspace_id: workspace_id, slug: slug}

  @doc "Where the workspace's people's API lives: `/papi/workspaces/<slug>`."
  @spec api_base(t()) :: String.t()
  def api_base(%__MODULE__{slug: slug}), do: "/papi/workspaces/" <> slug

  @doc "Where the workspace's page lives: `/w/<slug>`."
  @spec page_base(t()) :: String.t()
  def page_base(%__MODULE__{slug: slug}), do: "/w/" <> slug
end
