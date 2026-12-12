defmodule Aveline.SignIn.LoginTokens do
  @moduledoc """
  The store of sign-ins in flight (`login_tokens`). It decides nothing
  (`Aveline.SignIn.Rules` does) and guarantees three things:

    * only hashes are written: a token, a code and a browser key never
      reach the database or a log line;
    * spending a token is one statement, so of two opens exactly one wins;
    * a code is checked only against a live row for that address *and
      that browser*, in constant time, under a row lock.
  """
  import Ecto.Query

  alias Aveline.Repo
  alias Aveline.SignIn.{LoginToken, Pending, Rules}

  @type issue :: %{
          required(:email) => String.t(),
          required(:token_hash) => binary(),
          required(:code_hash) => binary() | nil,
          required(:browser_hash) => binary() | nil,
          required(:next) => String.t() | nil,
          required(:may_create) => boolean(),
          optional(:invite_id) => Ecto.UUID.t() | nil,
          required(:now) => DateTime.t()
        }

  @doc "Write a sign-in in flight, good for `Rules.ttl_s/0` from `now`."
  @spec issue(issue()) :: :ok
  def issue(%{now: now} = row) do
    Repo.insert!(%LoginToken{
      email: row.email,
      token_hash: row.token_hash,
      code_hash: row.code_hash,
      browser_hash: row.browser_hash,
      next: row.next,
      may_create: row.may_create,
      invite_id: Map.get(row, :invite_id),
      expires_at: DateTime.add(now, Rules.ttl_s(), :second),
      inserted_at: now
    })

    :ok
  end

  @doc "What a live token names, spending nothing (the mailed link's page)."
  @spec pending(binary(), DateTime.t()) :: Pending.t() | nil
  def pending(token_hash, now) do
    live(now) |> where([t], t.token_hash == ^token_hash) |> Repo.one() |> to_pending()
  end

  @doc "Spend a token: one statement, so two opens cannot both win."
  @spec consume(binary(), DateTime.t()) :: Pending.t() | nil
  def consume(token_hash, now) do
    {_count, rows} =
      live(now)
      |> where([t], t.token_hash == ^token_hash)
      |> select([t], t)
      |> Repo.update_all(set: [consumed_at: now])

    rows |> List.first() |> to_pending()
  end

  @doc """
  One try of a code: the newest live row for this address and this
  browser with tries left and a code. `{:ok, pending}` spends it; a miss
  counts on the row (`Rules.code_verdict/3`): `:wrong`, or `:exhausted`
  when that was its last try; no such row is `:dead`.
  """
  @spec check_code(String.t(), binary(), binary(), DateTime.t()) ::
          {:ok, Pending.t()} | :wrong | :exhausted | :dead
  def check_code(email, browser_hash, code_hash, now) do
    max = Rules.code_attempts()

    {:ok, verdict} =
      Repo.transaction(fn ->
        live(now)
        |> where([t], t.email == ^email and t.browser_hash == ^browser_hash and t.attempts < ^max)
        |> where([t], not is_nil(t.code_hash))
        |> order_by([t], desc: t.inserted_at)
        |> limit(1)
        |> lock("FOR UPDATE")
        |> Repo.one()
        |> try_code(code_hash, max, now)
      end)

    verdict
  end

  defp try_code(nil, _code_hash, _max, _now), do: :dead

  defp try_code(%LoginToken{} = row, code_hash, max, now) do
    case Rules.code_verdict(row.attempts, max, :crypto.hash_equals(row.code_hash, code_hash)) do
      :match ->
        row |> Ecto.Changeset.change(consumed_at: now) |> Repo.update!() |> to_pending() |> then(&{:ok, &1})

      {:wrong, tried} ->
        row |> Ecto.Changeset.change(attempts: tried) |> Repo.update!()
        :wrong

      {:dead, tried} ->
        row |> Ecto.Changeset.change(attempts: tried) |> Repo.update!()
        :exhausted
    end
  end

  @doc """
  Every live code for this address is dead from `now` (too many wrong
  codes): its code is dropped, its link still works.
  """
  @spec kill_codes(String.t(), DateTime.t()) :: :ok
  def kill_codes(email, now) do
    live(now) |> where([t], t.email == ^email) |> Repo.update_all(set: [code_hash: nil])
    :ok
  end

  @doc """
  Delete at most `limit` rows that can no longer be used: spent, or
  expired a day or more before `now`. Returns how many went.
  """
  @spec sweep(DateTime.t(), pos_integer()) :: non_neg_integer()
  def sweep(now, limit) do
    cutoff = DateTime.add(now, -86_400, :second)

    dead =
      from(t in LoginToken,
        where: not is_nil(t.consumed_at) or t.expires_at < ^cutoff,
        order_by: [asc: t.inserted_at],
        limit: ^limit,
        select: t.id
      )

    {count, _} = Repo.delete_all(from(t in LoginToken, where: t.id in subquery(dead)))
    count
  end

  defp live(now), do: from(t in LoginToken, where: is_nil(t.consumed_at) and t.expires_at > ^now)

  defp to_pending(nil), do: nil

  defp to_pending(%LoginToken{} = row),
    do: %Pending{
      email: row.email,
      next: row.next,
      may_create: row.may_create,
      invite_id: row.invite_id,
      browser_hash: row.browser_hash
    }
end
