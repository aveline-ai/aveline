defmodule Aveline.Queries.Dial do
  @moduledoc """
  Dialing a workspace's connection (docs/queries.md): resolve its host
  once, ask the address rule (`Aveline.Queries.AddressRules.check/7`) of
  the address it resolved to, and connect to THAT address (the host name
  given to TLS for its name check), so a DNS answer cannot change
  between the check and the use. One Postgrex connection, no pool, no
  reconnect, unnamed prepared statements (so a pooler works), 5 s to
  connect. Then the connected session is asked who it is: a session whose
  database and system identifier are the instance's own is closed and
  refused, whatever address reached it.

  Call it from the process that will own the connection (a run's task):
  the connection is linked to it.
  """

  require Logger

  alias Aveline.Queries.{AddressRules, DialFailure, Refusal}

  @connect_timeout_ms 5_000

  # The suite's and dev's alone (config/test.exs, config/dev.exs): their
  # queries' databases share the instance's local server, so only the exact
  # database is refused there. Compiled in; no environment variable reaches
  # it, and a release (MIX_ENV=prod) never has it.
  @exact_instance_rule Application.compile_env(:aveline, :queries_exact_instance_rule, false)

  @typedoc "A connection as the store reads it, with its password."
  @type target :: %{host: String.t(), port: pos_integer(), database: String.t(), url: String.t(), password: String.t()}

  @typedoc """
  What a dial found: whether it is TLS, and whether the address dialled is
  one the operator listed in QUERY_READ_ALL_HOSTS (what the role guard is
  told).
  """
  @type dialled :: %{tls: boolean(), read_all: boolean()}

  @typedoc "Why a dial did not connect: an address rule's refusal, or what the dial met."
  @type failure :: {:address, AddressRules.refusal()} | {:dial, DialFailure.reason()}

  @doc """
  `{:ok, pid, dialled}` or `{:error, sentence}`. `timeout` bounds each
  statement the caller sends. A failed dial logs one line: its reason
  and the host, never the URL, the user or the server's words.
  """
  @spec open(target(), pos_integer()) :: {:ok, pid(), dialled()} | {:error, String.t()}
  def open(%{} = target, timeout) do
    operator = Aveline.Settings.query_operator()
    instance = instance()

    with {:ok, parsed} <- Aveline.Queries.Rules.check_template(target.url),
         {:ok, ip} <- resolve(parsed.host),
         {:ok, mode} <- rule(parsed, ip, operator, instance),
         own_server? = AddressRules.own_server?(parsed.host, ip, instance),
         {:ok, pid} <- parsed |> connect(ip, mode, target.password, timeout) |> told(own_server?),
         :ok <- not_the_instance(pid) do
      {:ok, pid, %{tls: mode == :tls, read_all: AddressRules.read_all_host?(parsed.host, ip, operator.read_all)}}
    else
      {:error, {:dial, reason}} ->
        failed(reason, reason, target)

      {:error, {:dial, reason, told}} ->
        failed(reason, told, target)

      {:error, {:address, refusal}} ->
        {:error, AddressRules.sentence(refusal)}

      # The template no longer parses (it was checked when it was saved).
      {:error, {:invalid, :url, _} = invalid} ->
        {:invalid, _code, sentence} = Refusal.render(invalid)
        {:error, sentence}
    end
  end

  # The log says what the dial met; the owner reads what they are told.
  defp failed(reason, told, target) do
    Logger.warning("query dial failed: #{reason} host=#{target.host |> to_string() |> String.slice(0, 255)}")
    {:error, Refusal.dial(told)}
  end

  # What the owner is told of a connect that failed (`DialFailure.told/2`).
  defp told({:error, {:dial, reason}}, own_server?),
    do: {:error, {:dial, reason, DialFailure.told(reason, own_server?)}}

  defp told(result, _own_server?), do: result

  defp rule(parsed, ip, operator, instance) do
    case AddressRules.check(parsed.host, ip, parsed.port, parsed.database, parsed.tls, operator, instance) do
      {:ok, mode} -> {:ok, mode}
      {:error, refusal} -> {:error, {:address, refusal}}
    end
  end

  @doc "The host's first address (IPv4 first, then IPv6), resolved now."
  @spec resolve(String.t()) :: {:ok, :inet.ip_address()} | {:error, {:dial, :resolve}}
  def resolve(host) do
    case AddressRules.parse_ip(host) do
      {:ok, ip} ->
        {:ok, ip}

      :error ->
        charlist = String.to_charlist(host)

        with {:error, _} <- :inet.getaddr(charlist, :inet),
             {:error, _} <- :inet.getaddr(charlist, :inet6) do
          {:error, {:dial, :resolve}}
        end
    end
  end

  @doc """
  How TLS is asked for each sslmode: none for `disable`; for `require`
  (and the modes read as it) encryption without verifying the
  certificate, as libpq's `require`; for `verify-full` the certificate
  checked against the system's CA store, and the host name against it.
  """
  @spec tls_options(:tls | :plain, :off | :on | :verify, String.t()) :: false | keyword()
  def tls_options(:plain, _tls, _host), do: false

  def tls_options(:tls, :verify, host) do
    [
      verify: :verify_peer,
      cacerts: :public_key.cacerts_get(),
      server_name_indication: String.to_charlist(host),
      customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)],
      depth: 3
    ]
  end

  def tls_options(:tls, _require, host), do: [verify: :verify_none, server_name_indication: String.to_charlist(host)]

  defp connect(parsed, ip, mode, password, timeout) do
    # What the connect's outcome comes with (`DialProtocol`).
    ref = make_ref()

    opts = [
      dial_owner: self(),
      dial_ref: ref,
      types: Postgrex.DefaultTypes,
      hostname: ip |> :inet.ntoa() |> to_string(),
      port: parsed.port,
      database: parsed.database,
      username: parsed.user,
      password: password,
      ssl: tls_options(mode, parsed.tls, parsed.host),
      timeout: timeout + 1_000,
      connect_timeout: @connect_timeout_ms,
      handshake_timeout: @connect_timeout_ms,
      pool_size: 1,
      backoff_type: :stop,
      # One dial, never retried: a failed sign-in is one try of a password.
      max_restarts: 0,
      prepare: :unnamed,
      show_sensitive_data_on_connection_error: false,
      socket_options: if(tuple_size(ip) == 8, do: [:inet6], else: []),
      # The connection's own processes (the sign-in happens there) are
      # bounded like the run's task: a server's flood kills them, not the node.
      spawn_opt: [max_heap_size: Aveline.Queries.Rules.max_heap()]
    ]

    case DBConnection.start_link(Aveline.Queries.DialProtocol, opts) do
      {:ok, pid} ->
        # The connect happens in the connection's own process
        # (`DialProtocol` says how it went); then a first query.
        with :ok <- connected(ref),
             {:ok, _} <- query_one(pid, ref) do
          {:ok, pid}
        else
          {:error, {:dial, _}} = failed -> stop(pid, failed)
        end

      {:error, error} ->
        {:error, {:dial, DialFailure.classify(error)}}
    end
  end

  defp query_one(pid, ref) do
    case Postgrex.query(pid, "SELECT 1", [], timeout: @connect_timeout_ms) do
      {:ok, _} = ok -> ok
      {:error, error} -> {:error, {:dial, DialFailure.classify(error)}}
    end
  catch
    :exit, _reason -> {:error, {:dial, exited(ref)}}
  end

  # The connect's outcome, as the connection's process sent it: past the
  # connect's and the handshake's time, nothing answered.
  defp connected(ref) do
    receive do
      {^ref, :connected} -> :ok
      {^ref, {:failed, reason}} -> {:error, {:dial, reason}}
    after
      2 * @connect_timeout_ms + 500 -> {:error, {:dial, :unreachable}}
    end
  end

  # A connection that exited: why, if its connect said so.
  defp exited(ref) do
    receive do
      {^ref, {:failed, reason}} -> reason
    after
      0 -> :unreachable
    end
  end

  @doc "Close a connection and answer `value`."
  @spec stop(pid(), term()) :: term()
  def stop(pid, value) do
    if Process.alive?(pid), do: GenServer.stop(pid, :normal, 2_000)
    value
  catch
    :exit, _ -> value
  end

  # The instance's own database, by what the session says it is: the same
  # database name and the same cluster (system identifier). Fails closed:
  # a session that will not say who it is, or an instance whose own
  # identity could not be read just now, is refused, never let through.
  defp not_the_instance(pid) do
    case AddressRules.instance_check(identity(fn sql -> Postgrex.query(pid, sql, []) end), instance_identity()) do
      :ok -> :ok
      {:error, refusal} -> stop(pid, {:error, {:address, refusal}})
    end
  end

  @identity_sql "SELECT current_database(), (SELECT system_identifier::text FROM pg_control_system())"

  @doc "Who a session's database is: `{:ok, {database, system identifier}}` or `:error`."
  @spec identity((String.t() -> {:ok, Postgrex.Result.t()} | {:error, term()})) ::
          {:ok, {String.t(), String.t()}} | :error
  def identity(query) do
    case query.(@identity_sql) do
      {:ok, %{rows: [[db, sys]]}} when is_binary(db) and is_binary(sys) -> {:ok, {db, sys}}
      _ -> :error
    end
  rescue
    # A pool that is gone or a connection that failed mid-ask: not known.
    _ -> :error
  catch
    :exit, _ -> :error
  end

  @doc """
  The instance's own database's identity, asked of `Aveline.Repo`:
  `{:ok, {database, system identifier}}`, kept for the node once read; a
  lookup that failed (the pool busy, the database restarting) is
  `:error` and is NOT kept, so the next dial asks again.
  """
  @spec instance_identity() :: {:ok, {String.t(), String.t()}} | :error
  def instance_identity do
    case :persistent_term.get({__MODULE__, :identity}, :unknown) do
      {:ok, _} = known ->
        known

      _ ->
        with {:ok, _} = known <- identity(fn sql -> Aveline.Repo.query(sql, []) end) do
          :persistent_term.put({__MODULE__, :identity}, known)
          known
        end
    end
  end

  @doc "Where the instance's own database is, by address: what the address rule refuses always."
  @spec instance() :: AddressRules.instance()
  def instance do
    config = Aveline.Repo.config()

    config =
      case Keyword.get(config, :url) do
        url when is_binary(url) -> Keyword.merge(config, Ecto.Repo.Supervisor.parse_url(url))
        _ -> config
      end

    host = Keyword.get(config, :hostname, "localhost")

    ips =
      case AddressRules.parse_ip(host) do
        {:ok, ip} ->
          [ip]

        :error ->
          for family <- [:inet, :inet6],
              {:ok, ips} <- [:inet.getaddrs(String.to_charlist(host), family)],
              ip <- ips,
              do: ip
      end

    %{
      host: host,
      ips: ips,
      port: Keyword.get(config, :port, 5432),
      database: Keyword.get(config, :database, ""),
      exact: @exact_instance_rule
    }
  end
end
