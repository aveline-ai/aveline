defmodule Aveline.Accounts.UsersTest do
  @moduledoc """
  A new account's name when the drawn names are taken: the store must
  notice a username conflict wrote nothing and try the next candidate (a
  bug the security review's runs surfaced: a struct insert with
  `on_conflict: :nothing` handed back the id it was given as if written).
  """
  use Aveline.DataCase, async: true

  alias Aveline.Accounts.{User, Users}

  test "every drawn name taken: the account is still made, named from its id" do
    now = DateTime.utc_now()

    rows =
      for n <- 10..99,
          do: %{id: Ecto.UUID.generate(), email: "taken#{n}@example.com", username: "user#{n}", inserted_at: now}

    Repo.insert_all(User, rows)

    assert {:created, %User{username: "user_" <> _} = user} = Users.create_named("new@example.com", now)
    assert Repo.get!(User, user.id).email == "new@example.com"
  end

  test "an address that already has an account is that account, not a new one" do
    now = DateTime.utc_now()
    {:created, first} = Users.create_named("her@example.com", now)
    assert {:existing, %User{id: id}} = Users.create_named("her@example.com", now)
    assert id == first.id
  end
end
