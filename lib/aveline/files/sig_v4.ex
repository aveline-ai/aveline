defmodule Aveline.Files.SigV4 do
  @moduledoc """
  Pure: data in, data out. AWS Signature Version 4 for a request's
  `Authorization` header (docs.aws.amazon.com, "Signature Version 4
  signing process"), as S3 and S3-compatible stores (Tigris) check it:
  the canonical request, the string to sign, the signing key derived from
  the secret, the date and the scope, and the signature. The clock is an
  argument; nothing here reads the environment or sends anything.

  The path is encoded once, as S3 wants it (each byte outside the
  unreserved set as `%XY`, `/` kept; no normalisation of `.` or `//`):
  the object keys this app writes (`Aveline.Files.Rules.object_key/2`)
  hold only letters, digits, `-` and `/`, where every flavour of the
  algorithm agrees. Tested against AWS's published test suite
  (`test/aveline/files_sig_v4_test.exs`).
  """

  @enforce_keys [:method, :path, :query, :headers, :payload_hash]
  defstruct @enforce_keys

  @typedoc """
  A request to sign: the method (upper case), the path (not yet encoded),
  the query's pairs (not yet encoded), every header to sign (names in any
  case; `host` and `x-amz-date` among them), and the payload's sha256 in
  lower-case hex (S3 also wants it sent as `x-amz-content-sha256`).
  """
  @type t :: %__MODULE__{
          method: String.t(),
          path: String.t(),
          query: [{String.t(), String.t()}],
          headers: [{String.t(), String.t()}],
          payload_hash: String.t()
        }

  @typedoc "Who signs, and for what: the key pair, the region and the service (`s3`)."
  @type credentials :: %{
          access_key_id: String.t(),
          secret_access_key: String.t(),
          region: String.t(),
          service: String.t()
        }

  @typedoc "What signing produced: each step, for the tests and for a server that checks one."
  @type signed :: %{
          canonical_request: String.t(),
          string_to_sign: String.t(),
          signed_headers: String.t(),
          signature: String.t(),
          authorization: String.t()
        }

  @algorithm "AWS4-HMAC-SHA256"

  @doc "Sign `request` with `credentials` at `now` (which must also be its `x-amz-date` header)."
  @spec sign(t(), credentials(), DateTime.t()) :: signed()
  def sign(%__MODULE__{} = request, credentials, %DateTime{} = now) do
    {canonical_headers, signed_headers} = canonical_headers(request.headers)

    canonical_request =
      Enum.join(
        [
          request.method,
          encode_path(request.path),
          canonical_query(request.query),
          canonical_headers,
          signed_headers,
          request.payload_hash
        ],
        "\n"
      )

    scope = scope(credentials, now)
    string_to_sign = Enum.join([@algorithm, amz_date(now), scope, hex(sha256(canonical_request))], "\n")
    signature = credentials |> signing_key(now) |> hmac(string_to_sign) |> hex()

    %{
      canonical_request: canonical_request,
      string_to_sign: string_to_sign,
      signed_headers: signed_headers,
      signature: signature,
      authorization:
        "#{@algorithm} Credential=#{credentials.access_key_id}/#{scope}, " <>
          "SignedHeaders=#{signed_headers}, Signature=#{signature}"
    }
  end

  @doc "The `x-amz-date` form of a moment: `20150830T123600Z`."
  @spec amz_date(DateTime.t()) :: String.t()
  def amz_date(%DateTime{} = now), do: Calendar.strftime(now, "%Y%m%dT%H%M%SZ")

  @doc "A payload's sha256, lower-case hex: the `x-amz-content-sha256` value."
  @spec payload_hash(iodata()) :: String.t()
  def payload_hash(body), do: body |> sha256() |> hex()

  @doc "One component encoded as SigV4 wants: RFC 3986's unreserved characters kept, every other byte `%XY`."
  @spec encode(String.t()) :: String.t()
  def encode(text), do: URI.encode(text, &URI.char_unreserved?/1)

  @doc "A path encoded segment by segment, `/` kept."
  @spec encode_path(String.t()) :: String.t()
  def encode_path(""), do: "/"
  def encode_path(path), do: path |> String.split("/") |> Enum.map_join("/", &encode/1)

  defp canonical_query(pairs) do
    pairs
    |> Enum.map(fn {k, v} -> {encode(k), encode(v)} end)
    |> Enum.sort()
    |> Enum.map_join("&", fn {k, v} -> k <> "=" <> v end)
  end

  # Names lower-cased, values trimmed with inner runs of spaces made one,
  # sorted by name; a name sent twice is one line, its values joined by ",".
  defp canonical_headers(headers) do
    grouped =
      headers
      |> Enum.map(fn {name, value} -> {String.downcase(name), squeeze(value)} end)
      |> Enum.group_by(&elem(&1, 0), &elem(&1, 1))
      |> Enum.sort_by(&elem(&1, 0))

    lines = Enum.map_join(grouped, "", fn {name, values} -> name <> ":" <> Enum.join(values, ",") <> "\n" end)
    {lines, Enum.map_join(grouped, ";", &elem(&1, 0))}
  end

  defp squeeze(value), do: value |> String.trim() |> String.replace(~r/ +/, " ")

  defp scope(credentials, now),
    do: Enum.join([Calendar.strftime(now, "%Y%m%d"), credentials.region, credentials.service, "aws4_request"], "/")

  defp signing_key(credentials, now) do
    ("AWS4" <> credentials.secret_access_key)
    |> hmac(Calendar.strftime(now, "%Y%m%d"))
    |> hmac(credentials.region)
    |> hmac(credentials.service)
    |> hmac("aws4_request")
  end

  defp hmac(key, data), do: :crypto.mac(:hmac, :sha256, key, data)
  defp sha256(data), do: :crypto.hash(:sha256, data)
  defp hex(bytes), do: Base.encode16(bytes, case: :lower)
end
