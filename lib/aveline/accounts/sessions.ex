defmodule Aveline.Accounts.Sessions do
  @moduledoc """
  The store of signed-in browsers (`sessions`). The cookie holds a random
  token; this table holds its sha256 and is the truth: a revoked or
  expired row reads as nobody.
  """
  import Ecto.Query

  alias Aveline.Accounts.{Reader, Session, User}
  alias Aveline.Repo

  @lifetime_s 365 * 86_400

  @doc "A new signed-in browser for this account, good for a year from `now`."
  @spec create(Ecto.UUID.t(), binary(), DateTime.t()) :: :ok
  def create(user_id, token_hash, now) do
    Repo.insert!(%Session{
      user_id: user_id,
      token_hash: token_hash,
      expires_at: DateTime.add(now, @lifetime_s, :second),
      inserted_at: now
    })

    :ok
  end

  @doc "Who a session token names at `now`: its account, if the row is live."
  @spec reader(binary(), DateTime.t()) :: Reader.t() | nil
  def reader(token_hash, now) do
    Repo.one(
      from(s in Session,
        join: u in User,
        on: u.id == s.user_id,
        where: s.token_hash == ^token_hash and is_nil(s.revoked_at) and s.expires_at > ^now,
        select: %Reader{user_id: u.id, email: u.email, username: u.username, session_id: s.id}
      )
    )
  end

  @doc "This session ends at `now`: its cookie is nobody from here on."
  @spec revoke(binary(), DateTime.t()) :: :ok
  def revoke(token_hash, now) do
    Repo.update_all(from(s in Session, where: s.token_hash == ^token_hash and is_nil(s.revoked_at)),
      set: [revoked_at: now]
    )

    :ok
  end

  @doc "Delete at most `limit` sessions revoked or expired a month before `now`."
  @spec sweep(DateTime.t(), pos_integer()) :: non_neg_integer()
  def sweep(now, limit) do
    cutoff = DateTime.add(now, -30 * 86_400, :second)

    dead =
      from(s in Session,
        where: s.revoked_at < ^cutoff or s.expires_at < ^cutoff,
        limit: ^limit,
        select: s.id
      )

    {count, _} = Repo.delete_all(from(s in Session, where: s.id in subquery(dead)))
    count
  end
end
