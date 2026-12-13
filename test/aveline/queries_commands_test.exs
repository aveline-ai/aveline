defmodule Aveline.QueriesCommandsTest do
  @moduledoc "The pure steps of `POST queries` and `POST connections/:name` (`Aveline.Queries.Commands`): parse and decide, no database."
  use ExUnit.Case, async: true

  alias Aveline.Queries.Commands
  alias Aveline.Queries.Commands.{ConnectionEdit, CreateQuery, EditConnection, NewQuery}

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

  # A connection's edit: a saved password goes only to the address it was
  # entered for (docs/queries.md, "Connections").
  @url "postgres://reader:<password>@db.example.com:5432/app"
  @current %{url: @url <> "?sslmode=require", description: "The app"}

  defp edit(body, current \\ @current) do
    with {:ok, command} <- Commands.parse_edit_connection(body),
         do: Commands.decide_edit_connection(command, current)
  end

  test "edit parse: a field left out is kept; an empty password is none; a bad field is its refusal" do
    assert {:ok, %EditConnection{description: nil, url: nil, password: nil, why: "Changed."}} =
             Commands.parse_edit_connection(%{})

    assert {:ok, %EditConnection{password: nil}} = Commands.parse_edit_connection(%{"password" => ""})
    assert {:error, {:invalid, :password, :multiline}} = Commands.parse_edit_connection(%{"password" => "a\nb"})
    assert {:error, {:invalid, :url, :host}} = Commands.parse_edit_connection(%{"url" => "postgres://u:<password>@/db"})
    assert {:error, {:invalid, :description, :missing}} = Commands.parse_edit_connection(%{"description" => nil})
  end

  # {what changed, the new URL, needs the password again?}
  @table [
    {"nothing", @url <> "?sslmode=require", false},
    {"the host's case", "postgres://reader:<password>@DB.example.COM:5432/app?sslmode=require", false},
    {"sslmode prefer (reads as require)", @url <> "?sslmode=prefer", false},
    {"no sslmode (reads as require)", @url, false},
    {"a stronger TLS", @url <> "?sslmode=verify-full", false},
    {"the host", "postgres://reader:<password>@evil.example.net:5432/app?sslmode=require", true},
    {"the port", "postgres://reader:<password>@db.example.com:5433/app?sslmode=require", true},
    {"the port, written as the default", "postgres://reader:<password>@db.example.com/app?sslmode=require", false},
    {"the database", "postgres://reader:<password>@db.example.com:5432/other?sslmode=require", true},
    {"the user", "postgres://admin:<password>@db.example.com:5432/app?sslmode=require", true},
    {"TLS off", @url <> "?sslmode=disable", true}
  ]

  test "edit decide: every change of where or as whom it dials needs the password; nothing else does" do
    for {what, url, needs?} <- @table do
      without = edit(%{"url" => url})
      with_password = edit(%{"url" => url, "password" => "pw"})

      if needs? do
        assert without == {:error, {:invalid, :password, :readdress}}, what
      else
        assert {:ok, %ConnectionEdit{password: nil}} = without, what
      end

      assert {:ok, %ConnectionEdit{password: "pw", url: ^url}} = with_password, what
    end
  end

  test "edit decide: verify-full weakened is readdressed; the description alone never is" do
    full = %{@current | url: @url <> "?sslmode=verify-full"}
    assert {:error, {:invalid, :password, :readdress}} = edit(%{"url" => @url <> "?sslmode=require"}, full)
    assert {:error, {:invalid, :password, :readdress}} = edit(%{"url" => @url}, full)

    assert {:ok,
            %ConnectionEdit{
              description: "New",
              url: "postgres://reader:<password>@db.example.com:5432/app?sslmode=verify-full",
              password: nil,
              host: "db.example.com",
              port: 5432,
              database: "app"
            }} =
             edit(%{"description" => "New"}, full)
  end

  test "edit decide: a stored template that no longer parses counts as readdressed" do
    broken = %{@current | url: "not a url"}
    assert {:error, {:invalid, :password, :readdress}} = edit(%{"url" => @url}, broken)
    assert {:ok, %ConnectionEdit{password: "pw"}} = edit(%{"url" => @url, "password" => "pw"}, broken)
    assert {:error, {:invalid, :url, :scheme}} = edit(%{"description" => "x"}, broken)
  end
end
