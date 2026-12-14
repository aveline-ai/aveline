defmodule Aveline.Workspaces.Rules do
  @moduledoc """
  Pure: data in, data out. What a workspace may be called and where it
  lives, and who may enter one.

    * **The slug** is the workspace's address (`/w/<slug>`), v1's rule:
      `[a-z0-9][a-z0-9-]*`, 1 to 60 characters, derived from the name when
      none is typed, and never changed once given (the database refuses).
    * **The name** is what people read: trimmed, 1 to 80 characters,
      printable.
    * **Limits**: an account makes at most 20 workspaces, 5 an hour.
    * **A default workspace** is a person's own: one they hold a role in
      now, or none; `/` opens it on a fresh load (`arrival/1`).
    * **A member enters**; anyone else (signed out, not a member) meets the
      unknown answer (`AvelineWeb.Unknown`), never a refusal that says a
      workspace is there.
  """

  alias Aveline.Workspaces.NewWorkspace

  @type role :: :owner | :member
  @type refusal :: :name_blank | :name_too_long | :name_unprintable | :slug_invalid

  @cap 20
  @per_hour 5

  @slug_max 60
  @name_max 80

  @doc """
  What `POST /papi/workspaces` was sent, parsed: a name, and a slug typed
  or derived from the name.
  """
  @spec parse_new(map()) :: {:ok, NewWorkspace.t()} | {:error, refusal()}
  def parse_new(params) when is_map(params) do
    with {:ok, name} <- parse_name(Map.get(params, "name")),
         {:ok, slug} <- parse_slug(Map.get(params, "slug"), name) do
      {:ok, %NewWorkspace{name: name, slug: slug}}
    end
  end

  @spec parse_name(term()) :: {:ok, String.t()} | {:error, refusal()}
  def parse_name(raw) when is_binary(raw) do
    name = String.trim(raw)

    cond do
      name == "" -> {:error, :name_blank}
      String.length(name) > @name_max -> {:error, :name_too_long}
      not Aveline.Accounts.UsernameRules.printable?(name) -> {:error, :name_unprintable}
      true -> {:ok, name}
    end
  end

  def parse_name(_raw), do: {:error, :name_blank}

  # A typed slug is checked as typed (lower-cased); none typed is derived.
  defp parse_slug(typed, name) when typed in [nil, ""], do: derive_slug(name)

  defp parse_slug(typed, _name) when is_binary(typed) do
    slug = typed |> String.trim() |> String.downcase()
    if valid_slug?(slug), do: {:ok, slug}, else: {:error, :slug_invalid}
  end

  defp parse_slug(_typed, _name), do: {:error, :slug_invalid}

  @doc """
  A slug from any text: lower case, every run of other characters one
  `-`, trimmed of `-`, at most 60. `{:error, :slug_invalid}` when nothing
  is left (a name of only emoji).
  """
  @spec derive_slug(String.t()) :: {:ok, String.t()} | {:error, :slug_invalid}
  def derive_slug(text) when is_binary(text) do
    derived =
      text
      |> String.downcase()
      |> String.replace(~r/[^a-z0-9]+/, "-")
      |> String.trim("-")
      |> String.slice(0, @slug_max)
      |> String.trim("-")

    if derived == "", do: {:error, :slug_invalid}, else: {:ok, derived}
  end

  @doc "Whether a string is a slug: `[a-z0-9][a-z0-9-]*`, 1 to 60."
  @spec valid_slug?(term()) :: boolean()
  def valid_slug?(slug) when is_binary(slug),
    do: String.length(slug) in 1..@slug_max and Regex.match?(~r/^[a-z0-9][a-z0-9-]*$/, slug)

  def valid_slug?(_slug), do: false

  @doc """
  How many workspaces one account may make (20), and how fast (5 an hour):
  a product's limits, refused in plain sentences, so one account cannot
  fill an instance.
  """
  @spec limits() :: %{cap: pos_integer(), per_hour: pos_integer()}
  def limits, do: %{cap: @cap, per_hour: @per_hour}

  @doc "The creation bucket for this account (`Aveline.Limiter`)."
  @spec creation_bucket(Ecto.UUID.t()) :: Aveline.Limiter.Bucket.t()
  def creation_bucket(user_id),
    do: %Aveline.Limiter.Bucket{key: "workspaces:create:" <> user_id, limit: @per_hour, window_s: 3_600}

  @doc "Whether an account that has made `count` live workspaces may make one more."
  @spec decide_create(non_neg_integer()) :: :create | {:error, :workspace_cap}
  def decide_create(count) when count < @cap, do: :create
  def decide_create(_count), do: {:error, :workspace_cap}

  @typedoc "What a person asks their default workspace to be: this slug's, or none."
  @type default_wish :: {:set, String.t()} | :clear

  @doc """
  What `POST /papi/me/default-workspace` was sent, parsed: `{slug: "..."}`
  names a workspace, `{slug: null}` clears the default. Anything else
  names nothing (`:not_found`, the unknown answer's reason).
  """
  @spec parse_default(term()) :: {:ok, default_wish()} | {:error, :not_found}
  def parse_default(%{"slug" => nil}), do: {:ok, :clear}

  def parse_default(%{"slug" => slug}) when is_binary(slug),
    do: if(valid_slug?(slug), do: {:ok, {:set, slug}}, else: {:error, :not_found})

  def parse_default(_params), do: {:error, :not_found}

  @doc """
  Whose id the default becomes: a workspace the person holds a role in
  right now (`held`: their places' `{slug, id}`), or none. A slug of a
  workspace they are not in reads exactly as one that names nothing.
  """
  @spec decide_default(default_wish(), [{String.t(), Ecto.UUID.t()}]) ::
          {:ok, Ecto.UUID.t() | nil} | {:error, :not_found}
  def decide_default(:clear, _held), do: {:ok, nil}

  def decide_default({:set, slug}, held) do
    case List.keyfind(held, slug, 0) do
      {^slug, id} -> {:ok, id}
      nil -> {:error, :not_found}
    end
  end

  @doc "The default-workspace bucket for this account: 30 changes a minute."
  @spec default_bucket(Ecto.UUID.t()) :: Aveline.Limiter.Bucket.t()
  def default_bucket(user_id),
    do: %Aveline.Limiter.Bucket{key: "workspaces:default:" <> user_id, limit: 30, window_s: 60}

  @doc """
  Where a fresh load of `/` goes: the reader's default workspace while
  they hold a role in it (`places` are exactly those), else nowhere (the
  list). A stale default (removed, left, the workspace deleted) is in no
  place, so it is ignored.
  """
  @spec arrival([%{slug: String.t(), default?: boolean()}]) :: {:open, String.t()} | :list
  def arrival(places) do
    case Enum.find(places, & &1.default?) do
      %{slug: slug} -> {:open, slug}
      nil -> :list
    end
  end

  @doc "A role as the database writes it, read back."
  @spec parse_role(String.t()) :: {:ok, role()} | {:error, :unknown_role}
  def parse_role("owner"), do: {:ok, :owner}
  def parse_role("member"), do: {:ok, :member}
  def parse_role(_other), do: {:error, :unknown_role}

  @doc "A role as the database and the wire write it."
  @spec role_name(role()) :: String.t()
  def role_name(:owner), do: "owner"
  def role_name(:member), do: "member"

  @doc """
  The workspace door: a reader with a role here enters as that role;
  anyone else, and an address that names no workspace, meets the same
  unknown answer.
  """
  @spec door(:found | :none, role() | nil) :: {:enter, role()} | :unknown
  def door(:found, role) when role in [:owner, :member], do: {:enter, role}
  def door(:found, nil), do: :unknown
  def door(:none, _role), do: :unknown
end
