defmodule Aveline.Accounts.Sessions do
  @moduledoc """
  The store of signed-in browsers (`sessions`). The cookie holds a random
  token; this table holds its sha256 and is the truth. Whether a row is
  still someone is `Aveline.Accounts.SessionRules`; this only reads and
  writes rows.
  """
  import Ecto.Query

  alias Aveline.Accounts.{Reader, Session, SessionRules, SessionTimes, User}
  alias Aveline.Repo

  @doc "A new signed-in browser for this account at `now`."
  @spec create(Ecto.UUID.t(), binary(), DateTime.t()) :: :ok
  def create(user_id, token_hash, now) do
    Repo.insert!(%Session{
      user_id: user_id,
      token_hash: token_hash,
      expires_at: DateTime.add(now, SessionRules.lifetime_s(), :second),
      last_seen_at: now,
      inserted_at: now
    })

    :ok
  end

  @doc "The account a session token names and its row's times, whatever state it is in; nil for none."
  @spec lookup(binary()) :: {Reader.t(), SessionTimes.t()} | nil
  def lookup(token_hash) do
    Repo.one(
      from(s in Session,
        join: u in User,
        on: u.id == s.user_id,
        where: s.token_hash == ^token_hash,
        select:
          {%Reader{user_id: u.id, email: u.email, username: u.username, session_id: s.id},
           %SessionTimes{id: s.id, expires_at: s.expires_at, revoked_at: s.revoked_at, last_seen_at: s.last_seen_at}}
      )
    )
  end

  @doc "This session was used at `now`."
  @spec touch(Ecto.UUID.t(), DateTime.t()) :: :ok
  def touch(id, now) do
    Repo.update_all(from(s in Session, where: s.id == ^id), set: [last_seen_at: now])
    :ok
  end

  @doc "This session ends at `now`: its cookie is nobody from here on."
  @spec revoke(binary(), DateTime.t()) :: :ok
  def revoke(token_hash, now) do
    Repo.update_all(from(s in Session, where: s.token_hash == ^token_hash and is_nil(s.revoked_at)),
      set: [revoked_at: now]
    )

    :ok
  end

  @doc "Every session of this account ends at `now` (Log out everywhere)."
  @spec revoke_all(Ecto.UUID.t(), DateTime.t()) :: :ok
  def revoke_all(user_id, now) do
    Repo.update_all(from(s in Session, where: s.user_id == ^user_id and is_nil(s.revoked_at)), set: [revoked_at: now])
    :ok
  end

  @doc "Delete at most `limit` sessions revoked, expired or idle a month before `now`."
  @spec sweep(DateTime.t(), pos_integer()) :: non_neg_integer()
  def sweep(now, limit) do
    cutoff = DateTime.add(now, -30 * 86_400, :second)
    idle_cutoff = DateTime.add(cutoff, -SessionRules.idle_s(), :second)

    dead =
      from(s in Session,
        where: s.revoked_at < ^cutoff or s.expires_at < ^cutoff or s.last_seen_at < ^idle_cutoff,
        limit: ^limit,
        select: s.id
      )

    {count, _} = Repo.delete_all(from(s in Session, where: s.id in subquery(dead)))
    count
  end
end
