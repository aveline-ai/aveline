defmodule Aveline.Accounts do
  @moduledoc """
  The Accounts context.

  Users are not soft-deleted in v0; they're a foundational table referenced
  everywhere. `base_query/0` is provided for shape consistency with other
  contexts.
  """

  import Ecto.Query
  alias Aveline.Accounts.User
  alias Aveline.Repo
  alias Aveline.Tokens
  alias Aveline.Workspaces
  alias Ecto.Multi

  def base_query, do: from(u in User)

  def get_user(id) when is_binary(id), do: Repo.get(User, id)
  def get_user(_), do: nil

  def get_user!(id), do: Repo.get!(User, id)

  def get_user_by_username(username) when is_binary(username) do
    Repo.get_by(User, username: username)
  end

  def get_user_by_email(email) when is_binary(email) do
    Repo.get_by(User, email: String.downcase(email))
  end

  def get_user_by_email(_), do: nil

  def create_user(attrs) do
    %User{}
    |> User.changeset(normalize_email(attrs))
    |> Repo.insert()
  end

  def upsert_user_by_email(attrs) do
    attrs = normalize_email(attrs)

    case get_user_by_email(attrs["email"] || attrs[:email]) do
      nil -> create_user(attrs)
      user -> {:ok, user}
    end
  end

  defp normalize_email(attrs) when is_map(attrs) do
    cond do
      Map.has_key?(attrs, "email") and is_binary(attrs["email"]) and attrs["email"] != "" ->
        Map.put(attrs, "email", String.downcase(attrs["email"]))

      Map.has_key?(attrs, :email) and is_binary(attrs[:email]) and attrs[:email] != "" ->
        Map.put(attrs, :email, String.downcase(attrs[:email]))

      true ->
        attrs
    end
  end

  @doc """
  Whether this instance lets a new account be created. `kind` is
  `:invite` for a signup carrying a workspace invite code, `:plain`
  otherwise (a new user with a new workspace). See
  `Aveline.Config.signup_mode/0`.
  """
  def signup_allowed?(kind), do: signup_allowed?(Aveline.Config.signup_mode(), kind)

  def signup_allowed?(:open, _kind), do: true
  def signup_allowed?(:invite, :invite), do: true
  def signup_allowed?(_mode, _kind), do: false

  @doc """
  Single-shot signup. Creates the user, a personal workspace, the
  workspace membership, and mints an initial API token — all in one
  transaction. Returns `{:ok, %{user, workspace, token: plaintext}}` or
  `{:error, %Ecto.Changeset{}}` if the username is taken / invalid, or
  `{:error, :signup_closed}` if this instance's signup mode refuses it
  (in `:invite` mode an invite code must also resolve to a live invite).

  The plaintext token is returned ONCE and never reconstructible
  afterwards. The caller is responsible for showing it to the user.
  """
  def signup(attrs) when is_map(attrs) do
    invite_code = Map.get(attrs, :invite_code) || Map.get(attrs, "invite_code")
    kind = if invite_code in [nil, ""], do: :plain, else: :invite

    allowed =
      signup_allowed?(kind) and
        (kind == :plain or Aveline.Config.signup_mode() == :open or
           Workspaces.get_active_invite_by_code(invite_code) != nil)

    if allowed, do: do_signup(attrs, invite_code), else: {:error, :signup_closed}
  end

  defp do_signup(attrs, invite_code) do
    normalized = normalize_signup_attrs(attrs)
    workspace_name = Map.get(attrs, :workspace_name) || Map.get(attrs, "workspace_name")
    template = Map.get(attrs, :template) || Map.get(attrs, "template")

    Multi.new()
    |> Multi.insert(:user, User.changeset(%User{}, normalized))
    |> Multi.run(:workspace, fn _repo, %{user: user} ->
      # If signing up via invite, skip creating a personal workspace —
      # they'll just join the inviting one in :invite_join below.
      cond do
        invite_code in [nil, ""] and is_binary(workspace_name) and String.trim(workspace_name) != "" ->
          name = String.trim(workspace_name)
          slug = Aveline.Slug.derive(name)

          if slug in [nil, ""] do
            {:error, "could not derive workspace slug from name"}
          else
            Workspaces.create_workspace(%{
              "slug" => slug,
              "name" => name,
              "created_by_id" => user.id,
              "template" => template
            })
          end

        invite_code in [nil, ""] ->
          {:error, :workspace_name_required}

        true ->
          {:ok, nil}
      end
    end)
    |> Multi.run(:membership, fn _repo, %{user: user, workspace: ws} ->
      if ws, do: Workspaces.ensure_member(ws.id, user.id), else: {:ok, nil}
    end)
    |> Multi.run(:invite_join, fn _repo, %{user: user} ->
      case invite_code do
        nil ->
          {:ok, nil}

        "" ->
          {:ok, nil}

        code when is_binary(code) ->
          case Workspaces.get_active_invite_by_code(code) do
            nil ->
              {:ok, nil}

            invite ->
              {:ok, _} = Workspaces.ensure_member(invite.workspace_id, user.id)
              {:ok, invite.workspace}
          end
      end
    end)
    |> Multi.run(:token, fn _repo, %{user: user} ->
      preset = Map.get(attrs, :plaintext_token) || Map.get(attrs, "plaintext_token")

      result =
        if is_binary(preset) and preset != "" do
          Tokens.mint_with(preset, user.id, "initial signup token")
        else
          Tokens.mint(user.id, "initial signup token")
        end

      case result do
        {:ok, _t, plaintext} -> {:ok, plaintext}
        other -> other
      end
    end)
    |> Repo.transaction()
    |> case do
      {:ok, %{user: user, workspace: ws, invite_join: joined, token: plaintext}} ->
        {:ok, %{user: user, workspace: ws, joined_workspace: joined, token: plaintext}}

      {:error, _step, %Ecto.Changeset{} = cs, _changes} ->
        {:error, cs}

      {:error, _step, :workspace_name_required, _changes} ->
        {:error, :workspace_name_required}

      {:error, _step, other, _changes} ->
        {:error, other}
    end
  end

  defp normalize_signup_attrs(attrs) do
    attrs
    |> Map.new(fn {k, v} -> {to_string(k), v} end)
    |> Map.update("username", "", fn
      nil -> ""
      v when is_binary(v) -> v |> String.trim() |> String.downcase()
      v -> v
    end)
    |> Map.update("display_name", nil, fn
      nil -> nil
      "" -> nil
      v when is_binary(v) -> String.trim(v)
      v -> v
    end)
    |> normalize_email()
  end

  @doc """
  Returns the workspace slug we mint for a fresh user. Right now: their
  username. If it clashes (extremely unlikely since usernames are unique),
  Postgres will surface a constraint error in the Multi.
  """
  def workspace_slug_for(username) when is_binary(username), do: username
end
