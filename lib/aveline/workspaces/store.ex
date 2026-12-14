defmodule Aveline.Workspaces.Store do
  @moduledoc """
  The store of workspaces and who holds a role in each (`workspaces`,
  `memberships`). Decides nothing: the names, the slug and the door are
  `Aveline.Workspaces.Rules`. Speaks `Aveline.Workspaces.Place`, never an
  Ecto struct, to the doors.
  """
  import Ecto.Query

  alias Aveline.Accounts.User
  alias Aveline.Repo
  alias Aveline.Workspaces.{Membership, NewWorkspace, Place, Rules, Workspace}

  @doc """
  Make the workspace and make its creator its owner, in one transaction.
  The account's row is locked first and its live workspaces counted, so
  two requests at once cannot pass the cap (`Rules.decide_create/1`).
  `{:error, :slug_taken}` when the address is someone else's already
  (the unique index decides a race).
  """
  @spec create(NewWorkspace.t(), Ecto.UUID.t(), DateTime.t()) ::
          {:ok, Place.t()} | {:error, :slug_taken | :workspace_cap}
  def create(%NewWorkspace{name: name, slug: slug}, user_id, now) do
    Repo.transaction(fn ->
      Repo.one!(from(u in User, where: u.id == ^user_id, select: u.id, lock: "FOR UPDATE"))
      made = Repo.aggregate(from(w in Workspace, where: w.created_by == ^user_id and is_nil(w.deleted_at)), :count)

      case Rules.decide_create(made) do
        :create -> :ok
        {:error, :workspace_cap} -> Repo.rollback(:workspace_cap)
      end

      workspace =
        %Workspace{slug: slug, name: name, created_by: user_id, inserted_at: now, updated_at: now}
        |> Ecto.Changeset.change()
        |> Ecto.Changeset.unique_constraint(:slug, name: :workspaces_slug_index)
        |> Repo.insert()

      case workspace do
        {:ok, %Workspace{} = row} ->
          Repo.insert!(%Membership{
            workspace_id: row.id,
            user_id: user_id,
            role: Rules.role_name(:owner),
            inserted_at: now,
            updated_at: now
          })

          %Place{id: row.id, slug: row.slug, name: row.name, role: :owner, logo: nil, default?: false}

        {:error, _changeset} ->
          Repo.rollback(:slug_taken)
      end
    end)
  end

  @doc "Every workspace this account holds a role in, by name."
  @spec places_for(Ecto.UUID.t()) :: [Place.t()]
  def places_for(user_id) do
    from(w in Workspace,
      join: m in Membership,
      on: m.workspace_id == w.id,
      join: u in User,
      on: u.id == m.user_id,
      where: m.user_id == ^user_id and is_nil(w.deleted_at),
      order_by: [asc: fragment("lower(?)", w.name), asc: w.slug],
      select:
        {w.id, w.slug, w.name, m.role,
         fragment(
           "(SELECT l.file_id FROM workspace_logos l WHERE l.workspace_id = ? ORDER BY l.id DESC LIMIT 1)",
           w.id
         ), u.default_workspace_id == w.id}
    )
    |> Repo.all()
    |> Enum.map(&to_place/1)
  end

  @doc """
  What the door needs, in one read: whether `slug` names a live
  workspace, and the reader's role there (nil for none, or for nobody
  signed in). Returns the place when the reader holds a role.
  """
  @spec lookup(String.t(), Ecto.UUID.t() | nil) :: {:found, Place.t() | nil} | :none
  def lookup(slug, nil) do
    live? = Repo.exists?(from(w in Workspace, where: w.slug == ^slug and is_nil(w.deleted_at)))
    if live?, do: {:found, nil}, else: :none
  end

  def lookup(slug, user_id) do
    row =
      from(w in Workspace,
        left_join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        left_join: u in User,
        on: u.id == m.user_id,
        where: w.slug == ^slug and is_nil(w.deleted_at),
        select:
          {w.id, w.slug, w.name, m.role,
           fragment(
             "(SELECT l.file_id FROM workspace_logos l WHERE l.workspace_id = ? ORDER BY l.id DESC LIMIT 1)",
             w.id
           ), u.default_workspace_id == w.id}
      )
      |> Repo.one()

    case row do
      nil -> :none
      {_id, _slug, _name, nil, _logo, _default} -> {:found, nil}
      found -> {:found, to_place(found)}
    end
  end

  @doc """
  A live workspace's place for an account, by the workspace's id (the
  socket's topics name workspaces by id): the place when the account
  holds a role there, else `:none`.
  """
  @spec place_by_id(Ecto.UUID.t(), Ecto.UUID.t()) :: {:found, Place.t()} | :none
  def place_by_id(workspace_id, user_id) do
    row =
      from(w in Workspace,
        join: m in Membership,
        on: m.workspace_id == w.id and m.user_id == ^user_id,
        join: u in User,
        on: u.id == m.user_id,
        where: w.id == ^workspace_id and is_nil(w.deleted_at),
        select:
          {w.id, w.slug, w.name, m.role,
           fragment(
             "(SELECT l.file_id FROM workspace_logos l WHERE l.workspace_id = ? ORDER BY l.id DESC LIMIT 1)",
             w.id
           ), u.default_workspace_id == w.id}
      )
      |> Repo.one()

    case row do
      nil -> :none
      found -> {:found, to_place(found)}
    end
  end

  @doc """
  The account's default workspace is `workspace_id` now (nil: none). The
  door has decided it names a workspace the account holds a role in.
  """
  @spec set_default(Ecto.UUID.t(), Ecto.UUID.t() | nil) :: :ok
  def set_default(user_id, workspace_id) do
    {_n, _} = Repo.update_all(from(u in User, where: u.id == ^user_id), set: [default_workspace_id: workspace_id])
    :ok
  end

  # The logo is the newest change's file (a removal names none); the
  # default is the account's own column, read only beside its membership.
  defp to_place({id, slug, name, role, logo, default}) do
    {:ok, role} = Rules.parse_role(role)
    %Place{id: id, slug: slug, name: name, role: role, logo: logo, default?: default == true}
  end
end
