defmodule Aveline.FakeCert do
  @moduledoc """
  Self-signed server certificates for `Aveline.FakePg`'s TLS, written as
  DER by hand so a test can give one a shape no certificate tool will
  make: a subject attribute out of its X.520 bounds, the way some real
  servers' certificates are. An EC P-256 key, valid for a day either
  side of now, with the host as a DNS subject alternative name.
  """

  @common_name <<85, 4, 3>>
  @country_name <<85, 4, 6>>
  @printable_string 19

  @typedoc "What `:ssl` takes as a server's `cert` (or its chain, the leaf first) and `key`."
  @type t :: %{cert: binary() | [binary()], key: {:ECPrivateKey, binary()}}

  @doc """
  A certificate for `host` whose subject is `subject`: `{:common_name,
  text}` (a PrintableString, as Go writes a host name) or `{:country,
  text}` (any length: the standard says two letters).
  """
  @spec self_signed(String.t(), [{:common_name | :country, String.t()}]) :: t()
  def self_signed(host, subject) do
    {public, private} = :crypto.generate_key(:ecdh, :secp256r1)
    curve = oid(<<42, 134, 72, 206, 61, 3, 1, 7>>)
    spki = seq([seq([oid(<<42, 134, 72, 206, 61, 2, 1>>), curve]), tlv(3, [0, public])])
    alg = seq([oid(<<42, 134, 72, 206, 61, 4, 3, 2>>)])
    name = seq(for {type, text} <- subject, do: set([seq([oid(attribute(type)), tlv(@printable_string, text)])]))
    now = System.os_time(:second)
    validity = seq([time(now - 86_400), time(now + 86_400)])
    san = seq([oid(<<85, 29, 17>>), tlv(4, seq([tlv(0x82, host)]))])

    tbs =
      seq([tlv(0xA0, int(2)), int(:rand.uniform(1_000_000)), alg, name, validity, name, spki, tlv(0xA3, seq([san]))])

    signature = :crypto.sign(:ecdsa, :sha256, tbs, [private, :secp256r1])
    key = seq([int(1), tlv(4, private), tlv(0xA0, curve), tlv(0xA1, tlv(3, [0, public]))])
    %{cert: seq([tbs, alg, tlv(3, [0, signature])]), key: {:ECPrivateKey, key}}
  end

  defp attribute(:common_name), do: @common_name
  defp attribute(:country), do: @country_name

  defp time(unix) do
    {{y, mo, d}, {h, mi, s}} = :calendar.system_time_to_universal_time(unix, :second)
    text = :io_lib.format("~2..0B~2..0B~2..0B~2..0B~2..0B~2..0BZ", [rem(y, 100), mo, d, h, mi, s])
    tlv(23, IO.iodata_to_binary(text))
  end

  defp seq(parts), do: tlv(0x30, parts)
  defp set(parts), do: tlv(0x31, parts)
  defp oid(bytes), do: tlv(6, bytes)
  defp int(n), do: tlv(2, positive(:binary.encode_unsigned(n)))

  defp positive(<<1::1, _::bitstring>> = bytes), do: <<0, bytes::binary>>
  defp positive(bytes), do: bytes

  defp tlv(tag, value) do
    value = IO.iodata_to_binary(value)
    <<tag, der_length(byte_size(value))::binary, value::binary>>
  end

  defp der_length(n) when n < 128, do: <<n>>
  defp der_length(n) when n < 256, do: <<0x81, n>>
  defp der_length(n), do: <<0x82, n::16>>
end
