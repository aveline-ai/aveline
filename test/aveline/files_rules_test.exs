defmodule Aveline.FilesRulesTest do
  @moduledoc """
  Where file bytes live (docs/deploy.md, "File storage"): the setting as
  the boot reads it (`Aveline.BootConfig.files/1`; the names `fly storage
  create` sets, every missing one named and no value ever shown), the
  boot's one line, and the pure rules: where a new file goes, its key,
  what counts as the file read back, and what the sweep may delete.
  """
  use ExUnit.Case, async: true

  alias Aveline.BootConfig
  alias Aveline.Files.{Bucket, Rules, Setting}

  @bucket_env %{
    "BUCKET_NAME" => "summer-grass-2004",
    "AWS_ENDPOINT_URL_S3" => "https://fly.storage.tigris.dev",
    "AWS_ACCESS_KEY_ID" => "tid_secretish",
    "AWS_SECRET_ACCESS_KEY" => "tsec_very_secret"
  }

  @required %{
    "DATABASE_URL" => "ecto://u:pw@db.internal/aveline",
    "SECRET_KEY_BASE" => String.duplicate("s", 64),
    "PHX_HOST" => "arie.aveline.ai"
  }

  describe "the setting" do
    test "unset is the database, no bucket: today's behaviour, Postgres alone" do
      assert BootConfig.files(%{}) == {:ok, Setting.database()}
      assert BootConfig.files(%{"FILE_STORE" => "database"}) == {:ok, Setting.database()}
      assert {:ok, s} = BootConfig.parse(@required)
      assert s.files == Setting.database()
    end

    test "s3 with fly storage create's four names; the region auto and virtual hosts by default" do
      assert {:ok, %Setting{store: :s3, bucket: %Bucket{} = b}} =
               BootConfig.files(Map.put(@bucket_env, "FILE_STORE", "s3"))

      assert b.name == "summer-grass-2004"
      assert b.endpoint.host == "fly.storage.tigris.dev" and b.endpoint.scheme == "https" and b.endpoint.port == 443
      assert b.region == "auto" and b.addressing == :virtual
      assert b.access_key_id == "tid_secretish" and b.secret_access_key == "tsec_very_secret"

      env = Map.merge(@bucket_env, %{"FILE_STORE" => "s3", "AWS_REGION" => "us-east-1", "S3_ADDRESSING" => "path"})
      assert {:ok, %Setting{bucket: %Bucket{region: "us-east-1", addressing: :path}}} = BootConfig.files(env)
    end

    test "s3 with a setting missing stops the boot naming each one, never a value" do
      for missing <- Map.keys(@bucket_env) do
        env = @bucket_env |> Map.delete(missing) |> Map.put("FILE_STORE", "s3")
        assert {:error, [sentence]} = BootConfig.files(env)
        assert sentence == "FILE_STORE is s3 but #{missing} is not set"
      end

      assert {:error, [all]} = BootConfig.files(%{"FILE_STORE" => "s3"})
      assert all =~ "BUCKET_NAME, AWS_ENDPOINT_URL_S3, AWS_ACCESS_KEY_ID, AWS_SECRET_ACCESS_KEY are not set"

      assert {:error, problems} = BootConfig.parse(Map.put(@required, "FILE_STORE", "s3"))
      assert Enum.any?(problems, &(&1 =~ "FILE_STORE is s3 but"))
    end

    test "a malformed value is named, never shown" do
      bad = [
        {"FILE_STORE", "tigris", "FILE_STORE is database or s3"},
        {"AWS_ENDPOINT_URL_S3", "fly.storage.tigris.dev", "AWS_ENDPOINT_URL_S3 is not"},
        {"AWS_ENDPOINT_URL_S3", "https://fly.storage.tigris.dev/some/path", "AWS_ENDPOINT_URL_S3 is not"},
        {"AWS_ENDPOINT_URL_S3", "https://tid_secretish@x.dev", "AWS_ENDPOINT_URL_S3 is not"},
        {"S3_ADDRESSING", "sideways", "S3_ADDRESSING is virtual or path"},
        {"AWS_REGION", "Not A Region", "AWS_REGION is not"}
      ]

      for {name, value, said} <- bad do
        env = @bucket_env |> Map.put("FILE_STORE", "s3") |> Map.put(name, value)
        assert {:error, [sentence]} = BootConfig.files(env), name
        assert sentence =~ said
        refute sentence =~ value
        refute sentence =~ "tsec_very_secret"
      end
    end

    test "with the database chosen, a complete bucket is still read (files written to it earlier); a partial one is not" do
      assert {:ok, %Setting{store: :database, bucket: %Bucket{name: "summer-grass-2004"}}} =
               BootConfig.files(@bucket_env)

      assert BootConfig.files(Map.delete(@bucket_env, "BUCKET_NAME")) == {:ok, Setting.database()}
    end

    test "a bucket inspected (a log, a crash report) shows neither key" do
      {:ok, %Setting{bucket: bucket}} = BootConfig.files(Map.put(@bucket_env, "FILE_STORE", "s3"))
      shown = inspect(bucket)
      refute shown =~ "tid_secretish"
      refute shown =~ "tsec_very_secret"
      assert shown =~ "summer-grass-2004"
    end

    test "the boot's one line: the store, the bucket's name and host, never a key" do
      assert BootConfig.files_line(Setting.database()) == "files: kept in the database (FILE_STORE=database)"

      {:ok, s3} = BootConfig.files(Map.put(@bucket_env, "FILE_STORE", "s3"))

      assert BootConfig.files_line(s3) ==
               "files: kept in the bucket summer-grass-2004 at fly.storage.tigris.dev (FILE_STORE=s3)"

      {:ok, both} = BootConfig.files(@bucket_env)
      assert BootConfig.files_line(both) =~ "new ones kept in the database"

      for line <- [BootConfig.files_line(s3), BootConfig.files_line(both)] do
        refute line =~ "tid_" or line =~ "tsec_"
      end
    end
  end

  describe "the rules" do
    @ws "0b6f1c1e-4a51-4d0b-9a2b-2f3c4d5e6f70"
    @token "9d8c7b6a-5f4e-4d3c-8b2a-1f0e9d8c7b6a"

    test "a new file goes where the setting says" do
      {:ok, s3} = BootConfig.files(Map.put(@bucket_env, "FILE_STORE", "s3"))
      {:ok, both} = BootConfig.files(@bucket_env)
      assert Rules.placement(Setting.database()) == :database
      assert Rules.placement(both) == :database
      assert {:s3, %Bucket{}} = Rules.placement(s3)
    end

    test "a key is the workspace's, then a random UUID: never anything a person typed" do
      assert Rules.object_key({:workspace, @ws}, @token) == {:ok, "w/#{@ws}/#{@token}"}
      assert Rules.object_key({:account, @ws}, @token) == {:ok, "u/#{@ws}/#{@token}"}

      for kind <- [:workspace, :account] do
        assert Rules.object_key({kind, @ws}, "cat.png") == :error
        assert Rules.object_key({kind, "../other"}, @token) == :error
        assert Rules.object_key({kind, @ws}, nil) == :error
      end

      # Every key written is under a prefix the sweep lists, and known for ours.
      assert Rules.prefixes() == ["w/", "u/"]
      assert Rules.our_key?("u/#{@ws}/#{@token}")
      refute Rules.our_key?("u/#{@ws}/cat.png")
      refute Rules.our_key?("x/#{@ws}/#{@token}")
      assert Rules.workspace_prefix(@ws) == "w/#{@ws}/"

      assert Rules.our_key?("w/#{@ws}/#{@token}")
      refute Rules.our_key?("w/#{@ws}/cat.png")
      refute Rules.our_key?("x/#{@ws}/#{@token}")
      refute Rules.our_key?("w/#{@ws}/#{@token}/more")
    end

    test "bytes read back are the file only at the row's size and digest (the size alone where none was kept)" do
      sha = :crypto.hash(:sha256, "abc")
      assert Rules.check_read(3, sha, "abc") == {:ok, "abc"}
      assert Rules.check_read(3, sha, "abd") == {:error, :wrong_digest}
      assert Rules.check_read(3, sha, "ab") == {:error, {:wrong_size, 3, 2}}
      assert Rules.check_read(3, nil, "abd") == {:ok, "abd"}
      assert Rules.check_read(3, nil, "abcd") == {:error, {:wrong_size, 3, 4}}
    end

    test "a copy is the file when its size and sha256 match" do
      original = Rules.fingerprint("the image")
      assert Rules.same_copy?(original, "the image")
      refute Rules.same_copy?(original, "the imagf")
      refute Rules.same_copy?(original, "the imag")
      assert Rules.fingerprint("") == {0, :crypto.hash(:sha256, "")}
    end

    test "an orphan is ours, named by no row, and over an hour old" do
      now = ~U[2026-12-12 12:00:00Z]
      key = "w/#{@ws}/#{@token}"
      old = DateTime.add(now, -3601, :second)
      young = DateTime.add(now, -3599, :second)

      assert Rules.orphan?(%{key: key, last_modified: old}, MapSet.new(), now)
      refute Rules.orphan?(%{key: key, last_modified: young}, MapSet.new(), now)
      refute Rules.orphan?(%{key: key, last_modified: old}, MapSet.new([key]), now)
      refute Rules.orphan?(%{key: "backups/x", last_modified: old}, MapSet.new(), now)
    end
  end
end
