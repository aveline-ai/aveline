defmodule Aveline.AddressRulesTest do
  @moduledoc """
  Where a connection may point (`Aveline.Queries.AddressRules`,
  docs/queries.md), table-driven: every kind of address that is not on
  the public internet is refused by default; the operator's allow list
  lets named hosts and ranges through; the instance's own database is
  refused always; ports outside the list are refused; TLS is required
  where the operator allowed nothing. And what a connection's template
  may hold (`Aveline.Queries.Rules.check_template/1`), and the saved
  query rules the runner relies on.
  """
  use ExUnit.Case, async: true

  alias Aveline.Queries.AddressRules, as: A
  alias Aveline.Queries.Rules, as: Q

  defp ip!(text) do
    {:ok, ip} = A.parse_ip(text)
    ip
  end

  @kinds [
    {"127.0.0.1", :loopback},
    {"127.255.255.254", :loopback},
    {"::1", :loopback},
    {"::ffff:127.0.0.1", :loopback},
    {"10.0.0.1", :private},
    {"10.255.255.255", :private},
    {"172.16.0.1", :private},
    {"172.31.255.255", :private},
    {"172.15.255.255", :public},
    {"172.32.0.1", :public},
    {"192.168.1.1", :private},
    {"::ffff:192.168.1.1", :private},
    {"100.64.0.1", :private},
    {"169.254.0.1", :link_local},
    {"169.254.169.254", :metadata},
    {"fc00::1", :unique_local},
    {"fd00:ec2::254", :unique_local},
    {"fe80::1", :link_local},
    {"0.0.0.0", :unspecified},
    {"::", :unspecified},
    {"224.0.0.1", :multicast},
    {"ff02::1", :multicast},
    {"240.0.0.1", :reserved},
    {"2001:db8::1", :reserved},
    {"8.8.8.8", :public},
    {"203.0.113.9", :public},
    {"2606:4700:4700::1111", :public}
  ]

  test "every kind of address" do
    for {text, kind} <- @kinds, do: assert(A.classify(ip!(text)) == kind, text)
  end

  test "the allow list: hosts and CIDRs, a bad entry named" do
    assert {:ok, []} = A.parse_allow(nil)
    assert {:ok, []} = A.parse_allow(" , ")

    assert {:ok, [{:host, "db.internal"}, {:cidr, {10, 0, 0, 0}, 8}, {:cidr, {192, 168, 1, 5}, 32}, {:cidr, _, 8}]} =
             A.parse_allow("DB.Internal, 10.0.0.0/8, 192.168.1.5, fd00::/8")

    assert {:error, "10.0.0.0/33"} = A.parse_allow("db, 10.0.0.0/33")
    assert {:error, "a b"} = A.parse_allow("a b")
    assert {:error, "::1/129"} = A.parse_allow("::1/129")
  end

  test "in_cidr? and allowed? by name and by range" do
    assert A.in_cidr?(ip!("10.1.2.3"), ip!("10.0.0.0"), 8)
    refute A.in_cidr?(ip!("11.0.0.1"), ip!("10.0.0.0"), 8)
    assert A.in_cidr?(ip!("fd12::1"), ip!("fd00::"), 8)
    refute A.in_cidr?(ip!("10.0.0.1"), ip!("fd00::"), 8)
    assert A.in_cidr?(ip!("1.2.3.4"), ip!("0.0.0.0"), 0)

    {:ok, allow} = A.parse_allow("db.internal,10.0.0.0/8")
    assert A.allowed?("DB.internal", ip!("192.168.0.9"), allow)
    assert A.allowed?("other", ip!("10.9.9.9"), allow)
    refute A.allowed?("other", ip!("192.168.0.9"), allow)
  end

  @instance %{ips: [{127, 0, 0, 1}], port: 5432, database: "aveline", exact: true}
  @ports A.default_ports()

  defp check(host, ip, opts \\ []) do
    {:ok, allow} = A.parse_allow(Keyword.get(opts, :allow, ""))

    A.check(
      host,
      ip!(ip),
      Keyword.get(opts, :port, 5432),
      Keyword.get(opts, :db, "app"),
      Keyword.get(opts, :tls, :on),
      allow,
      @ports,
      @instance
    )
  end

  test "check: public with TLS; a port outside the list; TLS required where nothing is allowed" do
    assert check("db.example.com", "203.0.113.9") == {:ok, :tls}
    assert check("db.example.com", "203.0.113.9", tls: :verify) == {:ok, :tls}
    assert check("db.example.com", "203.0.113.9", port: 6432) == {:ok, :tls}
    assert check("db.example.com", "203.0.113.9", port: 22) == {:error, :port}
    assert check("db.example.com", "203.0.113.9", tls: :off) == {:error, :tls_required}
  end

  test "check: a private address refused without the allow list, let through with it" do
    for {text, kind} <- @kinds, kind != :public do
      assert check("h", text) == {:error, kind}, text
    end

    assert check("db.internal", "10.1.2.3", allow: "db.internal") == {:ok, :tls}
    assert check("x", "10.1.2.3", allow: "10.0.0.0/8") == {:ok, :tls}
    assert check("x", "10.1.2.3", allow: "10.0.0.0/8", tls: :off) == {:ok, :plain}
    assert check("x", "10.1.2.3", allow: "10.0.0.0/8", port: 22) == {:error, :port}
  end

  test "check: the instance's own database SERVER is refused always: any port, any database, allowed or not" do
    instance = %{ips: [{10, 0, 0, 5}], host: "db.internal", port: 5432, database: "aveline"}
    {:ok, allow} = A.parse_allow("10.0.0.0/8,db.internal")
    refuse = fn host, ip, port, db -> A.check(host, ip!(ip), port, db, :off, allow, @ports, instance) end

    assert refuse.("10.0.0.5", "10.0.0.5", 5432, "aveline") == {:error, :instance}
    # Another database name or port on that server: the password-guessing route.
    assert refuse.("10.0.0.5", "10.0.0.5", 5432, "postgres") == {:error, :instance}
    assert refuse.("10.0.0.5", "10.0.0.5", 5433, "other") == {:error, :instance}
    # Its host name as configured, whatever it resolved to this time.
    assert refuse.("DB.internal", "10.0.0.9", 6432, "x") == {:error, :instance}
    # A neighbour in the allowed range is the owner's to query.
    assert refuse.("10.0.0.6", "10.0.0.6", 5432, "aveline") == {:ok, :plain}

    # An instance on loopback: every loopback address, v4 and v6.
    local = %{ips: [{127, 0, 0, 1}], host: "localhost", port: 5432, database: "aveline"}
    {:ok, all} = A.parse_allow("127.0.0.0/8,::1/128,localhost")

    for ip <- ["127.0.0.1", "127.0.0.2", "::1"] do
      assert A.check("x", ip!(ip), 5433, "other", :off, all, @ports, local) == {:error, :instance}, ip
    end
  end

  test "an IPv4-mapped IPv6 address is the IPv4 address it names, for every rule" do
    instance = %{ips: [{10, 0, 0, 5}], host: "db.internal", port: 5432, database: "aveline"}
    mapped = fn v4 -> ip!("::ffff:" <> v4) end

    assert A.normalize(mapped.("10.0.0.5")) == {10, 0, 0, 5}
    assert A.normalize({0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}) == {0x2001, 0xDB8, 0, 0, 0, 0, 0, 1}

    for {allow, ip, expected} <- [
          # The instance's own server, written mapped: refused, allowed or not.
          {"10.0.0.0/8", mapped.("10.0.0.5"), {:error, :instance}},
          {"::ffff:0:0/96", mapped.("10.0.0.5"), {:error, :instance}},
          {"", mapped.("10.0.0.5"), {:error, :instance}},
          # An instance listed mapped, reached plainly: the same server.
          {"10.0.0.0/8", ip!("10.0.0.5"), {:error, :instance}},
          # A neighbour, mapped: judged as the IPv4 address it is.
          {"10.0.0.0/8", mapped.("10.0.0.6"), {:ok, :plain}},
          {"", mapped.("10.0.0.6"), {:error, :private}},
          {"", mapped.("127.0.0.1"), {:error, :loopback}}
        ] do
      {:ok, list} = A.parse_allow(allow)
      inst = if ip == ip!("10.0.0.5"), do: %{instance | ips: [mapped.("10.0.0.5")]}, else: instance
      assert A.check("x", ip, 5432, "app", :off, list, @ports, inst) == expected, "#{allow} #{inspect(ip)}"
    end
  end

  test "check: the suite's and dev's exact rule (never a release) refuses the exact database alone" do
    assert check("localhost", "127.0.0.1", db: "aveline", allow: "localhost,127.0.0.0/8") == {:error, :instance}
    assert check("localhost", "127.0.0.1", db: "aveline", allow: "localhost", tls: :off) == {:error, :instance}
    assert check("localhost", "127.0.0.1", db: "other", allow: "localhost", tls: :off) == {:ok, :plain}
    assert check("localhost", "127.0.0.1", db: "aveline", allow: "localhost", port: 5433) == {:ok, :tls}
  end

  test "the exact rule is compiled in for the suite and dev alone: a release never has it" do
    for file <- ~w(config/config.exs config/prod.exs config/runtime.exs), File.exists?(file) do
      refute File.read!(file) =~ "queries_exact_instance_rule", file
    end

    assert Aveline.Queries.Dial.instance().exact == true
  end

  test "a name that resolves to a private address is judged by the address" do
    {:ok, ip} = Aveline.Queries.Dial.resolve("localhost")
    assert A.check("localhost", ip, 5432, "app", :on, [], @ports, @instance) == {:error, :loopback}
    assert {:error, "That host name does not resolve."} = Aveline.Queries.Dial.resolve("no-such-host.invalid")
  end

  test "every refusal has its sentence" do
    for kind <- [:loopback, :private, :link_local, :metadata, :unique_local, :unspecified, :multicast, :reserved] do
      assert A.sentence(kind) =~ "QUERY_CONNECTION_ALLOW"
    end

    assert A.sentence(:instance) =~ "own database"
    assert A.sentence(:port) =~ "port"
    assert A.sentence(:tls_required) =~ "TLS"
  end

  describe "a connection's template" do
    test "the parts, and the TLS a template asks for" do
      assert {:ok, %{user: "reader", host: "db.example.com", port: 5432, database: "app", tls: :on}} =
               Q.check_template("postgres://reader:<password>@DB.example.com/app")

      assert {:ok, %{port: 6432, tls: :off}} = Q.check_template("postgresql://r:<password>@h:6432/app?sslmode=disable")
      assert {:ok, %{tls: :verify}} = Q.check_template("postgres://r:<password>@h/app?sslmode=verify-full")

      for mode <- ~w(allow prefer require verify-ca),
          do: assert({:ok, %{tls: :on}} = Q.check_template("postgres://r:<password>@h/app?sslmode=#{mode}"))
    end

    test "refused: no placeholder, the password written in, another scheme, no host or database, other params" do
      for url <- [
            "postgres://reader:secret@h/app",
            "postgres://reader@h/app",
            "mysql://r:<password>@h/app",
            "http://r:<password>@h/app",
            "postgres://r:<password>@/app",
            "postgres://r:<password>@h/",
            "postgres://r:<password>@h/app?sslmode=never",
            "postgres://r:<password>@h/app?sslmode=disable&application_name=x",
            "postgres://r:<password>@h/app?options=-c%20role%3Dadmin",
            "not a url",
            nil
          ] do
        assert {:error, _} = Q.check_template(url), inspect(url)
      end
    end

    test "a password and a whole connection" do
      assert {:ok, "s3cret"} = Q.check_password("s3cret")
      assert {:error, _} = Q.check_password("")
      assert {:error, _} = Q.check_password("a\nb")
      assert {:error, _} = Q.check_password(nil)

      assert {:ok, %{name: "analytics", host: "h", password: "p"}} =
               Q.check_connection(%{
                 "name" => "analytics",
                 "description" => "d",
                 "url" => "postgres://r:<password>@h/app",
                 "password" => "p"
               })

      assert {:error, _} = Q.check_connection(%{"name" => "Analytics", "description" => "d"})
    end
  end

  describe "saved query rules" do
    test "names, SQL and the wrapper" do
      assert {:ok, "by-day"} = Q.check_name("by-day")
      for bad <- ["By-day", "1day", "a b", String.duplicate("a", 41), nil], do: assert({:error, _} = Q.check_name(bad))

      assert Q.body("SELECT 1 ;  ") == "SELECT 1"
      assert {:error, _} = Q.check_sql("")
      assert {:error, _} = Q.check_sql(String.duplicate("x", 10_001))
      assert {:ok, "SELECT 1"} = Q.check_sql("  SELECT 1\r\n")

      wrapped = Q.wrapped("SELECT 1;", "abc123")
      assert String.starts_with?(wrapped, Q.wrapper_prefix("abc123"))
      assert wrapped =~ "q_abc123 LIMIT #{Q.max_rows() + 1}"
      assert wrapped =~ "OPERATOR(pg_catalog.<=) #{Q.max_result_bytes()}"
      refute wrapped =~ ~r/(?<!pg_catalog\.)\b(octet_length|sum|row_to_json)\(/
      refute wrapped =~ "SELECT 1;"
    end
  end

  describe "the identity check fails closed (instance_check/2)" do
    test "the instance's own database is refused; a different one passes; anything unknown is refused" do
      me = {"aveline_prod", "7691056949800126966"}

      assert A.instance_check({:ok, me}, {:ok, me}) == {:error, :instance}
      assert A.instance_check({:ok, {"analytics", "1"}}, {:ok, me}) == :ok
      assert A.instance_check({:ok, {"aveline_prod", "1"}}, {:ok, me}) == :ok
      # The instance's own identity could not be read: never skipped.
      assert A.instance_check({:ok, me}, :error) == {:error, :identity}
      assert A.instance_check({:ok, {"analytics", "1"}}, :error) == {:error, :identity}
      # The session would not say who it is.
      assert A.instance_check(:error, {:ok, me}) == {:error, :identity}
      assert A.instance_check(:error, :error) == {:error, :identity}
      assert A.sentence(:identity) =~ "not queried"
    end
  end
end
