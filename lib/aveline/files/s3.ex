defmodule Aveline.Files.S3 do
  @moduledoc """
  File bytes in an S3-compatible bucket (Tigris on Fly; docs/deploy.md,
  "File storage"). IO only: each function signs one request
  (`Aveline.Files.S3Request`) and sends it with `Req`, no retries, no
  redirects, within the bucket's `timeout_ms`. The same four functions as
  `Aveline.Files.Database`, on a place `{bucket, key}`:

      put(place, bytes)      :ok | {:error, reason}
      get(place, cap)        {:ok, bytes} | {:error, reason}   (never more than cap bytes held)
      delete(place)          :ok | {:error, reason}             (a missing object is deleted)
      exists?(place)         {:ok, boolean} | {:error, reason}

  and `list/2` for the sweep. A reason is data (`{:status, n}`, `:not_found`,
  `:too_big`, `{:transport, term}`), never a key or a header: the callers
  log it.
  """

  alias Aveline.Files.{Bucket, S3Request, SigV4}

  @type place :: {Bucket.t(), String.t()}

  @type reason :: :not_found | :too_big | {:status, pos_integer()} | {:transport, term()}

  @doc "Write `bytes` as the object at `place` (one PUT: a file is 6 MB at most)."
  @spec put(place(), binary()) :: :ok | {:error, reason()}
  def put({bucket, key}, bytes) when is_binary(bytes) do
    request = S3Request.build(bucket, :put, key, [], SigV4.payload_hash(bytes), now())

    case send_request(bucket, request, body: bytes, headers: [{"content-length", Integer.to_string(byte_size(bytes))}]) do
      {:ok, %{status: 200}} -> :ok
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "The object at `place`, refused past `cap` bytes before more than that is held."
  @spec get(place(), non_neg_integer()) :: {:ok, binary()} | {:error, reason()}
  def get({bucket, key}, cap) do
    request = S3Request.build(bucket, :get, key, [], S3Request.empty_hash(), now())

    case send_request(bucket, request, into: capped(cap)) do
      {:ok, %{status: 200} = resp} ->
        if over?(resp), do: {:error, :too_big}, else: {:ok, IO.iodata_to_binary(resp.body)}

      {:ok, %{status: 404}} ->
        {:error, :not_found}

      {:ok, %{status: status}} ->
        {:error, {:status, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  @doc "Delete the object at `place`; one already gone is deleted too."
  @spec delete(place()) :: :ok | {:error, reason()}
  def delete({bucket, key}) do
    request = S3Request.build(bucket, :delete, key, [], S3Request.empty_hash(), now())

    case send_request(bucket, request, []) do
      {:ok, %{status: status}} when status in [200, 204, 404] -> :ok
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc "Whether an object is at `place`."
  @spec exists?(place()) :: {:ok, boolean()} | {:error, reason()}
  def exists?({bucket, key}) do
    request = S3Request.build(bucket, :head, key, [], S3Request.empty_hash(), now())

    case send_request(bucket, request, []) do
      {:ok, %{status: 200}} -> {:ok, true}
      {:ok, %{status: 404}} -> {:ok, false}
      {:ok, %{status: status}} -> {:error, {:status, status}}
      {:error, reason} -> {:error, reason}
    end
  end

  @doc """
  One page of the objects under `prefix` (ListObjectsV2, up to 1000):
  each `%{key, last_modified}`, and the token of the next page (nil: the
  last). The listing's XML is read for `Key` and `LastModified` only.
  """
  @spec list(Bucket.t(), String.t(), String.t() | nil) ::
          {:ok, [%{key: String.t(), last_modified: DateTime.t()}], String.t() | nil} | {:error, reason()}
  def list(bucket, prefix, token) do
    query = [{"list-type", "2"}, {"prefix", prefix}] ++ if(token, do: [{"continuation-token", token}], else: [])
    request = S3Request.build(bucket, :get, nil, query, S3Request.empty_hash(), now())

    case send_request(bucket, request, into: capped(16_000_000)) do
      {:ok, %{status: 200} = resp} ->
        if over?(resp), do: {:error, :too_big}, else: {:ok, contents(resp.body), next_token(resp.body)}

      {:ok, %{status: status}} ->
        {:error, {:status, status}}

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp contents(body) do
    for [block] <- Regex.scan(~r{<Contents>(.*?)</Contents>}s, IO.iodata_to_binary(body), capture: :all_but_first),
        [key] <- [Regex.run(~r{<Key>([^<]*)</Key>}, block, capture: :all_but_first)],
        [modified] <- [Regex.run(~r{<LastModified>([^<]*)</LastModified>}, block, capture: :all_but_first)],
        {:ok, at, _} <- [DateTime.from_iso8601(modified)],
        do: %{key: unescape(key), last_modified: at}
  end

  defp next_token(body) do
    body = IO.iodata_to_binary(body)

    with true <- body =~ "<IsTruncated>true</IsTruncated>",
         [token] <- Regex.run(~r{<NextContinuationToken>([^<]*)</NextContinuationToken>}, body, capture: :all_but_first) do
      unescape(token)
    else
      _ -> nil
    end
  end

  defp unescape(text) do
    text
    |> String.replace("&lt;", "<")
    |> String.replace("&gt;", ">")
    |> String.replace("&quot;", "\"")
    |> String.replace("&apos;", "'")
    |> String.replace("&amp;", "&")
  end

  # The body kept as it arrives, and dropped (the response marked) once it
  # passes `cap`: a wrong or hostile server never makes this hold more.
  defp capped(cap) do
    fn {:data, data}, {req, resp} ->
      held = IO.iodata_length(resp.body) + byte_size(data)

      if held > cap,
        do: {:halt, {req, %{resp | body: "", private: Map.put(resp.private, :over_cap, true)}}},
        else: {:cont, {req, %{resp | body: [resp.body, data]}}}
    end
  end

  defp over?(resp), do: Map.get(resp.private, :over_cap, false)

  defp send_request(%Bucket{timeout_ms: timeout}, %S3Request{} = request, opts) do
    {extra, opts} = Keyword.pop(opts, :headers, [])

    [
      method: request.method,
      url: request.url,
      headers: request.headers ++ extra,
      retry: false,
      redirect: false,
      compressed: false,
      decode_body: false,
      receive_timeout: timeout,
      connect_options: [timeout: timeout]
    ]
    |> Keyword.merge(opts)
    |> Req.request()
    |> case do
      {:ok, resp} -> {:ok, resp}
      {:error, exception} -> {:error, {:transport, transport_reason(exception)}}
    end
  end

  defp transport_reason(%{reason: reason}), do: reason
  defp transport_reason(exception), do: exception.__struct__

  defp now, do: DateTime.utc_now() |> DateTime.truncate(:second)
end
