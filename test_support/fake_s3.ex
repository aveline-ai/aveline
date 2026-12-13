defmodule Aveline.FakeS3 do
  @moduledoc """
  An S3 for the tests (a Plug under Bandit on a local port the system
  picks), in the spirit of `Aveline.FakePg`: one bucket, path-style
  addressing, objects held in memory. It checks every request's SigV4
  signature for real (`Aveline.Files.SigV4` with the secret it was made
  with: a request signed with another key, for another region, with a
  changed header or a body that is not the one `x-amz-content-sha256`
  names, is a 403), and serves PUT, GET, HEAD, DELETE and a
  ListObjectsV2 listing.

  It can be told to misbehave (`mode/2`):

      :ok                 serves
      :fail               every request a 500
      {:fail_after, n}    the next n puts succeed, then every put is a 500
      :stall              holds every request without answering (until stopped)
      :wrong_bytes        a GET answers the object with its last byte changed
      :short_bytes        a GET answers the object without its last byte
      :long_bytes         a GET answers the object and 1 MB more

  `start/1` answers the bucket to configure (`Aveline.Files.Bucket`,
  `:path` addressing, a short timeout). `serve_forever/1` runs one for a
  smoke from a shell (docs/testing.md, "File storage").
  """

  @behaviour Plug

  import Plug.Conn

  alias Aveline.Files.{Bucket, SigV4}

  @enforce_keys [:pid, :state, :port, :bucket]
  defstruct @enforce_keys

  @type t :: %__MODULE__{pid: pid(), state: pid(), port: :inet.port_number(), bucket: Bucket.t()}

  @type mode :: :ok | :fail | {:fail_after, non_neg_integer()} | :stall | :wrong_bytes | :short_bytes | :long_bytes

  @access_key "AKIDFAKES3TEST"
  @secret "fake-s3-secret-for-tests-only"
  @region "auto"

  @doc "Start a fake S3 holding the bucket `name` (default `aveline-test`), on a free local port."
  @spec start(keyword()) :: t()
  def start(opts \\ []) do
    name = Keyword.get(opts, :bucket, "aveline-test")
    {:ok, state} = Agent.start(fn -> %{objects: %{}, mode: :ok, puts: 0} end)

    {:ok, pid} =
      Bandit.start_link(
        plug: {__MODULE__, %{state: state, bucket: name}},
        port: Keyword.get(opts, :port, 0),
        ip: :loopback,
        startup_log: false,
        # A stalled request is dropped at once when the server stops.
        thousand_island_options: [shutdown_timeout: 100]
      )

    Process.unlink(pid)
    {:ok, {_ip, port}} = ThousandIsland.listener_info(pid)

    bucket = %Bucket{
      name: name,
      endpoint: URI.parse("http://127.0.0.1:#{port}"),
      region: @region,
      access_key_id: @access_key,
      secret_access_key: @secret,
      addressing: :path,
      timeout_ms: Keyword.get(opts, :timeout_ms, 2_000)
    }

    %__MODULE__{pid: pid, state: state, port: port, bucket: bucket}
  end

  @doc "Stop it."
  @spec stop(t()) :: :ok
  def stop(%__MODULE__{pid: pid, state: state}) do
    if Process.alive?(pid), do: Supervisor.stop(pid, :normal, 5_000)
    if Process.alive?(state), do: Agent.stop(state)
    :ok
  end

  @doc "How it answers from now on."
  @spec mode(t(), mode()) :: :ok
  def mode(%__MODULE__{state: state}, mode), do: Agent.update(state, &%{&1 | mode: mode, puts: 0})

  @doc "The objects it holds: `%{key => bytes}`."
  @spec objects(t()) :: %{String.t() => binary()}
  def objects(%__MODULE__{state: state}),
    do: Agent.get(state, fn s -> Map.new(s.objects, fn {k, o} -> {k, o.bytes} end) end)

  @doc "Make the object at `key` `seconds` older (the sweep's hour)."
  @spec age(t(), String.t(), non_neg_integer()) :: :ok
  def age(%__MODULE__{state: state}, key, seconds) do
    Agent.update(state, fn s ->
      update_in(s.objects[key], &%{&1 | modified: DateTime.add(&1.modified, -seconds, :second)})
    end)
  end

  @doc "Put an object directly (not through the client): a stray one, for the sweep."
  @spec plant(t(), String.t(), binary()) :: :ok
  def plant(%__MODULE__{state: state}, key, bytes),
    do: Agent.update(state, &put_in(&1.objects[key], %{bytes: bytes, modified: DateTime.utc_now()}))

  @doc """
  Run one from a shell for a smoke (MIX_ENV=test, no app started) and
  print the settings that point an instance at it; never returns.
  """
  @spec serve_forever(keyword()) :: no_return()
  def serve_forever(opts \\ []) do
    {:ok, _} = Application.ensure_all_started(:bandit)
    server = start(Keyword.put_new(opts, :timeout_ms, 20_000))

    IO.puts(
      "FILE_STORE=s3 BUCKET_NAME=#{server.bucket.name} AWS_ENDPOINT_URL_S3=http://127.0.0.1:#{server.port} " <>
        "AWS_ACCESS_KEY_ID=#{@access_key} AWS_SECRET_ACCESS_KEY=#{@secret} AWS_REGION=#{@region} S3_ADDRESSING=path"
    )

    Process.sleep(:infinity)
  end

  # ---------- The plug ----------

  @impl Plug
  def init(opts), do: opts

  @impl Plug
  def call(conn, %{state: state, bucket: bucket}) do
    {:ok, body, conn} = read_body(conn, length: 64_000_000)

    case Agent.get(state, & &1.mode) do
      :stall ->
        Process.sleep(:infinity)

      :fail ->
        send_resp(conn, 500, "<Error><Code>InternalError</Code></Error>")

      mode ->
        if signed?(conn, body),
          do: serve(conn, state, bucket, mode, body),
          else: send_resp(conn, 403, "<Error><Code>SignatureDoesNotMatch</Code></Error>")
    end
  end

  defp serve(conn, state, bucket, mode, body) do
    case {conn.method, String.split(conn.request_path, "/", parts: 3)} do
      {"GET", ["", ^bucket]} -> list(conn, state)
      {"GET", ["", ^bucket, ""]} -> list(conn, state)
      {method, ["", ^bucket, key]} when key != "" -> object(conn, state, method, URI.decode(key), mode, body)
      _ -> send_resp(conn, 404, "<Error><Code>NoSuchBucket</Code></Error>")
    end
  end

  defp object(conn, state, "PUT", key, mode, body) do
    allowed? =
      Agent.get_and_update(state, fn s ->
        ok? = not match?({:fail_after, n} when s.puts >= n, mode)
        s = %{s | puts: s.puts + 1}
        if ok?, do: {true, put_in(s.objects[key], %{bytes: body, modified: DateTime.utc_now()})}, else: {false, s}
      end)

    if allowed?, do: send_resp(conn, 200, ""), else: send_resp(conn, 500, "<Error><Code>InternalError</Code></Error>")
  end

  defp object(conn, state, method, key, mode, _body) do
    case {method, Agent.get(state, &get_in(&1.objects[key]))} do
      {"GET", %{bytes: bytes}} -> send_resp(conn, 200, served(bytes, mode))
      {"HEAD", %{}} -> send_resp(conn, 200, "")
      {"DELETE", _} -> delete(conn, state, key)
      {_, nil} -> send_resp(conn, 404, "<Error><Code>NoSuchKey</Code></Error>")
      _ -> send_resp(conn, 405, "")
    end
  end

  defp delete(conn, state, key) do
    Agent.update(state, &%{&1 | objects: Map.delete(&1.objects, key)})
    send_resp(conn, 204, "")
  end

  defp served(bytes, :wrong_bytes) when byte_size(bytes) > 0 do
    <<head::binary-size(byte_size(bytes) - 1), last>> = bytes
    head <> <<Bitwise.bxor(last, 1)>>
  end

  defp served(bytes, :short_bytes) when byte_size(bytes) > 0, do: binary_part(bytes, 0, byte_size(bytes) - 1)
  defp served(bytes, :long_bytes), do: bytes <> :binary.copy(<<0>>, 1_000_000)
  defp served(bytes, _mode), do: bytes

  defp list(conn, state) do
    query = URI.decode_query(conn.query_string)
    prefix = Map.get(query, "prefix", "")

    contents =
      state
      |> Agent.get(& &1.objects)
      |> Enum.filter(fn {key, _} -> String.starts_with?(key, prefix) end)
      |> Enum.sort()
      |> Enum.map_join(fn {key, o} ->
        "<Contents><Key>#{key}</Key><LastModified>#{DateTime.to_iso8601(DateTime.truncate(o.modified, :millisecond))}" <>
          "</LastModified><Size>#{byte_size(o.bytes)}</Size></Contents>"
      end)

    send_resp(
      conn,
      200,
      ~s(<?xml version="1.0" encoding="UTF-8"?><ListBucketResult><IsTruncated>false</IsTruncated>#{contents}</ListBucketResult>)
    )
  end

  # ---------- The signature, checked as S3 checks it ----------

  defp signed?(conn, body) do
    with [auth] <- get_req_header(conn, "authorization"),
         [date] <- get_req_header(conn, "x-amz-date"),
         [hash] <- get_req_header(conn, "x-amz-content-sha256"),
         true <- hash == SigV4.payload_hash(body),
         {:ok, now} <- parse_date(date),
         %{"key" => @access_key, "day" => day, "region" => @region, "headers" => names, "signature" => signature} <-
           Regex.named_captures(
             ~r"^AWS4-HMAC-SHA256 Credential=(?<key>[^/]+)/(?<day>\d{8})/(?<region>[^/]+)/s3/aws4_request, SignedHeaders=(?<headers>[a-z0-9;-]+), Signature=(?<signature>[0-9a-f]{64})$",
             auth
           ),
         true <- day == Calendar.strftime(now, "%Y%m%d"),
         names = String.split(names, ";"),
         true <- "host" in names and "x-amz-date" in names and "x-amz-content-sha256" in names do
      headers = for name <- names, value <- get_req_header(conn, name), do: {name, value}

      expected =
        SigV4.sign(
          %SigV4{
            method: conn.method,
            path: URI.decode(conn.request_path),
            query: URI.query_decoder(conn.query_string) |> Enum.to_list(),
            headers: headers,
            payload_hash: hash
          },
          %{access_key_id: @access_key, secret_access_key: @secret, region: @region, service: "s3"},
          now
        )

      Plug.Crypto.secure_compare(expected.signature, signature)
    else
      _ -> false
    end
  end

  defp parse_date(<<y::binary-4, m::binary-2, d::binary-2, "T", hh::binary-2, mm::binary-2, ss::binary-2, "Z">>),
    do: with({:ok, at, 0} <- DateTime.from_iso8601("#{y}-#{m}-#{d}T#{hh}:#{mm}:#{ss}Z"), do: {:ok, at})

  defp parse_date(_), do: :error
end
