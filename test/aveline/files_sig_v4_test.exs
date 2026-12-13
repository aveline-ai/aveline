defmodule Aveline.FilesSigV4Test do
  @moduledoc """
  The SigV4 signer against AWS's published test suite (aws-sig-v4-test-suite,
  as botocore carries it: tests/unit/auth/aws4_testsuite): the canonical
  request, the string to sign and the Authorization header of each case,
  byte for byte. The cases are those where S3's signing and the generic
  one agree (no path to normalise or encode twice), which is every path
  this app signs (`Aveline.Files.Rules.object_key/2`). Then the S3
  request built on it.
  """
  use ExUnit.Case, async: true

  alias Aveline.Files.{Bucket, S3Request, SigV4}

  @credentials %{
    access_key_id: "AKIDEXAMPLE",
    secret_access_key: "wJalrXUtnFEMI/K7MDENG+bPxRfiCYEXAMPLEKEY",
    region: "us-east-1",
    service: "service"
  }
  @at ~U[2015-08-30 12:36:00Z]
  @empty "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
  @headers [{"Host", "example.amazonaws.com"}, {"X-Amz-Date", "20150830T123600Z"}]

  # {case, request, canonical request, string to sign, authorization}
  @suite [
    {"get-vanilla", %SigV4{method: "GET", path: "/", query: [], headers: @headers, payload_hash: @empty},
     "GET\n/\n\nhost:example.amazonaws.com\nx-amz-date:20150830T123600Z\n\nhost;x-amz-date\n#{@empty}",
     "AWS4-HMAC-SHA256\n20150830T123600Z\n20150830/us-east-1/service/aws4_request\n" <>
       "bb579772317eb040ac9ed261061d46c1f17a8133879d6129b6e1c25292927e63",
     "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, " <>
       "SignedHeaders=host;x-amz-date, Signature=5fa00fa31553b73ebf1942676e86291e8372ff2a2260956d9b8aae1d763fbf31"},
    {"get-vanilla-query-order-key-case",
     %SigV4{
       method: "GET",
       path: "/",
       query: [{"Param2", "value2"}, {"Param1", "value1"}],
       headers: @headers,
       payload_hash: @empty
     },
     "GET\n/\nParam1=value1&Param2=value2\nhost:example.amazonaws.com\nx-amz-date:20150830T123600Z\n\n" <>
       "host;x-amz-date\n#{@empty}",
     "AWS4-HMAC-SHA256\n20150830T123600Z\n20150830/us-east-1/service/aws4_request\n" <>
       "816cd5b414d056048ba4f7c5386d6e0533120fb1fcfa93762cf0fc39e2cf19e0",
     "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, " <>
       "SignedHeaders=host;x-amz-date, Signature=b97d918cfa904a5beff61c982a1b6f458b799221646efd99d3219ec94cdf2500"},
    {"get-utf8", %SigV4{method: "GET", path: "/ሴ", query: [], headers: @headers, payload_hash: @empty},
     "GET\n/%E1%88%B4\n\nhost:example.amazonaws.com\nx-amz-date:20150830T123600Z\n\nhost;x-amz-date\n#{@empty}",
     "AWS4-HMAC-SHA256\n20150830T123600Z\n20150830/us-east-1/service/aws4_request\n" <>
       "2a0a97d02205e45ce2e994789806b19270cfbbb0921b278ccf58f5249ac42102",
     "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, " <>
       "SignedHeaders=host;x-amz-date, Signature=8318018e0b0f223aa2bbf98705b62bb787dc9c0e678f255a891fd03141be5d85"},
    {"post-vanilla-query",
     %SigV4{method: "POST", path: "/", query: [{"Param1", "value1"}], headers: @headers, payload_hash: @empty},
     "POST\n/\nParam1=value1\nhost:example.amazonaws.com\nx-amz-date:20150830T123600Z\n\nhost;x-amz-date\n#{@empty}",
     "AWS4-HMAC-SHA256\n20150830T123600Z\n20150830/us-east-1/service/aws4_request\n" <>
       "9d659678c1756bb3113e2ce898845a0a79dbbc57b740555917687f1b3340fbbd",
     "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, " <>
       "SignedHeaders=host;x-amz-date, Signature=28038455d6de14eafc1f9222cf5aa6f1a96197d7deb8263271d420d138af7f11"},
    {"post-x-www-form-urlencoded",
     %SigV4{
       method: "POST",
       path: "/",
       query: [],
       headers: [{"Content-Type", "application/x-www-form-urlencoded"} | @headers],
       payload_hash: SigV4.payload_hash("Param1=value1")
     },
     "POST\n/\n\ncontent-type:application/x-www-form-urlencoded\nhost:example.amazonaws.com\n" <>
       "x-amz-date:20150830T123600Z\n\ncontent-type;host;x-amz-date\n" <>
       "9095672bbd1f56dfc5b65f3e153adc8731a4a654192329106275f4c7b24d0b6e",
     "AWS4-HMAC-SHA256\n20150830T123600Z\n20150830/us-east-1/service/aws4_request\n" <>
       "42a5e5bb34198acb3e84da4f085bb7927f2bc277ca766e6d19c73c2154021281",
     "AWS4-HMAC-SHA256 Credential=AKIDEXAMPLE/20150830/us-east-1/service/aws4_request, " <>
       "SignedHeaders=content-type;host;x-amz-date, Signature=ff11897932ad3f4e8b18135d722051e5ac45fc38421b1da7b9d196a0fe09473a"}
  ]

  test "every case of AWS's suite signs byte for byte" do
    for {name, request, creq, sts, authz} <- @suite do
      signed = SigV4.sign(request, @credentials, @at)
      assert signed.canonical_request == creq, name
      assert signed.string_to_sign == sts, name
      assert signed.authorization == authz, name
    end
  end

  test "a header's value is trimmed and its inner spaces made one; a header sent twice is one line" do
    request = %SigV4{
      method: "GET",
      path: "/",
      query: [],
      headers: [{"My-Header1", "  value1   with  spaces "}, {"My-Header2", "a"}, {"my-header2", "b"} | @headers],
      payload_hash: @empty
    }

    signed = SigV4.sign(request, @credentials, @at)
    assert signed.canonical_request =~ "my-header1:value1 with spaces\nmy-header2:a,b\n"
    assert signed.signed_headers == "host;my-header1;my-header2;x-amz-date"
  end

  test "the date's form, a body's hash, and what is encoded" do
    assert SigV4.amz_date(~U[2026-12-12 09:05:07Z]) == "20261212T090507Z"
    assert SigV4.payload_hash("") == @empty
    assert SigV4.encode("a b+c/~_-.") == "a%20b%2Bc%2F~_-."
    assert SigV4.encode_path("/w/a b/c") == "/w/a%20b/c"
    assert SigV4.encode_path("") == "/"
  end

  describe "an S3 request" do
    defp bucket(addressing, endpoint) do
      %Bucket{
        name: "my-bucket",
        endpoint: URI.parse(endpoint),
        region: "auto",
        access_key_id: "tid_x",
        secret_access_key: "tsec_y",
        addressing: addressing,
        timeout_ms: 1_000
      }
    end

    test "virtual-hosted: the bucket is the host's first label; the port only when not the scheme's" do
      r = S3Request.build(bucket(:virtual, "https://fly.storage.tigris.dev"), :put, "w/a/b", [], @empty, @at)
      assert r.url == "https://my-bucket.fly.storage.tigris.dev/w/a/b"
      assert {"host", "my-bucket.fly.storage.tigris.dev"} in r.headers

      r = S3Request.build(bucket(:virtual, "http://localhost:9000"), :get, "w/a/b", [], @empty, @at)
      assert r.url == "http://my-bucket.localhost:9000/w/a/b"
    end

    test "path-style: the bucket is the path's first segment; a listing's query is encoded and signed" do
      r = S3Request.build(bucket(:path, "http://127.0.0.1:9000"), :get, "w/a/b", [], @empty, @at)
      assert r.url == "http://127.0.0.1:9000/my-bucket/w/a/b"
      assert {"host", "127.0.0.1:9000"} in r.headers

      r =
        S3Request.build(
          bucket(:path, "http://127.0.0.1:9000"),
          :get,
          nil,
          [{"list-type", "2"}, {"prefix", "w/"}],
          @empty,
          @at
        )

      assert r.url == "http://127.0.0.1:9000/my-bucket/?list-type=2&prefix=w%2F"
    end

    test "S3's headers are signed: the body's hash, the date, the host; the scope is the bucket's region and s3" do
      r = S3Request.build(bucket(:virtual, "https://t3.storage.dev"), :delete, "w/a/b", [], @empty, @at)
      assert {"x-amz-content-sha256", @empty} in r.headers
      assert {"x-amz-date", "20150830T123600Z"} in r.headers
      assert [{"authorization", auth} | _] = r.headers

      assert auth =~
               ~r"^AWS4-HMAC-SHA256 Credential=tid_x/20150830/auto/s3/aws4_request, SignedHeaders=host;x-amz-content-sha256;x-amz-date, Signature=[0-9a-f]{64}$"

      refute auth =~ "tsec_y"
    end
  end
end
