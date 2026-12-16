defmodule Aveline.Photos do
  @moduledoc """
  The doors of a person's photo (docs/api.md, "A person's photo"),
  people's alone (no agent door), each `parse -> load -> decide -> write
  -> render`: deciding through `Aveline.Photos.Rules` (pure), a refusal as
  data (`Aveline.Photos.Refusal`, which the controller renders):

      POST   /papi/me/photo                                         set one's own (the JPEG is the body)
      DELETE /papi/me/photo                                         remove one's own
      GET    /papi/me/photo/<version>                               one's own image
      GET    /papi/workspaces/<slug>/people/<user>/photo/<version>  the image of someone in the workspace

  The bytes live where every file's do (`Aveline.Files`). A photo is
  served only under the version it has now, so a replaced photo's address
  names nothing. Every change tells the open pages of every workspace the
  person is in (the lobby's `activity`, `kind: "photo"`).
  """

  require Logger

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Accounts.Reader
  alias Aveline.Chat.{Limiter, Member, Scope}
  alias Aveline.Chat.Store.Broadcasts
  alias Aveline.Files.Setting
  alias Aveline.Photos.{Refusal, Rules, Store}

  @typedoc "A door's answer: the JSON, or a refusal as data (`Refusal.render/1` says it)."
  @type answer :: {:ok, String.t()} | {:error, Refusal.t()}

  @doc "How many times a minute one account may change its photo (a set or a remove, refused ones too)."
  @spec changes_per_minute() :: pos_integer()
  def changes_per_minute, do: 10

  @doc "How many photos one account may read a minute (a browser keeps each for good)."
  @spec reads_per_minute() :: pos_integer()
  def reads_per_minute, do: 600

  @doc "The version of the account's photo, or nil: what its own pages are told."
  @spec version(Ecto.UUID.t()) :: pos_integer() | nil
  defdelegate version(user_id), to: Store

  @doc """
  Whether the account may change its photo now: one of its minute spent.
  Asked before a byte of the body is read (`AvelineWeb.Api.PhotoController`).
  """
  @spec admit(Reader.t()) :: :ok | {:error, Refusal.t()}
  def admit(%Reader{user_id: user_id}), do: allow("photo_change:" <> user_id <> ":minute", changes_per_minute())

  @doc """
  `POST /papi/me/photo`: the account's photo is the one in `bytes`, as it
  is rebuilt (`Aveline.Photos.Jpeg`). When the bucket does not take it,
  nothing has changed.
  """
  @spec set_json(Reader.t(), binary(), Setting.t(), DateTime.t()) :: answer()
  def set_json(%Reader{user_id: user_id}, bytes, %Setting{} = setting, now) do
    with {:ok, upload} <- Rules.check(bytes),
         {:ok, {version, dropped}} <-
           Aveline.Files.keep(setting, {:account, user_id}, [upload], fn [placed] -> Store.set(user_id, placed, now) end) do
      tell(user_id)
      Aveline.Files.forget(setting, dropped)
      {:ok, ok([{"photo", version}])}
    end
  end

  @doc "`DELETE /papi/me/photo`: no photo. `removed` says whether there was one."
  @spec remove_json(Reader.t(), Setting.t()) :: answer()
  def remove_json(%Reader{user_id: user_id}, %Setting{} = setting) do
    with {:ok, {removed?, dropped}} <- Store.remove(user_id) do
      if removed?, do: tell(user_id)
      Aveline.Files.forget(setting, dropped)
      {:ok, ok([{"photo", nil}, {"removed", removed?}])}
    end
  end

  @doc "`GET /papi/me/photo/<version>`: one's own, only under the version it has now."
  @spec own_image(Reader.t(), term(), Setting.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def own_image(%Reader{user_id: user_id}, raw_version, %Setting{} = setting) do
    with {:ok, version} <- Rules.parse_version(raw_version),
         :ok <- may_read(user_id) do
      load(setting, fn -> Store.own(user_id, version) end)
    end
  end

  @doc "`GET .../people/<user>/photo/<version>`: of someone in this workspace now, under the version it has now."
  @spec image(Scope.t(), Member.t(), term(), term(), Setting.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def image(%Scope{} = scope, %Member{user_id: reader}, raw_person, raw_version, %Setting{} = setting) do
    with {:ok, person} <- Rules.parse_person(raw_person),
         {:ok, version} <- Rules.parse_version(raw_version),
         :ok <- may_read(reader) do
      load(setting, fn -> Store.in_workspace(scope, person, version) end)
    end
  end

  # The photo's bytes, its row found by `find`. A change that lands between
  # the row's read and the bucket's deletes the object: the bucket has
  # none, and that is a version that is the photo no longer (the unknown
  # answer), not a fault. When the row is there still, the bucket has lost
  # it: the same answer, and the operator is told. Anything else the bucket
  # says raises (`Aveline.Files.load/2`).
  defp load(setting, find) do
    case find.() do
      nil -> {:error, :not_found}
      stored -> fetched(setting, stored, find)
    end
  end

  defp fetched(setting, stored, find) do
    case Aveline.Files.fetch(setting, stored) do
      {:ok, loaded} ->
        {:ok, loaded}

      {:error, :not_found} ->
        if find.() != nil, do: Logger.warning("photos: #{stored.object_key} is not in the bucket, and its row names it")
        {:error, :not_found}

      {:error, _} ->
        {:ok, Aveline.Files.load(setting, stored)}
    end
  end

  # Every open page that shows this person learns their photo now (a
  # version, never bytes).
  defp tell(user_id) do
    Store.telling(user_id, fn version, scopes ->
      line = object([{"kind", "photo"}, {"user_id", user_id}, {"photo", version}])
      Enum.each(scopes, &Broadcasts.announce(&1, {:lobby, line}))
    end)
  end

  defp may_read(user_id), do: allow("photo_read:" <> user_id <> ":minute", reads_per_minute())

  defp allow(key, per_minute) do
    case Limiter.allow([{key, per_minute, 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:rate_limited, max(retry_after_s, 1)}}
    end
  end
end
