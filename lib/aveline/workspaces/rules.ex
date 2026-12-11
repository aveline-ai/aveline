defmodule Aveline.Workspaces.Rules do
  @moduledoc """
  Pure: data in, data out. What a workspace may be called and where it
  lives, and who may enter one.

    * **The slug** is the workspace's address (`/w/<slug>`), v1's rule:
      `[a-z0-9][a-z0-9-]*`, 1 to 60 characters, derived from the name when
      none is typed, and never changed once given (the database refuses).
    * **The name** is what people read: trimmed, 1 to 80 characters,
      printable.
    * **A member enters**; anyone else (signed out, not a member) meets the
      unknown answer (`AvelineWeb.Unknown`), never a refusal that says a
      workspace is there.
  """

  alias Aveline.Workspaces.NewWorkspace

  @type role :: :owner | :member
  @type refusal :: :name_blank | :name_too_long | :name_unprintable | :slug_invalid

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
