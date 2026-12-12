defmodule Aveline.BootConfigTest do
  @moduledoc """
  A production instance's settings (docs/deploy.md, "Settings"): what is
  required, every default, every malformed value named with no value in
  the sentence, and every degraded mode the boot logs.
  """
  use ExUnit.Case, async: true

  alias Aveline.BootConfig

  @required %{
    "DATABASE_URL" => "ecto://u:secret-pw@db.internal/aveline",
    "SECRET_KEY_BASE" => String.duplicate("s", 64),
    "PHX_HOST" => "Arie.Aveline.ai"
  }

  test "the required three, and every default" do
    assert {:ok, s} = BootConfig.parse(@required)
    assert s.host == "arie.aveline.ai"
    assert s.scheme == "https" and s.url_port == 443 and s.port == 4000 and s.pool_size == 10
    assert s.check_origin == ["https://arie.aveline.ai"]
    assert s.force_ssl == [rewrite_on: [:x_forwarded_proto], hsts: true, host: "arie.aveline.ai"]
    assert s.mail == :off and s.mail_from == "aveline@arie.aveline.ai" and s.postmark_stream == "outbound"
    refute s.ipv6
  end

  test "each one missing is named, all at once" do
    assert {:error, problems} = BootConfig.parse(%{})
    assert length(problems) == 3
    for name <- ~w(DATABASE_URL SECRET_KEY_BASE PHX_HOST), do: assert(Enum.any?(problems, &(&1 =~ name)))
  end

  test "a malformed value is named, never shown" do
    table = [
      {"DATABASE_URL", "mysql://x/y"},
      {"SECRET_KEY_BASE", "short-secret"},
      {"PHX_HOST", "https://arie.aveline.ai/"},
      {"PHX_SCHEME", "ftp"},
      {"PORT", "eighty"},
      {"PHX_URL_PORT", "70000"},
      {"POOL_SIZE", "-7"},
      {"CHECK_ORIGIN", "arie.aveline.ai"},
      {"MAIL_FROM", "nobody"}
    ]

    for {name, value} <- table do
      assert {:error, [problem]} = BootConfig.parse(Map.put(@required, name, value)), name
      assert problem =~ name
      refute problem =~ value
    end
  end

  test "the optional settings" do
    env =
      Map.merge(@required, %{
        "PHX_SCHEME" => "http",
        "PORT" => "8080",
        "POOL_SIZE" => "4",
        "ECTO_IPV6" => "true",
        "CHECK_ORIGIN" => "http://localhost:7151, https://a.example",
        "POSTMARK_TOKEN" => "pm-token",
        "MAIL_FROM" => "hi@aveline.ai",
        "POSTMARK_STREAM" => "broadcast"
      })

    assert {:ok, s} = BootConfig.parse(env)
    assert s.url_port == 80 and s.port == 8080 and s.pool_size == 4 and s.ipv6
    assert s.force_ssl == nil
    assert s.check_origin == ["http://localhost:7151", "https://a.example"]
    assert s.mail == {:postmark, "pm-token"} and s.mail_from == "hi@aveline.ai" and s.postmark_stream == "broadcast"
  end

  test "the degraded modes, one line each, no values" do
    key = Base.encode64(:crypto.strong_rand_bytes(32))
    good = Map.merge(@required, %{"CLOAK_KEY" => key, "POSTMARK_TOKEN" => "pm", "SIGNUP" => "closed"})
    assert BootConfig.warnings(good) == []

    cases = [
      {Map.delete(good, "CLOAK_KEY"), "CLOAK_KEY"},
      {Map.put(good, "CLOAK_KEY", "not-base64-of-32"), "CLOAK_KEY"},
      {Map.delete(good, "POSTMARK_TOKEN"), "no mail"},
      {Map.put(good, "SIGNUP", "open"), "SIGNUP is open"},
      {Map.put(good, "FLY_APP_NAME", "x"), "CLIENT_IP_HEADER"},
      {Map.merge(good, %{"FLY_APP_NAME" => "x", "CLIENT_IP_HEADER" => "fly-client-ip", "PHX_SCHEME" => "http"}),
       "HTTPS"}
    ]

    for {env, says} <- cases do
      assert [line] = BootConfig.warnings(env)
      assert line =~ says
      refute line =~ key
    end

    assert Map.merge(good, %{"FLY_APP_NAME" => "x", "CLIENT_IP_HEADER" => "fly-client-ip"}) |> BootConfig.warnings() ==
             []
  end
end
