defmodule Aveline.RuntimeConfigTest do
  @moduledoc """
  What config/runtime.exs makes of the environment in production: SIGNUP
  closed unless set (a fresh instance's first account is the operator's
  `sign_in_link --create`), no client-IP header believed unless named, and
  HTTPS only with HSTS exactly when the address is https.
  """
  use ExUnit.Case, async: false

  @required %{
    "DATABASE_URL" => "ecto://u:p@localhost/x",
    "SECRET_KEY_BASE" => String.duplicate("k", 64),
    "PHX_HOST" => "aveline.example.com"
  }
  @optional ~w(SIGNUP CLIENT_IP_HEADER PHX_SCHEME POSTMARK_TOKEN QUERY_READ_ALL_HOSTS QUERY_OWN_SERVER)

  defp read(env, extra) do
    saved = for name <- Map.keys(@required) ++ @optional, into: %{}, do: {name, System.get_env(name)}
    Enum.each(@optional, &System.delete_env/1)
    Enum.each(Map.merge(@required, extra), fn {k, v} -> System.put_env(k, v) end)

    try do
      Config.Reader.read!("config/runtime.exs", env: env) |> Keyword.get(:aveline, [])
    after
      Enum.each(saved, fn
        {k, nil} -> System.delete_env(k)
        {k, v} -> System.put_env(k, v)
      end)
    end
  end

  test "production: SIGNUP is closed unless set" do
    assert read(:prod, %{})[:signup] == :closed
    assert read(:prod, %{"SIGNUP" => "open"})[:signup] == :open
    assert read(:dev, %{})[:signup] == :open
  end

  test "production: no client-IP header is believed unless one is named" do
    refute Keyword.has_key?(read(:prod, %{}), :client_ip_header)
    assert read(:prod, %{"CLIENT_IP_HEADER" => "Fly-Client-IP"})[:client_ip_header] == "fly-client-ip"
  end

  test "production: HTTPS only with HSTS for an https address, nothing for an http one" do
    assert read(:prod, %{})[:force_ssl] == [rewrite_on: [:x_forwarded_proto], hsts: true, host: "aveline.example.com"]
    assert read(:prod, %{"PHX_SCHEME" => "http"})[:force_ssl] == nil
  end

  test "the saved queries' operator settings, in production and elsewhere; unset is today's behaviour" do
    for env <- [:prod, :dev] do
      assert read(env, %{})[:query_read_all_hosts] == []
      assert read(env, %{})[:query_own_server] == :refuse

      set = read(env, %{"QUERY_READ_ALL_HOSTS" => "db.internal", "QUERY_OWN_SERVER" => "other_databases"})
      assert set[:query_read_all_hosts] == [{:host, "db.internal"}]
      assert set[:query_own_server] == :other_databases

      assert_raise RuntimeError, ~r/QUERY_READ_ALL_HOSTS/, fn -> read(env, %{"QUERY_READ_ALL_HOSTS" => "a b"}) end
      assert_raise RuntimeError, ~r/QUERY_OWN_SERVER/, fn -> read(env, %{"QUERY_OWN_SERVER" => "all"}) end
    end
  end
end
