defmodule Aveline.Workspaces.LogoDoors do
  @moduledoc """
  The doors of a workspace's logo (docs/api.md, "A workspace's logo"),
  people's alone (no agent door), each `parse -> load -> decide -> write
  -> render`: parsing and deciding through
  `Aveline.Workspaces.LogoRules` (pure), a refusal as data
  (`Aveline.Workspaces.LogoRefusal`, which the controller renders):

      GET    /papi/workspaces/<slug>/logo             any member: its version, who changed it last
      POST   /papi/workspaces/<slug>/logo             owners: set it (multipart, one file `logo`)
      DELETE /papi/workspaces/<slug>/logo             owners: remove it
      GET    /papi/workspaces/<slug>/logo/<version>   any member: the image

  The bytes live where every file's do (`Aveline.Files`). The image is
  served only under the version that is the logo now, so a replaced
  logo's address names nothing. Every change tells the workspace's open
  pages (the lobby's `activity`, `kind: "logo"`).
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Chat.{Limiter, Member, Scope}
  alias Aveline.Chat.Store.Broadcasts
  alias Aveline.Files.Setting
  alias Aveline.Workspaces.{LogoChange, LogoRefusal, LogoRules, Logos}

  @typedoc "A door's answer: the JSON, or a refusal as data (`LogoRefusal.render/1` says it)."
  @type answer :: {:ok, String.t()} | {:error, LogoRefusal.t()}

  @doc "How many logo images one account may read a minute (each up to 6 MB read into memory)."
  @spec reads_per_minute() :: pos_integer()
  def reads_per_minute, do: 120

  @doc "How many times a minute one account may remove a logo."
  @spec removes_per_minute() :: pos_integer()
  def removes_per_minute, do: 30

  @doc "`GET .../logo`: `{logo: version | null, change: {kind, by, role, at_ms} | null}`."
  @spec facts_json(Scope.t(), Member.t()) :: answer()
  def facts_json(%Scope{} = scope, %Member{role: role}) do
    with :ok <- LogoRules.may(role, :read) do
      {:ok, said(Logos.latest(scope))}
    end
  end

  @doc """
  `POST .../logo`: an owner sets the logo to the one file sent. `sizes`
  are the uploaded files' sizes on disk and `read` gives the one file's
  bytes: nothing is read before the role and the size have passed. The
  role the door saw is asked first, and the role held at the write again
  (`Logos.set/4`): whoever stopped being an owner while the body
  arrived sets nothing, and the object put for them is deleted
  (`Aveline.Files.keep/4`, as on any refusal).
  """
  @spec set_json(Scope.t(), Member.t(), [non_neg_integer()], (-> binary()), Setting.t(), DateTime.t()) :: answer()
  def set_json(%Scope{} = scope, %Member{user_id: user_id, role: role}, sizes, read, %Setting{} = setting, now) do
    with :ok <- LogoRules.may(role, :set),
         :ok <- LogoRules.check_sizes(sizes),
         {:ok, upload} <- LogoRules.check_image(read.()),
         {:ok, {change, dropped}} <-
           Aveline.Files.keep(setting, scope, [upload], fn [placed] -> Logos.set(scope, placed, user_id, now) end) do
      Aveline.Files.forget(setting, dropped)
      tell(scope, change)
      {:ok, said(change)}
    end
  end

  @doc "`DELETE .../logo`: an owner removes the logo. `removed` says whether there was one."
  @spec remove_json(Scope.t(), Member.t(), Setting.t(), DateTime.t()) :: answer()
  def remove_json(%Scope{} = scope, %Member{user_id: user_id, role: role}, %Setting{} = setting, now) do
    with :ok <- LogoRules.may(role, :remove),
         :ok <- allow("logo_remove:" <> user_id <> ":minute", removes_per_minute()) do
      case Logos.remove(scope, user_id, now) do
        {:error, reason} ->
          {:error, reason}

        {:ok, :unchanged} ->
          {:ok, ok([{"logo", nil}, {"change", change_json(Logos.latest(scope))}, {"removed", false}])}

        {:ok, {change, dropped}} ->
          Aveline.Files.forget(setting, dropped)
          tell(scope, change)
          {:ok, ok([{"logo", nil}, {"change", change_json(change)}, {"removed", true}])}
      end
    end
  end

  @doc "`GET .../logo/<version>`: the logo's image, only under the version it has now. `{:ok, stored}` with its bytes."
  @spec image(Scope.t(), Member.t(), term(), Setting.t()) :: {:ok, map()} | {:error, LogoRefusal.t()}
  def image(%Scope{} = scope, %Member{user_id: user_id, role: role}, raw_version, %Setting{} = setting) do
    with :ok <- LogoRules.may(role, :read),
         {:ok, version} <- LogoRules.parse_version(raw_version),
         :ok <- allow("logo_read:" <> user_id <> ":minute", reads_per_minute()),
         :ok <- LogoRules.decide_read(Logos.latest(scope), version),
         %{} = stored <- Logos.file(scope, version) || {:error, :not_found} do
      load(setting, stored)
    end
  end

  # The file's bytes. A set or a remove that lands between the row's read
  # and the bucket's deletes the object: the bucket has none, and that is
  # a version that is the logo no longer (the unknown answer), not a
  # fault. Anything else the bucket says is the operator's to see
  # (`Aveline.Files.load/2` raises).
  defp load(setting, stored) do
    case Aveline.Files.fetch(setting, stored) do
      {:ok, loaded} -> {:ok, loaded}
      {:error, :not_found} -> {:error, :not_found}
      {:error, _} -> {:ok, Aveline.Files.load(setting, stored)}
    end
  end

  # ---------- Plumbing ----------

  defp said(latest), do: ok([{"logo", LogoRules.current(latest)}, {"change", change_json(latest)}])

  defp change_json(nil), do: nil

  defp change_json(%LogoChange{} = c) do
    object([
      {"kind", Atom.to_string(c.kind)},
      {"by", c.actor && object([{"id", c.actor.id}, {"name", c.actor.name}])},
      {"role", Atom.to_string(c.role)},
      {"at_ms", DateTime.to_unix(c.at, :millisecond)}
    ])
  end

  # Every open page of the workspace learns the logo now (a version, never bytes).
  defp tell(scope, change),
    do: Broadcasts.announce(scope, {:lobby, object([{"kind", "logo"}, {"logo", LogoRules.current(change)}])})

  defp allow(key, per_minute) do
    case Limiter.allow([{key, per_minute, 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:rate_limited, max(retry_after_s, 1)}}
    end
  end
end
