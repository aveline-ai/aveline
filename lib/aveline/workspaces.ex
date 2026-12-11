defmodule Aveline.Workspaces do
  @moduledoc """
  The workspace doors (docs/api.md), `parse -> load -> decide -> write`:

      create  {name, slug?}   a new workspace; its creator is its owner
      places                  the reader's workspaces, with their roles
      enter   slug            the door every /w/<slug> page and
                              /papi/workspaces/<slug> request passes
  """
  alias Aveline.Accounts.Reader
  alias Aveline.Workspaces.{Place, Rules, Store}

  @spec create(Reader.t() | nil, map(), DateTime.t()) ::
          {:ok, Place.t()}
          | {:error, :signed_out | :slug_taken | :workspace_cap | :workspace_rate | Rules.refusal()}
  def create(nil, _params, _now), do: {:error, :signed_out}

  def create(%Reader{user_id: user_id}, params, now) do
    with {:ok, new} <- Rules.parse_new(params),
         :allowed <- rate(Aveline.Limiter.reserve([Rules.creation_bucket(user_id)], DateTime.to_unix(now))) do
      Store.create(new, user_id, now)
    end
  end

  defp rate(:allowed), do: :allowed
  defp rate(:limited), do: {:error, :workspace_rate}

  @spec places(Reader.t() | nil) :: [Place.t()]
  def places(nil), do: []
  def places(%Reader{user_id: user_id}), do: Store.places_for(user_id)

  @doc "An account's workspaces, by its id (a sign-in's answer, before a reader exists)."
  @spec places_of(Ecto.UUID.t()) :: [Place.t()]
  def places_of(user_id), do: Store.places_for(user_id)

  @doc """
  The door: the reader's place in the workspace at `slug`, or `:unknown`
  for a signed-out reader, a non-member and an address that names
  nothing alike.
  """
  @spec enter(String.t(), Reader.t() | nil) :: {:enter, Place.t()} | :unknown
  def enter(slug, reader) do
    {found, place} =
      if Rules.valid_slug?(slug) do
        case Store.lookup(slug, reader && reader.user_id) do
          {:found, place} -> {:found, place}
          :none -> {:none, nil}
        end
      else
        {:none, nil}
      end

    case Rules.door(found, place && place.role) do
      {:enter, _role} -> {:enter, place}
      :unknown -> :unknown
    end
  end
end
