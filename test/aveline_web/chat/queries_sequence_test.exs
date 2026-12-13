defmodule AvelineWeb.Chat.QueriesSequenceTest do
  @moduledoc """
  Connections and saved queries through the doors: an owner connects the
  queries' test database with a read-only login and tests it; a query is
  saved, run (rows), truncated, fails as a query; a chart block in a doc
  and a `#query:` reference resolve; the password never comes back; a
  member and an agent may not touch the connection; a superuser's
  connection is refused by the guard; a loopback address is refused
  without the allow setting; the instance's own database never.
  """
  use AvelineWeb.ChatCase, async: false

  @moduletag :pg_query_role

  alias Aveline.QueryDB
  alias Aveline.Queries.Refusal

  setup do
    Aveline.Queries.Runs.clear()
    Aveline.Queries.Guard.forget()
    admin = QueryDB.admin()
    Postgrex.query!(admin, "DROP TABLE IF EXISTS sales", [])
    Postgrex.query!(admin, "CREATE TABLE sales (id int, amount int)", [])
    Postgrex.query!(admin, "INSERT INTO sales SELECT g, g * 10 FROM generate_series(1, 1500) g", [])
    Postgrex.query!(admin, "GRANT SELECT ON sales TO #{QueryDB.role()}", [])

    owner = account("ann")
    member = account("mo")
    ws = workspace(owner)
    member!(ws, member, "member")
    %{ws: ws, owner: owner, member: member, key: deployer(ws)}
  end

  defp connect_db(ws, owner, name \\ "analytics", url \\ QueryDB.url()) do
    person_post(ws, owner, "/connections", %{
      "name" => name,
      "description" => "The analytics database",
      "url" => url,
      "password" => QueryDB.role()
    })
  end

  test "connect, test, save, run, chart, and the refusals", %{ws: ws, owner: owner, member: member, key: key} do
    %{"connection" => c} = connect_db(ws, owner) |> ok!()
    assert c["host"] == QueryDB.host() and c["url"] =~ "<password>"
    refute Jason.encode!(c) =~ ~s("#{QueryDB.role()}@) and refute(Map.has_key?(c, "password"))

    %{"test" => t} = person_post(ws, owner, "/connections/analytics/test") |> ok!()
    assert t["reachable"] and t["off"] == false and t["error"] == nil

    # Members and agents read names, not templates; they never write.
    %{"connections" => [seen]} = person_get(ws, member, "/connections") |> ok!()
    refute Map.has_key?(seen, "url")
    assert unknown?(person_post(ws, member, "/connections/analytics/password", %{"password" => "x"}))
    assert agent_get(ws, key, "/connections") |> ok!() |> Map.fetch!("connections") |> length() == 1

    %{"query" => q} =
      agent_post(ws, key, "/queries", %{
        "name" => "big-sales",
        "description" => "Every sale",
        "connection" => "analytics",
        "sql" => "SELECT id, amount FROM sales ORDER BY id",
        "why" => "Asked in a thread."
      })
      |> ok!()

    assert q["connection"] == "analytics" and q["by"]["kind"] == "deployer"

    %{"run" => run} = person_post(ws, member, "/queries/big-sales/run") |> ok!()
    assert run["columns"] == ["id", "amount"] and length(run["rows"]) == 1000 and run["truncated"]

    person_post(ws, owner, "/queries", %{
      "name" => "broken",
      "description" => "A mistake",
      "connection" => "analytics",
      "sql" => "SELECT nope FROM sales",
      "why" => "w"
    })
    |> ok!()

    %{"run" => failed} = person_post(ws, owner, "/queries/broken/run") |> ok!()
    assert failed["error"] =~ "nope"

    person_post(ws, owner, "/docs", %{
      "title" => "Sales",
      "body" => "```chart\nquery: big-sales\n```\n\nSee #query:big-sales.",
      "why" => "w"
    })
    |> ok!()

    assert %{"docs" => [%{"slug" => "sales"}]} = person_get(ws, owner, "/queries/big-sales/docs") |> ok!()
    %{"doc" => doc} = person_get(ws, owner, "/docs/sales") |> ok!()
    assert doc["links"] == [%{"kind" => "query", "key" => "big-sales", "title" => "big-sales"}]

    # In use: the connection is not deleted.
    assert {409, "in_use"} = refused(person_post(ws, owner, "/connections/analytics/delete"))
  end

  test "a superuser's connection is refused by the guard", %{ws: ws, owner: owner} do
    config = Aveline.Repo.config()

    url =
      "postgres://#{config[:username]}:<password>@#{QueryDB.host()}:#{QueryDB.port()}/#{QueryDB.database()}?sslmode=disable"

    person_post(ws, owner, "/connections", %{
      "name" => "admin",
      "description" => "Too much",
      "url" => url,
      "password" => config[:password]
    })
    |> ok!()

    %{"test" => t} = person_post(ws, owner, "/connections/admin/test") |> ok!()
    assert t["off"] =~ "superuser"

    person_post(ws, owner, "/queries", %{
      "name" => "one",
      "description" => "One",
      "connection" => "admin",
      "sql" => "SELECT 1",
      "why" => "w"
    })
    |> ok!()

    assert {409, "queries_off"} = refused(person_post(ws, owner, "/queries/one/run"))
  end

  test "a loopback address is refused without the operator's allow setting", %{ws: ws, owner: owner} do
    previous = Application.get_env(:aveline, :query_connection_allow)
    Application.put_env(:aveline, :query_connection_allow, [])
    on_exit(fn -> Application.put_env(:aveline, :query_connection_allow, previous) end)

    connect_db(ws, owner) |> ok!()
    %{"test" => t} = person_post(ws, owner, "/connections/analytics/test") |> ok!()
    refute t["reachable"]
    assert t["error"] =~ "loopback"
  end

  test "the instance's own database is never queryable, allow list or not", %{ws: ws, owner: owner} do
    config = Aveline.Repo.config()

    url =
      "postgres://#{QueryDB.role()}:<password>@#{QueryDB.host()}:#{QueryDB.port()}/#{config[:database]}?sslmode=disable"

    connect_db(ws, owner, "self", url) |> ok!()
    %{"test" => t} = person_post(ws, owner, "/connections/self/test") |> ok!()
    refute t["reachable"]
    assert t["error"] =~ "own database"
  end

  test "the test door says which sign-in failed: a wrong user or password, or no such database", %{
    ws: ws,
    owner: owner
  } do
    wrong_db =
      "postgres://#{QueryDB.role()}:<password>@#{QueryDB.host()}:#{QueryDB.port()}/no_such_db_q?sslmode=disable"

    # The local server trusts its own host's passwords, so a sign-in it
    # refuses is a role that does not exist ("role ... does not exist").
    connect_db(ws, owner, "wrongpass", QueryDB.url("no_such_role_q")) |> ok!()
    connect_db(ws, owner, "wrongdb", wrong_db) |> ok!()

    errors =
      for name <- ~w(wrongpass wrongdb) do
        %{"test" => t} = person_post(ws, owner, "/connections/#{name}/test") |> ok!()
        refute t["reachable"]
        t["error"]
      end

    # The suite's local server is the instance's own only by its exact
    # database (the compiled-in rule): on a release's own server both read
    # as one refusal (`DialFailure.told/2`, dial_failure_test.exs).
    assert errors == [Refusal.dial(:sign_in), Refusal.dial(:no_database)]
  end

  test "the identity check catches the instance's database reached any other way" do
    # A session on the instance's own database says who it is: the dial's
    # second check refuses it whatever address the rule let through.
    {:ok, id} = Aveline.Queries.Dial.identity(fn sql -> Aveline.Repo.query(sql, []) end)
    assert {:ok, id} == Aveline.Queries.Dial.instance_identity()

    {:ok, other} = Aveline.Queries.Dial.identity(fn sql -> Postgrex.query(QueryDB.admin(), sql, []) end)
    refute other == id
  end
end
