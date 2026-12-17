defmodule Aveline.Accounts.Users do
  @moduledoc """
  The store of accounts (`users`). Decides nothing: which names to try is
  `Aveline.Accounts.UsernameRules`, whether an address may become an
  account is `Aveline.SignIn.Rules`.
  """
  import Ecto.Query

  alias Aveline.Accounts.{User, UsernameRules}
  alias Aveline.Repo

  @doc "The account for this address, or nil."
  @spec by_email(String.t()) :: User.t() | nil
  def by_email(email), do: Repo.one(from(u in User, where: u.email == ^email))

  @doc "One account by id, or nil."
  @spec get(Ecto.UUID.t()) :: User.t() | nil
  def get(id), do: Repo.get(User, id)

  @doc "One account by username (any case), or nil."
  @spec by_username(String.t()) :: User.t() | nil
  def by_username(name), do: Repo.one(from(u in User, where: u.username == ^name))

  @doc """
  Make the account for this address, named at once with the first free
  candidate (`UsernameRules.candidates_for/1` on a fresh id). Each try is
  one `INSERT ... ON CONFLICT DO NOTHING`; when nothing was written and the
  address now has an account (two sign-ins racing), that account is the
  answer, not a new one: `{:existing, user}`.
  """
  @spec create_named(String.t(), DateTime.t()) :: {:created, User.t()} | {:existing, User.t()}
  def create_named(email, now) do
    id = Ecto.UUID.generate()

    Enum.reduce_while(UsernameRules.candidates_for(id), nil, fn name, nil ->
      row = %{id: id, email: email, username: name, last_login_at: now, inserted_at: now}

      # insert_all says how many rows it wrote: a conflict on the email or
      # the username writes none (a struct insert would hand back the id
      # it was given either way).
      case Repo.insert_all(User, [row], on_conflict: :nothing) do
        {1, _} ->
          {:halt, {:created, get(id)}}

        {0, _} ->
          case by_email(email) do
            %User{} = user -> {:halt, {:existing, user}}
            nil -> {:cont, nil}
          end
      end
    end)
  end

  @doc "A sign-in to this account happened at `now`."
  @spec touch_login(Ecto.UUID.t(), DateTime.t()) :: :ok
  def touch_login(id, now) do
    Repo.update_all(from(u in User, where: u.id == ^id), set: [last_login_at: now])
    :ok
  end

  @doc "The time zone an account's browser last said, or nil."
  @spec zone(Ecto.UUID.t()) :: String.t() | nil
  def zone(id), do: Repo.one(from(u in User, where: u.id == ^id, select: u.zone))

  @doc "Keep this account's time zone: whether it was another before."
  @spec set_zone(Ecto.UUID.t(), String.t()) :: :changed | :same
  def set_zone(id, zone) do
    other = from(u in User, where: u.id == ^id and (is_nil(u.zone) or u.zone != ^zone))

    case Repo.update_all(other, set: [zone: zone]) do
      {0, _} -> :same
      {_, _} -> :changed
    end
  end

  @doc "Give this account that username, unless another has it (any case)."
  @spec claim_username(Ecto.UUID.t(), String.t()) :: :ok | {:error, :username_taken}
  def claim_username(id, name) do
    taken? = Repo.exists?(from(u in User, where: u.username == ^name and u.id != ^id))

    if taken? do
      {:error, :username_taken}
    else
      Repo.update_all(from(u in User, where: u.id == ^id), set: [username: name])
      :ok
    end
  rescue
    error in Postgrex.Error ->
      case error.postgres do
        %{code: :unique_violation} -> {:error, :username_taken}
        _ -> reraise error, __STACKTRACE__
      end
  end
end
