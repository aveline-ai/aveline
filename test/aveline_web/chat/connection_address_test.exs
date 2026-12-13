defmodule AvelineWeb.Chat.ConnectionAddressTest do
  @moduledoc """
  A saved connection's password goes only to the address it was entered
  for (docs/queries.md, "Connections"; docs/api.md, "Connections and
  saved queries"). An owner who changes where or as whom the connection
  dials (the host, the port, the database, the user, or a weaker sslmode)
  gives the password again in the same request; without it the edit is
  refused and nothing changes. Otherwise one owner could point another
  owner's connection at a server of theirs and catch the password at the
  next test or run. A rename of nothing (the description), a stronger
  sslmode, or the same address spelled with another case of host keeps
  the password.
  """
  use AvelineWeb.ChatCase, async: true

  alias Aveline.Queries.Connections

  @url "postgres://reader:<password>@db.example.com:5432/app?sslmode=require"

  setup do
    owner = account("ann")
    ws = workspace(owner)
    other = member!(ws, account("bob"), "owner")

    person_post(ws, owner, "/connections", %{
      "name" => "analytics",
      "description" => "The app's database",
      "url" => @url,
      "password" => "ann-secret"
    })
    |> ok!()

    %{ws: ws, owner: owner, other: other}
  end

  defp edit(ws, who, body), do: person_post(ws, who, "/connections/analytics", body)

  defp stored(ws) do
    c = Connections.get(ws.scope, "analytics")
    {c.url, c.version, Connections.password(ws.scope, c.id)}
  end

  @readdressed [
    {"the host", "postgres://reader:<password>@evil.example.net:5432/app?sslmode=require"},
    {"the port", "postgres://reader:<password>@db.example.com:6543/app?sslmode=require"},
    {"the database", "postgres://reader:<password>@db.example.com:5432/other?sslmode=require"},
    {"the user", "postgres://postgres:<password>@db.example.com:5432/app?sslmode=require"},
    {"TLS switched off", "postgres://reader:<password>@db.example.com:5432/app?sslmode=disable"}
  ]

  for {what, url} <- @readdressed do
    @tag url: url
    test "changing #{what} without the password is refused, and nothing changes", %{ws: ws, other: other, url: url} do
      before = stored(ws)
      conn = edit(ws, other, %{"url" => url})
      assert {422, "validation_failed"} = refused(conn)
      assert Jason.decode!(conn.resp_body)["error"]["message"] =~ "give the password again"
      assert stored(ws) == before
    end

    @tag url: url
    test "changing #{what} with the password is kept, with that password", %{ws: ws, other: other, url: url} do
      edit(ws, other, %{"url" => url, "password" => "bob-secret", "why" => "Moved."}) |> ok!()
      {stored_url, _, password} = stored(ws)
      assert stored_url == url
      assert password == {:ok, "bob-secret"}
    end
  end

  test "verify-full weakened to require is a weaker TLS: the password again" do
    owner = account("cy")
    ws = workspace(owner)
    full = "postgres://reader:<password>@db.example.com:5432/app?sslmode=verify-full"

    person_post(ws, owner, "/connections", %{
      "name" => "analytics",
      "description" => "x",
      "url" => full,
      "password" => "cy-secret"
    })
    |> ok!()

    assert {422, "validation_failed"} =
             refused(edit(ws, owner, %{"url" => String.replace(full, "verify-full", "require")}))

    assert {422, "validation_failed"} =
             refused(edit(ws, owner, %{"url" => String.replace(full, "?sslmode=verify-full", "")}))

    assert {_, _, {:ok, "cy-secret"}} = stored(ws)
  end

  test "a stronger TLS, the description, or the same address in another case keeps the password",
       %{ws: ws, other: other} do
    edit(ws, other, %{"description" => "Renamed."}) |> ok!()
    edit(ws, other, %{"url" => String.replace(@url, "db.example.com", "DB.Example.com")}) |> ok!()
    edit(ws, other, %{"url" => String.replace(@url, "require", "verify-full")}) |> ok!()
    {_, _, password} = stored(ws)
    assert password == {:ok, "ann-secret"}
    assert Connections.get(ws.scope, "analytics").description == "Renamed."
  end

  test "a password given with an edit that keeps the address is set too", %{ws: ws, owner: owner} do
    edit(ws, owner, %{"description" => "x", "password" => "new-secret"}) |> ok!()
    assert {_, _, {:ok, "new-secret"}} = stored(ws)
  end

  test "a malformed password with a new address is refused as a password", %{ws: ws, owner: owner} do
    {_, url} = hd(@readdressed)
    assert {422, "validation_failed"} = refused(edit(ws, owner, %{"url" => url, "password" => "a\nb"}))
    assert {_, _, {:ok, "ann-secret"}} = stored(ws)
  end
end
