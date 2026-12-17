defmodule Aveline.DialFailureTest do
  @moduledoc """
  Why a dial failed, as a closed reason (`Aveline.Queries.DialFailure`),
  and what the owner testing a connection reads for each
  (`Aveline.Queries.Refusal.dial/1`): from the driver's errors, and
  end to end against a fake server (`Aveline.FakePg`) for TLS, whose
  certificates `Aveline.FakeCert` makes.
  """
  use ExUnit.Case, async: false

  alias Aveline.FakeCert
  alias Aveline.FakePg
  alias Aveline.Queries.{AddressRules, Dial, DialFailure, Refusal}

  @reasons [
    :resolve,
    :unreachable,
    :tls_none,
    :tls_unreadable,
    :tls_unverified,
    :tls_failed,
    :sign_in,
    :no_database,
    :too_many,
    :refused,
    :not_postgres
  ]

  defp pg(code), do: %Postgrex.Error{postgres: %{code: code, message: "the server's own words"}}
  defp conn(message), do: DBConnection.ConnectionError.exception(message)

  # What Postgrex reported for each, as it words it (protocol.ex, conn_error/3).
  @decode_failure "ssl connect: TLS client: In state wait_cert at tls_handshake_1_3.erl:841 generated CLIENT ALERT: " <>
                    "Fatal - Certificate Unknown\n {{:\"Type not compatible with table constraint\", {:error, {:asn1, :bad_range}}}} - " <>
                    "{:tls_alert, {:certificate_unknown, ~c\"TLS client: ... failed_to_decode_certificate\"}}"

  test "the driver's errors, each to its reason" do
    rows = [
      {pg(:invalid_password), :sign_in},
      {pg(:invalid_authorization_specification), :sign_in},
      {pg(:invalid_catalog_name), :no_database},
      {pg(:too_many_connections), :too_many},
      {pg(:cannot_connect_now), :refused},
      {pg(:insufficient_privilege), :refused},
      {%Postgrex.Error{message: "ssl not available"}, :tls_none},
      {%Postgrex.Error{message: "SSL connection was established with unexpected ALPN protocol"}, :tls_failed},
      {%Postgrex.Error{message: "unexpected message"}, :not_postgres},
      {conn("tcp connect (10.0.0.1:5432): connection refused - :econnrefused"), :unreachable},
      {conn("tcp connect (10.0.0.1:5432): host is unreachable - :ehostunreach"), :unreachable},
      {conn("tcp connect (10.0.0.1:5432): timeout"), :unreachable},
      {conn("tcp recv: closed"), :unreachable},
      {conn("ssl recv: closed"), :unreachable},
      {conn(@decode_failure), :tls_unreadable},
      {conn("ssl connect: ... Unknown CA - {:tls_alert, {:unknown_ca, ~c\"...\"}}"), :tls_unverified},
      {conn("ssl connect: ... - {:tls_alert, {:certificate_expired, ~c\"...\"}}"), :tls_unverified},
      {conn("ssl connect: ... - {:tls_alert, {:bad_certificate, ~c\"...\"}}"), :tls_unverified},
      {conn("ssl connect: ... - {:tls_alert, {:handshake_failure, ~c\"... {:bad_cert, :hostname_check_failed}\"}}"),
       :tls_unverified},
      {conn("ssl connect: ... - {:tls_alert, {:protocol_version, ~c\"...\"}}"), :tls_failed},
      {conn("ssl connect: timeout"), :unreachable},
      {conn("unexpected message " <> String.duplicate("x", 10_000)), :not_postgres},
      {:timeout, :unreachable},
      {:anything, :not_postgres}
    ]

    for {error, reason} <- rows, do: assert(DialFailure.classify(error) == reason, inspect(error))
  end

  test "on the instance's own server, every refusal the server sends reads as one" do
    server = [:sign_in, :no_database, :too_many, :refused]

    for reason <- @reasons do
      assert DialFailure.told(reason, false) == reason
      assert DialFailure.told(reason, true) == if(reason in server, do: :refused, else: reason)
    end
  end

  test "each reason is its own sentence (pinned in queries_refusal_test.exs)" do
    sentences = Enum.map(@reasons, &Refusal.dial/1)
    assert length(Enum.uniq(sentences)) == length(@reasons)
  end

  test "the instance's own server, as the dial knows it: by name, address or loopback, never under the exact rule" do
    release = %{host: "db.internal", ips: [{10, 0, 0, 5}], port: 5432, database: "aveline", exact: false}

    assert AddressRules.own_server?("db.internal", {10, 0, 0, 9}, release)
    assert AddressRules.own_server?("other.example", {10, 0, 0, 5}, release)
    assert AddressRules.own_server?("other.example", {0, 0, 0, 0, 0, 0xFFFF, 0x0A00, 0x0005}, release)
    refute AddressRules.own_server?("other.example", {10, 0, 0, 6}, release)

    local = %{release | host: "localhost", ips: [{127, 0, 0, 1}]}
    assert AddressRules.own_server?("anything", {127, 0, 0, 2}, local)
    refute AddressRules.own_server?("anything", {127, 0, 0, 2}, %{local | exact: true})
  end

  describe "against a fake server" do
    setup do
      previous = Application.get_env(:aveline, :query_connection_ports)

      on_exit(fn ->
        Application.put_env(:aveline, :query_connection_ports, previous || AddressRules.default_ports())
      end)

      :ok
    end

    # Dial the fake on localhost (allowed in the suite: test_helper.exs)
    # with this sslmode; the error a test reads.
    defp dial(mode, sslmode) do
      {port, server} = FakePg.start(mode)
      Application.put_env(:aveline, :query_connection_ports, [port])
      url = "postgres://u:<password>@localhost:#{port}/x?sslmode=#{sslmode}"
      target = %{host: "localhost", port: port, database: "x", url: url, password: "p"}

      answer = open(target)
      FakePg.stop(server)
      answer
    end

    # In a process of its own that traps exits: a connection that fails may
    # take the one that asked for it along.
    defp open(target) do
      Task.async(fn ->
        Process.flag(:trap_exit, true)
        Dial.open(target, 5_000)
      end)
      |> Task.await(15_000)
    end

    test "the server's refusal at sign-in, by its code" do
      assert dial({:refuse, "28P01"}, "disable") == {:error, Refusal.dial(:sign_in)}
      assert dial({:refuse, "28000"}, "disable") == {:error, Refusal.dial(:sign_in)}
      assert dial({:refuse, "3D000"}, "disable") == {:error, Refusal.dial(:no_database)}
      assert dial({:refuse, "53300"}, "disable") == {:error, Refusal.dial(:too_many)}
      assert dial({:refuse, "57P03"}, "disable") == {:error, Refusal.dial(:refused)}
    end

    test "a server that offers no TLS, for require and verify-full" do
      assert dial(:no_tls, "require") == {:error, Refusal.dial(:tls_none)}
      assert dial(:no_tls, "verify-full") == {:error, Refusal.dial(:tls_none)}
    end

    test "a closed port" do
      {:ok, listen} = :gen_tcp.listen(0, ip: {127, 0, 0, 1})
      {:ok, port} = :inet.port(listen)
      :gen_tcp.close(listen)
      Application.put_env(:aveline, :query_connection_ports, [port])
      url = "postgres://u:<password>@localhost:#{port}/x?sslmode=disable"
      target = %{host: "localhost", port: port, database: "x", url: url, password: "p"}
      assert open(target) == {:error, Refusal.dial(:unreachable)}
    end

    # A host name longer than X.520's 64 characters as a certificate's
    # CommonName, a PrintableString, as Go writes it: Crunchy's
    # postgres-operator names its server certificates after the primary
    # service's FQDN (a Crunchy-style cluster, as Fly Managed Postgres
    # is). OTP 28.1.1 could not decode it ({asn1, bad_range}: read as
    # :tls_unreadable); 28.4.2 relaxed the bound (OTP-20049).
    @long_name "pg-0123456789abcdef-primary.fly-mpg-0123456789abcdef.svc.cluster.local"

    test "sslmode=require encrypts with a certificate whose CommonName is longer than 64 characters" do
      long = FakeCert.self_signed("localhost", common_name: @long_name)
      # TLS done, the fake refuses the sign-in: so the dial got past TLS.
      assert dial({:tls, long}, "require") == {:error, Refusal.dial(:sign_in)}
      # And in the chain the server sends (the client decodes each one).
      leaf = FakeCert.self_signed("localhost", common_name: "localhost")
      assert dial({:tls, %{leaf | cert: [leaf.cert, long.cert]}}, "require") == {:error, Refusal.dial(:sign_in)}
    end

    test "sslmode=require with a certificate that cannot be decoded says so" do
      # A country name must be two letters (or three, accepted): an empty
      # one is still refused by every released OTP's decoder. (Sent in the
      # chain after a good leaf: the fake's own TLS would not take it as
      # its certificate, and the client decodes every certificate sent.)
      leaf = FakeCert.self_signed("localhost", common_name: "localhost")
      bad = FakeCert.self_signed("localhost", common_name: "ca", country: "")
      assert dial({:tls, %{leaf | cert: [leaf.cert, bad.cert]}}, "require") == {:error, Refusal.dial(:tls_unreadable)}
    end

    test "sslmode=verify-full verifies: a self-signed certificate is not trusted" do
      cert = FakeCert.self_signed("localhost", common_name: "localhost")
      assert dial({:tls, cert}, "verify-full") == {:error, Refusal.dial(:tls_unverified)}
      # And require does not verify (libpq's require): the same server signs in.
      assert dial({:tls, cert}, "require") == {:error, Refusal.dial(:sign_in)}
    end
  end
end
