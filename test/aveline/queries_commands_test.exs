defmodule Aveline.QueriesCommandsTest do
  @moduledoc "The pure steps of `POST queries` (`Aveline.Queries.Commands`): parse and decide, no database."
  use ExUnit.Case, async: true

  alias Aveline.Queries.Commands
  alias Aveline.Queries.Commands.{CreateQuery, NewQuery}

  @body %{"name" => "signups", "description" => "By day", "connection" => "app", "sql" => "SELECT 1", "why" => "Asked."}

  test "parse: a typed command, or the first refusal in the door's order" do
    assert {:ok, %CreateQuery{name: "signups", connection: "app", sql: "SELECT 1", why: "Asked."}} =
             Commands.parse_create(@body)

    assert {:error, {:invalid, :name, :missing}} = Commands.parse_create(Map.delete(@body, "name"))
    assert {:error, {:invalid, :description, :missing}} = Commands.parse_create(Map.delete(@body, "description"))
    assert {:error, {:invalid, :connection, :unknown}} = Commands.parse_create(%{@body | "connection" => "Not A Name"})
    assert {:error, {:invalid, :sql, :not_a_query}} = Commands.parse_create(%{@body | "sql" => "DROP TABLE x"})
    assert {:error, {:invalid, :why, :missing}} = Commands.parse_create(%{@body | "why" => " "})
    # Two wrong fields: the first in the door's order is the one said.
    assert {:error, {:invalid, :name, :format}} = Commands.parse_create(%{@body | "name" => "X", "sql" => ""})
  end

  test "decide: the connection the load found, or none of that name" do
    {:ok, command} = Commands.parse_create(@body)
    assert {:error, {:invalid, :connection, :unknown}} = Commands.decide_create(command, nil)
    assert {:ok, %NewQuery{connection_id: 7, name: "signups"}} = Commands.decide_create(command, 7)
  end
end
