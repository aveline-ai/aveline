defmodule Aveline.BootConfig do
  @moduledoc """
  Pure: data in, data out. A production instance's settings, read from
  its environment at boot (config/runtime.exs) and checked here once:
  every setting, its default and what happens without it are the table in
  docs/deploy.md, "Settings".

    * `parse/1` turns the environment into the values the app runs on, or
      the list of what is wrong (each a sentence naming the setting, never
      its value): a missing required setting or a malformed one stops the
      boot with all of them at once;
    * `warnings/1` names each degraded mode the instance runs in (no mail,
      no CLOAK_KEY, SIGNUP open, ...) and each widening of what saved
      queries reach (QUERY_READ_ALL_HOSTS, naming its hosts and never a
      credential; QUERY_OWN_SERVER): one line each, logged at boot
      (`Aveline.Doctor`) and printed by the operator's doctor task.

  It reads only the map it is given.
  """

  @type env :: %{optional(String.t()) => String.t()}

  @type t :: %{
          database_url: String.t(),
          pool_size: pos_integer(),
          ipv6: boolean(),
          secret_key_base: String.t(),
          host: String.t(),
          scheme: String.t(),
          url_port: pos_integer(),
          port: pos_integer(),
          check_origin: [String.t()],
          force_ssl: keyword() | nil,
          mail: {:postmark, String.t()} | :off,
          mail_from: String.t(),
          postmark_stream: String.t(),
          query_read_all_hosts: [Aveline.Queries.AddressRules.allow()],
          query_own_server: Aveline.Queries.AddressRules.own_server(),
          files: Aveline.Files.Setting.t()
        }

  @doc """
  The production settings from `env`, or every problem with them. No
  sentence ever holds a value: a secret never reaches a log.
  """
  @spec parse(env()) :: {:ok, t()} | {:error, [String.t()]}
  def parse(env) do
    scheme = Map.get(env, "PHX_SCHEME", "https")

    checks = [
      database_url: required(env, "DATABASE_URL", &database_url/1, "an ecto://, postgres:// or postgresql:// URL"),
      pool_size: integer(env, "POOL_SIZE", 10, 1..200),
      secret_key_base: required(env, "SECRET_KEY_BASE", &long_enough/1, "at least 64 characters (mix phx.gen.secret)"),
      host: required(env, "PHX_HOST", &host/1, "a host name only, no scheme, port or path (aveline.example.com)"),
      scheme: one_of(env, "PHX_SCHEME", "https", ~w(https http)),
      url_port: integer(env, "PHX_URL_PORT", if(scheme == "http", do: 80, else: 443), 1..65_535),
      port: integer(env, "PORT", 4000, 1..65_535),
      check_origin: origins(env),
      mail_from: optional(env, "MAIL_FROM", &address/1, "an email address"),
      query_read_all_hosts: read_all_hosts(env),
      query_own_server: own_server(env),
      files: files_check(env)
    ]

    case for({_key, {:error, sentence}} <- checks, do: sentence) do
      [] -> {:ok, settings(env, Map.new(checks, fn {key, {:ok, value}} -> {key, value} end))}
      problems -> {:error, problems}
    end
  end

  defp settings(env, v) do
    %{
      database_url: v.database_url,
      pool_size: v.pool_size,
      ipv6: Map.get(env, "ECTO_IPV6") in ~w(true 1),
      secret_key_base: v.secret_key_base,
      host: v.host,
      scheme: v.scheme,
      url_port: v.url_port,
      port: v.port,
      check_origin: v.check_origin || ["#{v.scheme}://#{v.host}"],
      # HTTPS only (and HSTS) when the address is https, behind the proxy
      # (x-forwarded-proto); never for the health check (AvelineWeb.Plugs.ForceSSL).
      force_ssl: if(v.scheme == "https", do: [rewrite_on: [:x_forwarded_proto], hsts: true, host: v.host]),
      mail: mail(env),
      mail_from: v.mail_from || "aveline@#{v.host}",
      postmark_stream: Map.get(env, "POSTMARK_STREAM", "outbound"),
      query_read_all_hosts: v.query_read_all_hosts,
      query_own_server: v.query_own_server,
      files: v.files
    }
  end

  @doc """
  The two settings of where saved queries may go that every environment
  reads (config/runtime.exs; production through `parse/1`):
  `QUERY_READ_ALL_HOSTS` (hosts and CIDRs, the allow list's shape) and
  `QUERY_OWN_SERVER` (`refuse` or `other_databases`). Unset, both are
  today's behaviour: no read-all host, the own server refused whole.
  """
  @spec queries(env()) ::
          {:ok,
           %{read_all: [Aveline.Queries.AddressRules.allow()], own_server: Aveline.Queries.AddressRules.own_server()}}
          | {:error, [String.t()]}
  def queries(env) do
    case {read_all_hosts(env), own_server(env)} do
      {{:ok, read_all}, {:ok, own}} -> {:ok, %{read_all: read_all, own_server: own}}
      {a, b} -> {:error, for({:error, sentence} <- [a, b], do: sentence)}
    end
  end

  @bucket_settings ~w(BUCKET_NAME AWS_ENDPOINT_URL_S3 AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY)

  @doc """
  Where file bytes live (docs/deploy.md, "File storage"), read in every
  environment (config/runtime.exs; production through `parse/1`):
  `FILE_STORE` is `database` (the default: today's behaviour, Postgres
  alone) or `s3`, with the bucket's settings under the names `fly storage
  create` sets: `BUCKET_NAME`, `AWS_ENDPOINT_URL_S3`, `AWS_ACCESS_KEY_ID`,
  `AWS_SECRET_ACCESS_KEY`, and `AWS_REGION` (default `auto`, Tigris's).
  `S3_ADDRESSING` is `virtual` (the default) or `path`. With `s3`, each
  missing bucket setting is a problem naming it (never a value); with
  `database`, the bucket is still read when all four are set, so files
  written to it earlier are served and can be moved back.
  """
  @spec files(env()) :: {:ok, Aveline.Files.Setting.t()} | {:error, [String.t()]}
  def files(env) do
    case files_check(env) do
      {:ok, setting} -> {:ok, setting}
      {:error, sentence} -> {:error, [sentence]}
    end
  end

  defp files_check(env) do
    case Map.get(env, "FILE_STORE", "database") do
      store when store in ["", "database"] ->
        if Enum.all?(@bucket_settings, &present?(env, &1)),
          do: with({:ok, bucket} <- bucket(env), do: {:ok, %Aveline.Files.Setting{store: :database, bucket: bucket}}),
          else: {:ok, Aveline.Files.Setting.database()}

      "s3" ->
        with {:ok, bucket} <- bucket(env), do: {:ok, %Aveline.Files.Setting{store: :s3, bucket: bucket}}

      _ ->
        {:error, "FILE_STORE is database or s3"}
    end
  end

  defp bucket(env) do
    with :ok <- @bucket_settings |> Enum.reject(&present?(env, &1)) |> missing(),
         {:ok, endpoint} <- endpoint(Map.fetch!(env, "AWS_ENDPOINT_URL_S3")),
         {:ok, addressing} <- addressing(Map.get(env, "S3_ADDRESSING")),
         {:ok, region} <- region(Map.get(env, "AWS_REGION")) do
      {:ok,
       %Aveline.Files.Bucket{
         name: Map.fetch!(env, "BUCKET_NAME"),
         endpoint: endpoint,
         region: region,
         access_key_id: Map.fetch!(env, "AWS_ACCESS_KEY_ID"),
         secret_access_key: Map.fetch!(env, "AWS_SECRET_ACCESS_KEY"),
         addressing: addressing,
         timeout_ms: 20_000
       }}
    end
  end

  defp missing([]), do: :ok
  defp missing(names), do: {:error, "FILE_STORE is s3 but #{Enum.join(names, ", ")} #{is_are(names)} not set"}

  defp is_are([_]), do: "is"
  defp is_are(_), do: "are"

  defp endpoint(raw) do
    case URI.parse(raw) do
      %URI{scheme: scheme, host: host, path: path, query: nil, userinfo: nil} = uri
      when scheme in ["https", "http"] and is_binary(host) and host != "" and path in [nil, "", "/"] ->
        {:ok, %URI{uri | path: nil, fragment: nil}}

      _ ->
        {:error, "AWS_ENDPOINT_URL_S3 is not an http(s):// address with no path or user"}
    end
  end

  defp addressing(value) when value in [nil, "", "virtual"], do: {:ok, :virtual}
  defp addressing("path"), do: {:ok, :path}
  defp addressing(_), do: {:error, "S3_ADDRESSING is virtual or path"}

  defp region(value) when value in [nil, ""], do: {:ok, "auto"}

  defp region(value) do
    if Regex.match?(~r/^[a-z0-9-]{1,40}$/, value),
      do: {:ok, value},
      else: {:error, "AWS_REGION is not a region name (auto, us-east-1)"}
  end

  @doc """
  The one line the boot logs and the doctor prints about where file bytes
  live: the store, and for the bucket its name and host (never a key).
  """
  @spec files_line(Aveline.Files.Setting.t()) :: String.t()
  def files_line(%Aveline.Files.Setting{store: :database, bucket: nil}),
    do: "files: kept in the database (FILE_STORE=database)"

  def files_line(%Aveline.Files.Setting{store: :database, bucket: bucket}),
    do: "files: new ones kept in the database (FILE_STORE=database); the bucket #{where(bucket)} is still read"

  def files_line(%Aveline.Files.Setting{store: :s3, bucket: bucket}),
    do: "files: kept in the bucket #{where(bucket)} (FILE_STORE=s3)"

  defp where(%Aveline.Files.Bucket{name: name, endpoint: endpoint}), do: "#{name} at #{endpoint.host}"

  @doc """
  The degraded modes the instance runs in, one line each, no values (the
  read-all hosts aside: host names and ranges, never a credential): what
  the boot logs and `Aveline.Release.doctor/0` prints. Empty: nothing to say.
  """
  @spec warnings(env()) :: [String.t()]
  def warnings(env) do
    on_fly? = present?(env, "FLY_APP_NAME")

    [
      not cloak_key?(env) &&
        "CLOAK_KEY is not set (or not base64 of 32 bytes): connections and charts are unavailable (docs/queries.md)",
      not present?(env, "POSTMARK_TOKEN") &&
        "no mail (POSTMARK_TOKEN unset): people sign in by the operator's link (Aveline.Release.sign_in_link)",
      Map.get(env, "SIGNUP") == "open" && "SIGNUP is open: anyone who proves an address can make an account",
      (on_fly? and not present?(env, "CLIENT_IP_HEADER")) &&
        "on Fly without CLIENT_IP_HEADER: every request shares one address for the sign-in and agent budgets (set fly-client-ip)",
      (on_fly? and Map.get(env, "PHX_SCHEME") == "http") && "on Fly with PHX_SCHEME=http: HTTPS is not forced",
      read_all_warning(env),
      own_server(env) == {:ok, :other_databases} &&
        "QUERY_OWN_SERVER is other_databases: connections may reach other databases on this instance's own database server, never its own database (docs/queries.md)"
    ]
    |> Enum.filter(&is_binary/1)
  end

  # The hosts as the operator wrote them (normalised): never a credential.
  defp read_all_warning(env) do
    case read_all_hosts(env) do
      {:ok, [_ | _] = hosts} ->
        "QUERY_READ_ALL_HOSTS: logins that read every table (pg_read_all_data) are accepted on " <>
          Aveline.Queries.AddressRules.render_allow(hosts) <> " (docs/queries.md)"

      _ ->
        false
    end
  end

  # ---------- Each setting ----------

  defp read_all_hosts(env) do
    case Aveline.Queries.AddressRules.parse_allow(Map.get(env, "QUERY_READ_ALL_HOSTS")) do
      {:ok, hosts} ->
        {:ok, hosts}

      {:error, _entry} ->
        {:error, "QUERY_READ_ALL_HOSTS is not a comma-separated list of host names, addresses or CIDRs"}
    end
  end

  defp own_server(env) do
    case Aveline.Queries.AddressRules.parse_own_server(Map.get(env, "QUERY_OWN_SERVER")) do
      {:ok, own} -> {:ok, own}
      :error -> {:error, "QUERY_OWN_SERVER is refuse or other_databases"}
    end
  end

  defp required(env, name, parse, shape) do
    case Map.get(env, name) do
      value when is_binary(value) and value != "" ->
        case parse.(value) do
          {:ok, parsed} -> {:ok, parsed}
          _ -> {:error, "#{name} is not #{shape}"}
        end

      _ ->
        {:error, "#{name} is required: #{shape}"}
    end
  end

  defp optional(env, name, parse, shape) do
    case Map.get(env, name) do
      value when value in [nil, ""] -> {:ok, nil}
      value -> required(env, name, parse, shape) |> keep(value)
    end
  end

  defp keep({:ok, _}, value), do: {:ok, value}
  defp keep(error, _value), do: error

  defp integer(env, name, default, range) do
    case Map.get(env, name) do
      value when value in [nil, ""] ->
        {:ok, default}

      value ->
        case Integer.parse(String.trim(value)) do
          {n, ""} -> if n in range, do: {:ok, n}, else: {:error, "#{name} is not a whole number in #{inspect(range)}"}
          _ -> {:error, "#{name} is not a whole number in #{inspect(range)}"}
        end
    end
  end

  defp one_of(env, name, default, allowed) do
    value = Map.get(env, name, default)
    if value in allowed, do: {:ok, value}, else: {:error, "#{name} is #{Enum.join(allowed, " or ")}"}
  end

  defp origins(env) do
    case Map.get(env, "CHECK_ORIGIN") do
      value when value in [nil, ""] ->
        {:ok, nil}

      raw ->
        list = raw |> String.split(",", trim: true) |> Enum.map(&String.trim/1)

        if list != [] and Enum.all?(list, &Regex.match?(~r{^https?://[^/\s]+$}, &1)),
          do: {:ok, list},
          else: {:error, "CHECK_ORIGIN is not a comma-separated list of origins (https://host[:port])"}
    end
  end

  defp long_enough(secret), do: if(byte_size(secret) >= 64, do: {:ok, secret})
  defp address(from), do: if(String.contains?(from, "@"), do: {:ok, from})

  defp database_url(url) do
    if Regex.match?(~r{^(ecto|postgres|postgresql)://[^/\s]+/[^/\s]+}, url), do: {:ok, url}
  end

  defp host(host) do
    if Regex.match?(~r/^[A-Za-z0-9]([A-Za-z0-9.-]*[A-Za-z0-9])?$/, host), do: {:ok, String.downcase(host)}
  end

  defp mail(env) do
    case Map.get(env, "POSTMARK_TOKEN") do
      token when is_binary(token) and token != "" -> {:postmark, token}
      _ -> :off
    end
  end

  defp present?(env, name), do: Map.get(env, name) not in [nil, ""]

  defp cloak_key?(env) do
    with value when is_binary(value) <- Map.get(env, "CLOAK_KEY"),
         {:ok, key} <- Base.decode64(value) do
      byte_size(key) == 32
    else
      _ -> false
    end
  end
end
