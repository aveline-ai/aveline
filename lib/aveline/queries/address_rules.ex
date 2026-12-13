defmodule Aveline.Queries.AddressRules do
  @moduledoc """
  Pure: data in, data out. Where a connection may point (docs/queries.md,
  "Where a connection may point"). The instance dials an address a
  workspace owner names, so it is a server-side request forgery risk: by
  default it refuses every address that is not on the public internet
  (loopback, private ranges, link-local and the cloud metadata address,
  unique-local and other non-global IPv6, the unspecified address,
  multicast), every port but the allowed ones (5432, 5433, 6432 by
  default), and always the instance's own database. The instance's
  operator may allow named hosts and CIDRs (`QUERY_CONNECTION_ALLOW`):
  the normal case for a self-hoster whose projects' databases sit on a
  private network.

  The rule is asked of the address the name resolved to at dial time,
  and the dial goes to that address (`Aveline.Queries.Dial`), so a DNS
  answer cannot change between the check and the use.

  TLS: required for every address not allowed by name or range (a
  `sslmode=disable` is refused there); an allowed address may say
  `sslmode=disable`, and is dialled without TLS unless its template asks.

  Two more operator settings, passed in as data (`t:operator/0`), never
  read here: `QUERY_OWN_SERVER` (`:refuse`, the default: the instance's
  own database server is refused whole; `:other_databases`: on that server
  only a database that is not the instance's own) and
  `QUERY_READ_ALL_HOSTS` (`read_all_host?/3`: where the role guard accepts
  a login that is a member of `pg_read_all_data`; matched by the same
  matcher as the allow list).
  """

  import Bitwise

  @type ip :: :inet.ip_address()
  @type allow :: {:host, String.t()} | {:cidr, ip(), non_neg_integer()}
  @type own_server :: :refuse | :other_databases

  @typedoc """
  The operator's settings for where a connection may point, read at boot
  (config/runtime.exs, `Aveline.BootConfig`) and handed in by the dial:
  `QUERY_CONNECTION_ALLOW`, `QUERY_CONNECTION_PORTS`, `QUERY_OWN_SERVER`
  and `QUERY_READ_ALL_HOSTS`.
  """
  @type operator :: %{
          required(:allow) => [allow()],
          required(:ports) => [pos_integer()],
          required(:own_server) => own_server(),
          required(:read_all) => [allow()]
        }
  @type refusal ::
          :loopback
          | :private
          | :link_local
          | :metadata
          | :unique_local
          | :unspecified
          | :multicast
          | :reserved
          | :port
          | :instance
          | :identity
          | :tls_required

  @doc """
  Whether a session may be queried, by its identity and the instance's:
  `:ok` only when both are known and differ. The same identity is
  `{:error, :instance}`; either unknown is `{:error, :identity}` (the
  check is never skipped).
  """
  @spec instance_check({:ok, {String.t(), String.t()}} | :error, {:ok, {String.t(), String.t()}} | :error) ::
          :ok | {:error, :instance | :identity}
  def instance_check({:ok, id}, {:ok, id}), do: {:error, :instance}
  def instance_check({:ok, {_, _}}, {:ok, {_, _}}), do: :ok
  def instance_check(_session, _instance), do: {:error, :identity}

  @doc "The ports a connection may use when the operator names none."
  @spec default_ports() :: [pos_integer()]
  def default_ports, do: [5432, 5433, 6432]

  @doc """
  The operator's allow list (`QUERY_CONNECTION_ALLOW`, comma-separated):
  host names (any case) and CIDRs (`10.0.0.0/8`, `fd00::/8`, or a bare
  address for one). `{:ok, list}` or `{:error, entry}` naming the first
  entry that is neither.
  """
  @spec parse_allow(String.t() | nil) :: {:ok, [allow()]} | {:error, String.t()}
  def parse_allow(nil), do: {:ok, []}

  def parse_allow(raw) when is_binary(raw) do
    raw
    |> String.split(",", trim: true)
    |> Enum.map(&String.trim/1)
    |> Enum.reject(&(&1 == ""))
    |> Enum.reduce_while({:ok, []}, fn entry, {:ok, acc} ->
      case allow_entry(entry) do
        {:ok, a} -> {:cont, {:ok, acc ++ [a]}}
        :error -> {:halt, {:error, entry}}
      end
    end)
  end

  defp allow_entry(entry) do
    case String.split(entry, "/", parts: 2) do
      [addr, bits] ->
        with {:ok, ip} <- parse_ip(addr),
             {n, ""} <- Integer.parse(bits),
             true <- n >= 0 and n <= max_bits(ip) do
          {:ok, {:cidr, ip, n}}
        else
          _ -> :error
        end

      [addr] ->
        case parse_ip(addr) do
          {:ok, ip} ->
            {:ok, {:cidr, ip, max_bits(ip)}}

          :error ->
            if Regex.match?(~r/^[A-Za-z0-9]([A-Za-z0-9.-]{0,252})$/, addr),
              do: {:ok, {:host, String.downcase(addr)}},
              else: :error
        end
    end
  end

  @doc "An address in text, as a tuple: `{:ok, ip}` or `:error`."
  @spec parse_ip(String.t()) :: {:ok, ip()} | :error
  def parse_ip(text) when is_binary(text) do
    case :inet.parse_strict_address(String.to_charlist(String.trim(text, "[") |> String.trim("]"))) do
      {:ok, ip} -> {:ok, ip}
      {:error, _} -> :error
    end
  end

  @doc "An IPv4-mapped IPv6 address (`::ffff:a.b.c.d`) as the IPv4 address it is; any other as it is."
  @spec normalize(ip()) :: ip()
  def normalize({0, 0, 0, 0, 0, 0xFFFF, hi, lo}), do: {hi >>> 8, hi &&& 0xFF, lo >>> 8, lo &&& 0xFF}
  def normalize(ip), do: ip

  @doc """
  `QUERY_OWN_SERVER`: `refuse` (or unset: the default) or
  `other_databases`. `{:ok, setting}` or `:error`.
  """
  @spec parse_own_server(String.t() | nil) :: {:ok, own_server()} | :error
  def parse_own_server(value) when value in [nil, "", "refuse"], do: {:ok, :refuse}
  def parse_own_server("other_databases"), do: {:ok, :other_databases}
  def parse_own_server(_), do: :error

  @doc "An allow list as the operator would write it (hosts and CIDRs, comma-separated): what the boot log says."
  @spec render_allow([allow()]) :: String.t()
  def render_allow(list) do
    Enum.map_join(list, ", ", fn
      {:host, h} -> h
      {:cidr, ip, bits} -> "#{:inet.ntoa(ip)}/#{bits}"
    end)
  end

  defp max_bits({_, _, _, _}), do: 32
  defp max_bits({_, _, _, _, _, _, _, _}), do: 128

  @doc """
  What kind of address `ip` is: `:public`, or the refusal it earns by
  default. An IPv4 address written as IPv6 (`::ffff:a.b.c.d`) is judged as
  the IPv4 address it is.
  """
  @spec classify(ip()) :: :public | refusal()
  def classify({0, 0, 0, 0, 0, 0xFFFF, hi, lo}), do: classify({hi >>> 8, hi &&& 0xFF, lo >>> 8, lo &&& 0xFF})
  def classify({127, _, _, _}), do: :loopback
  def classify({10, _, _, _}), do: :private
  def classify({172, b, _, _}) when b in 16..31, do: :private
  def classify({192, 168, _, _}), do: :private
  def classify({169, 254, 169, 254}), do: :metadata
  def classify({169, 254, _, _}), do: :link_local
  def classify({100, b, _, _}) when b in 64..127, do: :private
  def classify({0, _, _, _}), do: :unspecified
  def classify({a, _, _, _}) when a in 224..239, do: :multicast
  def classify({a, _, _, _}) when a >= 240, do: :reserved
  def classify({192, 0, 0, _}), do: :reserved
  def classify({198, b, _, _}) when b in [18, 19], do: :reserved
  def classify({_, _, _, _}), do: :public
  def classify({0, 0, 0, 0, 0, 0, 0, 1}), do: :loopback
  def classify({0, 0, 0, 0, 0, 0, 0, 0}), do: :unspecified
  # The metadata service's IPv6 address (AWS: fd00:ec2::254) is in fc00::/7.
  def classify({a, _, _, _, _, _, _, _}) when (a &&& 0xFE00) == 0xFC00, do: :unique_local
  def classify({a, _, _, _, _, _, _, _}) when (a &&& 0xFFC0) == 0xFE80, do: :link_local
  def classify({a, _, _, _, _, _, _, _}) when (a &&& 0xFF00) == 0xFF00, do: :multicast
  # 64:ff9b::/96 (NAT64) and 2001:db8::/32 (documentation) reach nothing public of their own.
  def classify({0x64, 0xFF9B, _, _, _, _, _, _}), do: :reserved
  def classify({0x2001, 0xDB8, _, _, _, _, _, _}), do: :reserved
  def classify({a, _, _, _, _, _, _, _}) when (a &&& 0xE000) == 0x2000, do: :public
  def classify({_, _, _, _, _, _, _, _}), do: :reserved

  @doc "Whether `ip` lies in the CIDR `{net, bits}`."
  @spec in_cidr?(ip(), ip(), non_neg_integer()) :: boolean()
  def in_cidr?(ip, net, bits) when tuple_size(ip) == tuple_size(net) do
    size = max_bits(ip)
    shift = size - bits
    to_int(ip) >>> shift == to_int(net) >>> shift
  end

  def in_cidr?(_ip, _net, _bits), do: false

  defp to_int({a, b, c, d}), do: (a <<< 24) + (b <<< 16) + (c <<< 8) + d

  defp to_int({a, b, c, d, e, f, g, h}),
    do: Enum.reduce([a, b, c, d, e, f, g, h], 0, fn part, acc -> (acc <<< 16) + part end)

  @doc "Whether the operator allowed this host name or this address."
  @spec allowed?(String.t(), ip(), [allow()]) :: boolean()
  def allowed?(host, ip, allow) do
    name = String.downcase(host)

    Enum.any?(allow, fn
      {:host, h} -> h == name
      {:cidr, net, bits} -> in_cidr?(ip, net, bits)
    end)
  end

  @typedoc """
  Where the instance's own database is: its host as configured, the
  addresses it resolves to now, its port and database name. `exact` is
  the suite's alone (config/test.exs, read at compile time): its queries'
  database lives on the instance's own server, so there only the same
  address, port AND database name is refused.
  """
  @type instance :: %{
          required(:ips) => [ip()],
          required(:port) => pos_integer(),
          required(:database) => String.t(),
          optional(:host) => String.t(),
          optional(:exact) => boolean()
        }

  @doc """
  The rule, at dial time, for a connection to `host` (as written) that
  resolved to `ip`, on `port`, naming `database`, wanting `tls` (`:off`,
  `:on` or `:verify`), under the operator's settings: `:ok` with how to
  dial (`{:ok, :tls | :plain}`), or `{:error, refusal}`.

    * The instance's own database SERVER (its host name as configured,
      every address it resolves to, at any port; when it is on a loopback
      address, every loopback address) is refused whole, allow list or
      not, while `own_server` is `:refuse` (else an owner could point a
      connection at the server with another name or port and guess
      passwords through the test door). With `:other_databases` only the
      instance's own DATABASE name is refused there (compared exactly, as
      Postgres compares a connection's database name); the session's own
      answer is asked again after connecting (`instance_check/2`).
    * A port outside `ports` is refused.
    * An address that is not public is refused unless allowed by name or
      range.
    * TLS is required for every address the operator did not allow.
  """
  @spec check(String.t(), ip(), pos_integer(), String.t(), :off | :on | :verify, operator(), instance()) ::
          {:ok, :tls | :plain} | {:error, refusal()}
  def check(host, ip, port, database, tls, operator, instance) do
    # An IPv4 address written as IPv6 (::ffff:a.b.c.d) is that IPv4
    # address, for every comparison below.
    ip = normalize(ip)
    instance = %{instance | ips: Enum.map(instance.ips, &normalize/1)}
    allowed = allowed?(host, ip, operator.allow)

    cond do
      own?(host, ip, port, database, instance, operator.own_server) -> {:error, :instance}
      port not in operator.ports -> {:error, :port}
      not allowed and classify(ip) != :public -> {:error, classify(ip)}
      not allowed and tls == :off -> {:error, :tls_required}
      tls == :off -> {:ok, :plain}
      true -> {:ok, :tls}
    end
  end

  # Whether the dial reaches what the instance refuses of its own: the
  # exact database (the suite's and dev's rule, whatever the setting), the
  # whole server (`:refuse`), or, on that server, the instance's own
  # database name (`:other_databases`).
  defp own?(host, ip, port, database, instance, own_server) do
    cond do
      Map.get(instance, :exact, false) ->
        ip in instance.ips and port == instance.port and database == instance.database

      not instance_server?(host, ip, instance) ->
        false

      own_server == :refuse ->
        true

      own_server == :other_databases ->
        database == instance.database
    end
  end

  @doc """
  Whether `host`, resolved to `ip`, is the instance's own database server
  as `check/7` knows it (its host name, an address it resolves to, any
  loopback address when it is on one): there a failed dial tells nothing
  of what the server said (`Aveline.Queries.DialFailure.told/2`). False
  under the suite's and dev's exact rule, where the server is the
  scratch databases' too.
  """
  @spec own_server?(String.t(), ip(), instance()) :: boolean()
  def own_server?(host, ip, instance) do
    not Map.get(instance, :exact, false) and
      instance_server?(host, normalize(ip), %{instance | ips: Enum.map(instance.ips, &normalize/1)})
  end

  defp instance_server?(host, ip, instance) do
    named = is_binary(instance[:host]) and String.downcase(host) == String.downcase(instance.host)
    loopback = Enum.any?(instance.ips, &(classify(&1) == :loopback)) and classify(ip) == :loopback
    named or ip in instance.ips or loopback
  end

  @doc """
  Whether the operator listed this connection's server in
  `QUERY_READ_ALL_HOSTS`: the same matcher as the allow list
  (`allowed?/3`: a host name entry by the name the template gives, whose
  resolution is the address dialled; a CIDR by the address dialled, an
  IPv4-mapped IPv6 address as the IPv4 address it is). Where the dial goes
  at all is `check/7`'s: this decides only what the role guard accepts.
  """
  @spec read_all_host?(String.t(), ip(), [allow()]) :: boolean()
  def read_all_host?(host, ip, read_all), do: allowed?(host, normalize(ip), read_all)

  @doc "What a person is told for a refusal (an owner reads it on the connection's test)."
  @spec sentence(refusal()) :: String.t()
  def sentence(:instance), do: "That is this Aveline instance's own database: it is never queryable."

  def sentence(:identity),
    do:
      "Could not tell whether that is this Aveline instance's own database (current_database() and " <>
        "pg_control_system() must answer, here and there), so it is not queried. Try again."

  def sentence(:port), do: "That port is not one queries may use (ask the instance's operator: QUERY_CONNECTION_PORTS)."

  def sentence(:tls_required),
    do: "This address needs TLS: remove sslmode=disable, or ask the operator to allow the host."

  def sentence(kind),
    do:
      "That address is #{label(kind)}: queries reach only public addresses unless the instance's operator " <>
        "allows the host (QUERY_CONNECTION_ALLOW). See docs/queries.md."

  defp label(:loopback), do: "this machine (loopback)"
  defp label(:private), do: "on a private network"
  defp label(:link_local), do: "link-local"
  defp label(:metadata), do: "the cloud metadata service"
  defp label(:unique_local), do: "a private IPv6 address"
  defp label(:unspecified), do: "unspecified"
  defp label(:multicast), do: "multicast"
  defp label(:reserved), do: "reserved"
end
