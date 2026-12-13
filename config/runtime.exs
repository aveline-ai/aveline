import Config

# Read at boot, in every environment, the release included.

if System.get_env("PHX_SERVER") do
  config :aveline, AvelineWeb.Endpoint, server: true
end

# SIGNUP: who may create an account on this instance (docs/identity.md,
# "Sign-up mode"): open, invite (only with a valid invite link) or closed. Production defaults to closed: a fresh instance's first account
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

# QUERY_READ_ALL_HOSTS: the servers (hosts and CIDRs) whose read-only
# logins may be members of pg_read_all_data (a managed provider's reader
# role). QUERY_OWN_SERVER: refuse (the default) or other_databases (other
# databases on the instance's own database server may be connected; its
# own database never). docs/queries.md. Production reads them with every
# other setting (Aveline.BootConfig.parse/1, below).
if config_env() != :prod do
  case Aveline.BootConfig.queries(System.get_env()) do
    {:ok, q} -> config :aveline, query_read_all_hosts: q.read_all, query_own_server: q.own_server
    {:error, problems} -> raise "Aveline cannot start: " <> Enum.join(problems, "; ")
  end
end

# FILE_STORE: where file bytes (the chat's images) live: database (the
# default) or s3, with the bucket's settings as `fly storage create` names
# them (BUCKET_NAME, AWS_ENDPOINT_URL_S3, AWS_ACCESS_KEY_ID,
# AWS_SECRET_ACCESS_KEY, AWS_REGION) and S3_ADDRESSING (virtual or path).
# docs/deploy.md, "File storage". Production reads it with every other
# setting (Aveline.BootConfig.parse/1, below); tests set it per case.
if config_env() == :dev do
  case Aveline.BootConfig.files(System.get_env()) do
    {:ok, files} -> config :aveline, :files, files
    {:error, problems} -> raise "Aveline cannot start: " <> Enum.join(problems, "; ")
  end
end

case System.get_env("QUERY_CONNECTION_PORTS") do
  ports when is_binary(ports) and ports != "" ->
    parsed = ports |> String.split(",", trim: true) |> Enum.map(&Integer.parse(String.trim(&1)))

    if parsed != [] and Enum.all?(parsed, &match?({n, ""} when n in 1..65_535, &1)),
      do: config(:aveline, :query_connection_ports, Enum.map(parsed, &elem(&1, 0))),
      else: raise("QUERY_CONNECTION_PORTS is not a comma-separated list of ports (5432,6432)")

  _ ->
    :ok
end

# Production: every setting read and checked at once (Aveline.BootConfig;
# the table in docs/deploy.md, "Settings"). A missing required setting or a
# malformed one stops the boot with every problem named (never a value);
# a degraded mode (no mail, no CLOAK_KEY, ...) boots and is logged, one
# line each (Aveline.Doctor).
if config_env() == :prod do
  settings =
    case Aveline.BootConfig.parse(System.get_env()) do
      {:ok, settings} -> settings
      {:error, problems} -> raise "Aveline cannot start: " <> Enum.join(problems, "; ")
    end

  # `prepare: :unnamed`: no named prepared statements, so a connection
  # pooler in transaction mode (pgbouncer) in front of Postgres is safe.
  config :aveline, Aveline.Repo,
    url: settings.database_url,
    pool_size: settings.pool_size,
    prepare: :unnamed,
    socket_options: if(settings.ipv6, do: [:inet6], else: [])

  config :aveline, :force_ssl, settings.force_ssl

  config :aveline, AvelineWeb.Endpoint,
    url: [host: settings.host, port: settings.url_port, scheme: settings.scheme],
    http: [ip: {0, 0, 0, 0, 0, 0, 0, 0}, port: settings.port],
    secret_key_base: settings.secret_key_base,
    check_origin: settings.check_origin

  # Mail: Postmark when POSTMARK_TOKEN is set; without it the instance
  # sends no mail and its operator prints sign-in links (docs/identity.md,
  # "No mail").
  case settings.mail do
    {:postmark, token} -> config :aveline, Aveline.Mailer, adapter: Swoosh.Adapters.Postmark, api_key: token
    :off -> config :aveline, Aveline.Mailer, adapter: Aveline.Mail.Off
  end

  config :aveline, mail_from: settings.mail_from, postmark_stream: settings.postmark_stream

  config :aveline,
    query_read_all_hosts: settings.query_read_all_hosts,
    query_own_server: settings.query_own_server,
    files: settings.files
end
