defmodule Aveline.Workspaces do
  @moduledoc """
  The workspace doors (docs/api.md), `parse -> load -> decide -> write`:

      create  {name, slug?}   a new workspace; its creator is its owner
      places                  the reader's workspaces, with their roles
      set_default {slug}      the reader's default workspace (null: none)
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

  @doc """
  `POST /papi/me/default-workspace {slug}`: the reader's default
  workspace, the one a fresh load of `/` opens (`{slug: null}`: none).
  Only a workspace they hold a role in right now; any other slug is
  `:not_found`, as an address that names nothing. Their places after it.
  """
  @spec set_default(Reader.t() | nil, term(), DateTime.t()) ::
          {:ok, [Place.t()]} | {:error, :signed_out | :not_found | :default_rate}
  def set_default(nil, _params, _now), do: {:error, :signed_out}

  def set_default(%Reader{user_id: user_id}, params, now) do
    with {:ok, wish} <- Rules.parse_default(params),
         :allowed <- default_rate(Aveline.Limiter.reserve([Rules.default_bucket(user_id)], DateTime.to_unix(now))),
         held = Enum.map(Store.places_for(user_id), &{&1.slug, &1.id}),
         {:ok, workspace_id} <- Rules.decide_default(wish, held) do
      :ok = Store.set_default(user_id, workspace_id)
      {:ok, Store.places_for(user_id)}
    end
  end

  defp default_rate(:allowed), do: :allowed
  defp default_rate(:limited), do: {:error, :default_rate}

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
