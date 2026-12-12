defmodule Aveline.InstanceIdentityTest do
  @moduledoc """
  The instance's own identity (`Aveline.Queries.Dial.instance_identity/0`)
  is kept only once read: a lookup that failed is never kept, so it can
  never switch off the own-database check for the rest of the node's life.
  The failed lookup is made the way it happened in the suite (and could in
  production, with the pool busy): `Aveline.Repo` refuses the caller.
  """
  use ExUnit.Case, async: false

  @key {Aveline.Queries.Dial, :identity}

  setup do
    previous = :persistent_term.get(@key, :unknown)
    :persistent_term.erase(@key)

    on_exit(fn ->
      if previous != :unknown, do: :persistent_term.put(@key, previous), else: :persistent_term.erase(@key)
    end)
  end

  test "a failed lookup is :error and is not kept; the next one reads it" do
    # No sandbox connection for this process: the Repo refuses it.
    assert Aveline.Queries.Dial.instance_identity() == :error

    owner = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: false)

    try do
      assert {:ok, {db, sys}} = Aveline.Queries.Dial.instance_identity()
      assert db == Aveline.Repo.config()[:database] and sys =~ ~r/^\d+$/
    after
      Ecto.Adapters.SQL.Sandbox.stop_owner(owner)
    end

    # Kept once read: no database needed now.
    assert {:ok, {_, _}} = Aveline.Queries.Dial.instance_identity()
  end
end
