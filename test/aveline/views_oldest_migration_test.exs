defmodule Aveline.ViewsOldestMigrationTest do
  @moduledoc """
  The migrations that let a view's order be `oldest`: a short lock, the
  check added NOT VALID and validated on its own, and the check as built
  the first migration's but for that one value.
  """
  use Aveline.DataCase, async: true

  @first "priv/repo/migrations/20261215000000_create_aveline.exs"
  @widen "priv/repo/migrations/20261220000000_views_oldest_first.exs"

  # The rest of the check, as a migration spells it: the lines about sort,
  # and what follows the last of them, left out.
  defp shape(path) do
    [_, check] = path |> File.read!() |> String.split("constraint(:doc_views, :doc_views_shape,\n", parts: 2)
    [check, _] = String.split(check, "(updated_agent IS NULL)", parts: 2)
    String.replace(check, ~r/sort IN \(.*?\) AND/, "sort AND")
  end

  test "it gives up on a lock it cannot take soon, and scans nothing under it" do
    assert File.read!(@widen) =~ "SET LOCAL lock_timeout TO '5s'"
    assert File.read!(@widen) =~ "validate: false"
  end

  test "the check is the first one's but for the order" do
    assert shape(@widen) == shape(@first)
  end

  test "as built: validated, and it names the three orders" do
    [[valid, check]] =
      Repo.query!("SELECT convalidated, pg_get_constraintdef(oid) FROM pg_constraint WHERE conname = 'doc_views_shape'").rows

    assert valid
    assert [_, sorts] = Regex.run(~r/\(sort = ANY \(ARRAY\[(.*?)\]/, check)
    assert Regex.scan(~r/'(\w+)'/, sorts) |> Enum.map(&List.last/1) == ~w(recent oldest title)
  end
end
