defmodule Aveline.Files.S3Request do
  @moduledoc """
  Pure: data in, data out. One signed S3 request, ready to send: the URL
  (the bucket as a virtual host, `<bucket>.<host>`, or in the path,
  `<host>/<bucket>`, as the bucket's `addressing` says), and the headers
  S3 checks (`host`, `x-amz-date`, `x-amz-content-sha256`, any extra
  ones) with the `authorization` that signs them all
  (`Aveline.Files.SigV4`). The clock is an argument.
  """

  alias Aveline.Files.{Bucket, SigV4}

  @enforce_keys [:method, :url, :headers]
  defstruct @enforce_keys

  @type method :: :get | :put | :head | :delete

  @type t :: %__MODULE__{method: method(), url: String.t(), headers: [{String.t(), String.t()}]}

  @doc """
  A request on the object `key` (nil: the bucket itself, for a listing)
  with `query`'s pairs and a body whose sha256 is `payload_hash`.
  """
  @spec build(Bucket.t(), method(), String.t() | nil, [{String.t(), String.t()}], String.t(), DateTime.t()) :: t()
  def build(%Bucket{} = bucket, method, key, query, payload_hash, now) do
    {host, path} = address(bucket, key)

    headers = [
      {"host", host},
      {"x-amz-content-sha256", payload_hash},
      {"x-amz-date", SigV4.amz_date(now)}
    ]

    signed =
      SigV4.sign(
        %SigV4{method: verb(method), path: path, query: query, headers: headers, payload_hash: payload_hash},
        %{
          access_key_id: bucket.access_key_id,
          secret_access_key: bucket.secret_access_key,
          region: bucket.region,
          service: "s3"
        },
        now
      )

    query_string = Enum.map_join(query, "&", fn {k, v} -> SigV4.encode(k) <> "=" <> SigV4.encode(v) end)

    url =
      "#{bucket.endpoint.scheme}://#{host}#{SigV4.encode_path(path)}" <>
        if(query_string == "", do: "", else: "?" <> query_string)

    %__MODULE__{method: method, url: url, headers: [{"authorization", signed.authorization} | headers]}
  end

  @doc "The sha256 of an empty body: every request but a put."
  @spec empty_hash() :: String.t()
  def empty_hash, do: SigV4.payload_hash("")

  # The host header as the client sends it (the port only when not the
  # scheme's own) and the path the request names.
  defp address(%Bucket{endpoint: endpoint, addressing: addressing, name: name}, key) do
    authority = authority(endpoint)

    case addressing do
      :virtual -> {name <> "." <> authority, "/" <> (key || "")}
      :path -> {authority, "/" <> name <> if(key, do: "/" <> key, else: "/")}
    end
  end

  defp authority(%URI{scheme: "https", host: host, port: 443}), do: host
  defp authority(%URI{scheme: "http", host: host, port: 80}), do: host
  defp authority(%URI{host: host, port: port}), do: "#{host}:#{port}"

  defp verb(:get), do: "GET"
  defp verb(:put), do: "PUT"
  defp verb(:head), do: "HEAD"
  defp verb(:delete), do: "DELETE"
end
