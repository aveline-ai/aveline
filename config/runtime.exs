import Config

# Read at boot, in every environment, the release included.

if System.get_env("PHX_SERVER") do
  config :aveline, AvelineWeb.Endpoint, server: true
end

# SIGNUP: who may create an account on this instance (docs/identity.md,
# "Sign-up mode"): open (the default, so a fresh instance can make its
# first account), invite (treated as closed until invites exist), closed.
# Tests set the mode per case, so the shell's SIGNUP is ignored there.
if config_env() != :test do
  case Aveline.SignIn.SignupMode.parse(System.get_env("SIGNUP", "open")) do
    {:ok, mode} -> config :aveline, :signup, mode
    {:error, :unknown_mode} -> raise "SIGNUP must be open, invite or closed"
  end
end

# The header a trusted proxy sets to the visitor's IP (the sign-in mail's
# per-source limit; AvelineWeb.ClientSource). Only one the visitor cannot set.
if header = System.get_env("CLIENT_IP_HEADER") do
  config :aveline, :client_ip_header, String.downcase(header)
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
