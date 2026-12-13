defmodule AvelineWeb.Chat.ConnectionsKeyTest do
  @moduledoc """
  The instance's key for connection passwords (CLOAK_KEY, `Aveline.Vault`;
  docs/queries.md, "The key"): missing or malformed in production, the
  instance still starts and connections say an operator must set it, never
  a crash loop, never a 500; a key that changed leaves a password
  unreadable, and that connection says an owner must set it again.
  """
  use AvelineWeb.ChatCase, async: false

  @moduletag :pg_query_role

  alias Aveline.QueryDB

  setup do
    owner = account("ann")
    ws = workspace(owner)
    on_exit(fn -> :persistent_term.put({Aveline.Vault, :usable}, true) end)
    %{ws: ws, owner: owner}
  end

  defp add_connection(ws, owner) do
    person_post(ws, owner, "/connections", %{
      "name" => "analytics",
      "description" => "x",
      "url" => QueryDB.url(),
      "password" => QueryDB.role()
    })
  end

  test "the key's value: unset or malformed outside dev and test is an error, never a raise" do
    assert {:error, "CLOAK_KEY is not set"} = Aveline.Vault.key(nil, :prod)
    assert {:error, _} = Aveline.Vault.key("not base64!", :prod)
    assert {:error, _} = Aveline.Vault.key(Base.encode64(:crypto.strong_rand_bytes(16)), :prod)
    assert {:ok, <<_::binary-32>>} = Aveline.Vault.key(Base.encode64(:crypto.strong_rand_bytes(32)), :prod)
    assert {:ok, <<_::binary-32>>} = Aveline.Vault.key(nil, :test)
  end

  test "the vault starts without a key in production, and says it is not usable" do
    previous = Application.get_env(:aveline, :env)
    Application.put_env(:aveline, :env, :prod)

    try do
      if System.get_env("CLOAK_KEY") == nil do
        assert {:ok, _config} = Aveline.Vault.init([])
        refute Aveline.Vault.usable?()
      end
    after
      Application.put_env(:aveline, :env, previous)
    end
  end

  test "no key: making, testing and running a connection is a 409 with the sentence", %{ws: ws, owner: owner} do
    add_connection(ws, owner) |> ok!()
    :persistent_term.put({Aveline.Vault, :usable}, false)

    for conn <- [
          add_connection(ws, owner),
          person_post(ws, owner, "/connections/analytics/test"),
          person_post(ws, owner, "/connections/analytics/password", %{"password" => "x"}),
          person_post(ws, owner, "/connections/analytics", %{"password" => "x"})
        ] do
      assert {409, "connections_key"} = refused(conn)
      assert Jason.decode!(conn.resp_body)["error"]["message"] =~ "CLOAK_KEY is not set"
    end
  end

  test "a key that changed: that connection's password is unreadable, said so", %{ws: ws, owner: owner} do
    add_connection(ws, owner) |> ok!()

    Aveline.Repo.query!("UPDATE connections SET password_enc = $1 WHERE name = 'analytics'", [
      :crypto.strong_rand_bytes(60)
    ])

    conn = person_post(ws, owner, "/connections/analytics/test")
    assert {409, "connections_key"} = refused(conn)
    assert Jason.decode!(conn.resp_body)["error"]["message"] =~ "sets its password again"

    # Setting it again mends it.
    person_post(ws, owner, "/connections/analytics/password", %{"password" => QueryDB.role()}) |> ok!()
    assert %{"test" => %{"error" => nil}} = person_post(ws, owner, "/connections/analytics/test") |> ok!()
  end
end
