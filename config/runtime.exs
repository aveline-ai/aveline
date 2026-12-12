import Config

# Read at boot, in every environment, the release included.

if System.get_env("PHX_SERVER") do
  config :aveline, AvelineWeb.Endpoint, server: true
end

# SIGNUP: who may create an account on this instance (docs/identity.md,
# "Sign-up mode"): open, invite (treated as closed until invites exist) or
# closed. Production defaults to closed: a fresh instance's first account
# is made by its operator (`Aveline.Release.sign_in_link(email, create:
# true)`). Development defaults to open. Tests set the mode per case.
if config_env() != :test do
  default_signup = if config_env() == :prod, do: "closed", else: "open"

  case Aveline.SignIn.SignupMode.parse(System.get_env("SIGNUP", default_signup)) do
    {:ok, mode} -> config :aveline, :signup, mode
    {:error, :unknown_mode} -> raise "SIGNUP must be open, invite or closed"
  end
end

# CLIENT_IP_HEADER: the header a trusted proxy sets to the visitor's IP,
# for the sign-in mail's per-source limit (AvelineWeb.ClientSource). None
# by default: trusting a header means believing whoever set it, so name
# one only if your proxy always sets it and strips a visitor's copy (on
# Fly: fly-client-ip). docs/identity.md, "Rate limits".
case System.get_env("CLIENT_IP_HEADER") do
  header when is_binary(header) and header != "" -> config :aveline, :client_ip_header, String.downcase(header)
  _ -> :ok
end

# QUERY_CONNECTION_ALLOW: hosts and CIDRs a workspace's connection may
# reach although they are not public (comma-separated: db.internal,
# 10.0.0.0/8, fd00::/8). None by default: the instance dials only public
# addresses (docs/queries.md, "Where a connection may point").
# QUERY_CONNECTION_PORTS: the ports a connection may use (default 5432,
# 5433, 6432).
case Aveline.Queries.AddressRules.parse_allow(System.get_env("QUERY_CONNECTION_ALLOW")) do
  {:ok, allow} -> config :aveline, :query_connection_allow, allow
  {:error, entry} -> raise "QUERY_CONNECTION_ALLOW: #{entry} is neither a host name nor an address or CIDR"
end

case System.get_env("QUERY_CONNECTION_PORTS") do
  ports when is_binary(ports) and ports != "" ->
    config :aveline,
           :query_connection_ports,
           ports |> String.split(",", trim: true) |> Enum.map(&String.to_integer(String.trim(&1)))

  _ ->
    :ok
end

if config_env() == :prod do
  database_url =
    System.get_env("DATABASE_URL") ||
      raise "environment variable DATABASE_URL is missing (ecto://USER:PASS@HOST/DATABASE)"

  maybe_ipv6 = if System.get_env("ECTO_IPV6") in ~w(true 1), do: [:inet6], else: []

  config :aveline, Aveline.Repo,
    url: database_url,
    pool_size: String.to_integer(System.get_env("POOL_SIZE", "10")),
    socket_options: maybe_ipv6

  secret_key_base =
    System.get_env("SECRET_KEY_BASE") ||
      raise "environment variable SECRET_KEY_BASE is missing (mix phx.gen.secret)"

  host = System.get_env("PHX_HOST") || raise "environment variable PHX_HOST is missing"
  port = String.to_integer(System.get_env("PORT", "4000"))
  scheme = System.get_env("PHX_SCHEME", "https")
  url_port = String.to_integer(System.get_env("PHX_URL_PORT", if(scheme == "https", do: "443", else: "80")))

  # Websocket origins: this instance's own address, unless CHECK_ORIGIN
  # (comma separated, scheme included) says otherwise.
  check_origin =
    case System.get_env("CHECK_ORIGIN") do
      nil -> ["#{scheme}://#{host}"]
      raw -> String.split(raw, ",", trim: true)
    end

  # HTTPS only (and HSTS) when the instance's address is https, which is
  # the default: a request that reached the proxy over http is redirected,
  # read from the proxy's x-forwarded-proto. An instance served over plain
  # http (docker compose on localhost: PHX_SCHEME=http) has none of it.
  config :aveline,
         :force_ssl,
         if(scheme == "https", do: [rewrite_on: [:x_forwarded_proto], hsts: true, host: host], else: nil)

  config :aveline, AvelineWeb.Endpoint,
    url: [host: host, port: url_port, scheme: scheme],
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: port],
    secret_key_base: secret_key_base,
    check_origin: check_origin

  # Mail: Postmark when POSTMARK_TOKEN is set. Without it the instance
  # sends no mail and its operator prints a sign-in link instead
  # (`Aveline.Release.sign_in_link/2`, docs/identity.md, "No mail").
  case System.get_env("POSTMARK_TOKEN") do
    token when is_binary(token) and token != "" ->
      config :aveline, Aveline.Mailer, adapter: Swoosh.Adapters.Postmark, api_key: token

    _ ->
      config :aveline, Aveline.Mailer, adapter: Aveline.Mail.Off
  end

  config :aveline,
    mail_from: System.get_env("MAIL_FROM", "aveline@#{host}"),
    postmark_stream: System.get_env("POSTMARK_STREAM", "outbound")
end
