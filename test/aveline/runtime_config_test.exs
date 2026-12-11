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
  @optional ~w(SIGNUP CLIENT_IP_HEADER PHX_SCHEME POSTMARK_TOKEN)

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
end
