defmodule AvelineWeb.FilesTest do
  @moduledoc """
  Where file bytes live (docs/deploy.md, "File storage"), through the
  routes and the operator's tasks, against a fake S3 of the test's own
  (`Aveline.FakeS3`, which checks every signature):

    * the S3 client: put, get (capped), exists, delete, list; a wrong key
      is refused; a stall times out;
    * under the bucket, an upload's row names the object and holds no
      bytes, and the file is served as before; a put that fails refuses
      the post with a sentence and writes nothing; a post refused after
      its put leaves no object; bytes that come back wrong are never served;
    * tenancy under either store: a file of workspace A is never served
      through workspace B;
    * the mover both ways, stopped and resumed; the sweep.

  The rest of the file doors run under both stores in
  `AvelineWeb.Workshop.ApiTest` (parameterized), and tenancy in
  `AvelineWeb.FilesTenancyTest` (below).
  """
  use AvelineWeb.WorkshopCase, async: false

  @moduletag file_store: :s3

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  alias Aveline.FakeS3
  alias Aveline.Files.{Mover, S3, Setting}

  defp new_thread(conn, text) do
    conn |> post("/papi/workshop/threads", %{"text" => text}) |> json_response(200) |> get_in(["thread", "id"])
  end

  defp post_image(conn, id, bytes \\ png()),
    do: conn |> recycle() |> post("/papi/workshop/threads/#{id}/messages", %{"images" => [png_upload(bytes)]})

  defp rows,
    do: Repo.query!("SELECT id, store, object_key, bytes IS NULL, size FROM files ORDER BY id").rows

  defp in_bucket(server), do: map_size(FakeS3.objects(server))

  # A distinct small "PNG" each time: the sniffer reads the header only.
  defp image(n), do: png() <> :binary.copy(<<n>>, 10)

  describe "the bucket" do
    test "the client: put, get, exists, delete, list; a get past its cap is refused" do
      server = fake_s3()
      place = {server.bucket, "w/a/b"}

      assert S3.exists?(place) == {:ok, false}
      assert S3.get(place, 100) == {:error, :not_found}
      assert S3.put(place, "hello") == :ok
      assert S3.exists?(place) == {:ok, true}
      assert S3.get(place, 5) == {:ok, "hello"}
      assert S3.get(place, 4) == {:error, :too_big}
      assert {:ok, [%{key: "w/a/b", last_modified: %DateTime{}}], nil} = S3.list(server.bucket, "w/", nil)
      assert {:ok, [], nil} = S3.list(server.bucket, "x/", nil)
      assert S3.delete(place) == :ok
      assert S3.delete(place) == :ok
      assert FakeS3.objects(server) == %{}

      FakeS3.mode(server, :long_bytes)
      assert S3.put(place, "hello") == :ok
      assert S3.get(place, 5) == {:error, :too_big}
    end

    test "a request signed with another secret, or another access key, is refused" do
      server = fake_s3()
      assert S3.put({%{server.bucket | secret_access_key: "not-it"}, "w/a/b"}, "x") == {:error, {:status, 403}}
      assert S3.put({%{server.bucket | access_key_id: "AKIDOTHER"}, "w/a/b"}, "x") == {:error, {:status, 403}}
      assert S3.put({%{server.bucket | region: "us-east-1"}, "w/a/b"}, "x") == {:error, {:status, 403}}
      assert FakeS3.objects(server) == %{}
    end

    @tag :slow
    test "a bucket that does not answer times out" do
      server = fake_s3()
      FakeS3.mode(server, :stall)
      bucket = %{server.bucket | timeout_ms: 200}
      assert {:error, {:transport, :timeout}} = S3.put({bucket, "w/a/b"}, "x")
    end

    test "an upload's row names its object, scoped and unguessable, and holds no bytes; it is served as before" do
      server = fake_s3()
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Pics")
      [%{"id" => file_id, "url" => url}] = conn |> post_image(id) |> json_response(200) |> get_in(["message", "images"])

      assert [[^file_id, "s3", key, true, size]] = rows()
      assert size == byte_size(png())
      assert key =~ ~r"^w/#{workspace_id()}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$"
      assert FakeS3.objects(server) == %{key => png()}

      resp = conn |> recycle() |> get(url)
      assert resp.resp_body == png()
      assert get_resp_header(resp, "cache-control") == ["private, max-age=31536000, immutable"]
      assert get_resp_header(resp, "x-content-type-options") == ["nosniff"]
      assert get_resp_header(resp, "content-security-policy") == ["default-src 'none'; sandbox"]

      # The agent reads it from the bucket too.
      assert agent() |> get("/papi/workshop/agent/files/#{file_id}") |> response(200) == png()
    end

    test "a put that fails refuses the post with a sentence, and writes no row, message, thread or object" do
      server = fake_s3()
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Pics")
      messages = fn -> Repo.query!("SELECT count(*) FROM messages").rows end
      threads = fn -> Repo.query!("SELECT count(*) FROM threads").rows end
      before = {messages.(), threads.()}

      FakeS3.mode(server, :fail)

      log =
        capture_log(fn ->
          refused = post_image(conn, id)
          assert refused.status == 429
          assert Jason.decode!(refused.resp_body)["error"]["code"] == "images_unavailable"

          assert Jason.decode!(refused.resp_body)["error"]["message"] ==
                   "The images could not be stored just now. Try again in a minute."

          # A new thread is not made either.
          assert conn |> recycle() |> post("/papi/workshop/threads", %{"images" => [png_upload()]}) |> response(429)

          # The agent's message, card and grid are refused alike.
          assert agent()
                 |> post("/papi/workshop/agent/messages", %{"thread_id" => to_string(id), "images" => [png_upload()]})
                 |> response(429)

          assert agent()
                 |> post("/papi/workshop/agent/approvals", %{
                   "thread_id" => to_string(id),
                   "title" => "Ship",
                   "ref" => "deploy-x",
                   "images" => [png_upload()]
                 })
                 |> response(429)
        end)

      assert log =~ "a put to the bucket failed"
      refute log =~ server.bucket.secret_access_key
      assert rows() == []
      assert {messages.(), threads.()} == before
      assert FakeS3.objects(server) == %{}

      # Words alone never touch the bucket.
      assert conn |> recycle() |> post("/papi/workshop/threads/#{id}/messages", %{"text" => "hi"}) |> response(200)
    end

    test "the second of two puts failing deletes the first" do
      server = fake_s3()
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Two")
      FakeS3.mode(server, {:fail_after, 1})

      capture_log(fn ->
        resp =
          conn
          |> recycle()
          |> post("/papi/workshop/threads/#{id}/messages", %{"images" => [png_upload(image(1)), png_upload(image(2))]})

        assert resp.status == 429
      end)

      assert rows() == []
      assert FakeS3.objects(server) == %{}
    end

    test "a post refused, or failing, after its images were put leaves no object; a post written keeps them" do
      server = fake_s3()
      setting = %Setting{store: :s3, bucket: server.bucket}

      uploads = [
        %{content_type: "image/png", width: 1, height: 1, bytes: image(1)},
        %{content_type: "image/png", width: 1, height: 1, bytes: image(2)}
      ]

      # Refused under the lock (the store's room, a thread no longer held):
      # the objects it carried are deleted.
      assert Aveline.Files.keep(setting, scope(), uploads, fn placed ->
               assert length(placed) == 2 and Enum.all?(placed, &is_binary(&1.object_key))
               assert in_bucket(server) == 2
               {:error, {:over_budget, :store}}
             end) == {:error, {:over_budget, :store}}

      assert in_bucket(server) == 0

      # Raising (a 500): deleted, and the error goes on.
      assert_raise RuntimeError, "boom", fn ->
        Aveline.Files.keep(setting, scope(), uploads, fn _placed -> raise "boom" end)
      end

      assert in_bucket(server) == 0

      # Written: kept, each under its own key.
      assert {:ok, placed} = Aveline.Files.keep(setting, scope(), uploads, &{:ok, &1})
      assert Map.new(placed, &{&1.object_key, &1.bytes}) == FakeS3.objects(server)

      # The database store never touches the bucket.
      assert {:ok, [plain | _]} = Aveline.Files.keep(Setting.database(), scope(), uploads, &{:ok, &1})
      refute Map.has_key?(plain, :object_key)
      assert in_bucket(server) == 2
    end

    test "a row the release before wrote (bytes, no store, no digest) is read from its row, whatever FILE_STORE says" do
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Old")
      [[message_id]] = Repo.query!("SELECT max(id) FROM messages WHERE thread_id = $1", [id]).rows

      [[file_id]] =
        Repo.query!(
          "INSERT INTO files (workspace_id, message_id, content_type, size, width, height, bytes, inserted_at) " <>
            "VALUES ($1::text::uuid, $2, 'image/png', $3, 1, 1, $4, now()) RETURNING id",
          [workspace_id(), message_id, byte_size(png()), png()]
        ).rows

      assert [[^file_id, "database", nil, false, _]] = rows()
      assert conn |> recycle() |> get("#{papi()}/files/#{file_id}") |> response(200) == png()
    end

    test "bytes the bucket gives back wrong (changed, short, long, gone) are never served" do
      server = fake_s3()
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Pics")
      [%{"url" => url}] = conn |> post_image(id) |> json_response(200) |> get_in(["message", "images"])

      for mode <- [:wrong_bytes, :short_bytes, :long_bytes, :fail] do
        FakeS3.mode(server, mode)
        assert_error_sent 500, fn -> conn |> recycle() |> get(url) end
      end

      FakeS3.mode(server, :ok)
      Agent.update(server.state, &%{&1 | objects: %{}})
      assert_error_sent 500, fn -> conn |> recycle() |> get(url) end
    end

    test "a file in the bucket with no bucket configured is an error and a doctor's line, never another file" do
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Pics")
      [%{"url" => url}] = conn |> post_image(id) |> json_response(200) |> get_in(["message", "images"])

      Application.put_env(:aveline, :files, Setting.database())
      assert_error_sent 500, fn -> conn |> recycle() |> get(url) end

      out = capture_io(fn -> Aveline.Release.doctor() end)
      assert out =~ "doctor: files: kept in the database"
      assert out =~ "1 files are in a bucket, and no bucket is configured"
    end
  end

  describe "the mover" do
    # Files written while the instance kept them in the database.
    defp held_in_database(n) do
      Application.put_env(:aveline, :files, Setting.database())
      owner = account("owner")
      conn = signed_in(owner)
      id = new_thread(conn, "Old")
      for i <- 1..n, do: conn |> post_image(id, image(i)) |> json_response(200)
      Application.put_env(:aveline, :files, %Setting{store: :s3, bucket: fake_s3().bucket})
      conn
    end

    defp served(conn) do
      for [id | _] <- rows(), do: conn |> recycle() |> get("#{papi()}/files/#{id}") |> response(200)
    end

    test "into the bucket and back, each file checked, served the same throughout" do
      server = fake_s3()
      conn = held_in_database(3)
      before = served(conn)
      assert Enum.all?(rows(), &match?([_, "database", nil, false, _], &1))

      assert %{moved: 3, stopped: nil} = Mover.run(server.bucket, :s3, pause_ms: 0, batch: 2)
      assert Enum.all?(rows(), &match?([_, "s3", "w/" <> _, true, _], &1))
      assert in_bucket(server) == 3
      assert served(conn) == before

      # Again: nothing left to move.
      assert %{moved: 0, stopped: nil} = Mover.run(server.bucket, :s3, pause_ms: 0)

      assert %{moved: 3, stopped: nil} = Mover.run(server.bucket, :database, pause_ms: 0, batch: 2)
      assert Enum.all?(rows(), &match?([_, "database", nil, false, _], &1))
      assert in_bucket(server) == 0
      assert served(conn) == before
    end

    test "stopped by a failing bucket, it keeps what it moved, says why, and resumes" do
      server = fake_s3()
      conn = held_in_database(4)
      before = served(conn)

      FakeS3.mode(server, {:fail_after, 2})
      assert %{moved: 2, stopped: %{reason: {:status, 500}}} = Mover.run(server.bucket, :s3, pause_ms: 0)
      assert Enum.map(rows(), &Enum.at(&1, 1)) == ["s3", "s3", "database", "database"]
      assert in_bucket(server) == 2

      FakeS3.mode(server, :ok)
      assert %{moved: 2, stopped: nil} = Mover.run(server.bucket, :s3, pause_ms: 0)
      assert Enum.all?(rows(), &match?([_, "s3" | _], &1))
      assert in_bucket(server) == 4
      assert served(conn) == before
    end

    test "a copy that reads back wrong is not trusted: the row keeps its bytes and the object goes" do
      server = fake_s3()
      held_in_database(2)

      FakeS3.mode(server, :wrong_bytes)
      assert %{moved: 0, stopped: %{reason: :copy_differs}} = Mover.run(server.bucket, :s3, pause_ms: 0)
      assert Enum.all?(rows(), &match?([_, "database", nil, false, _], &1))
      assert in_bucket(server) == 0
    end

    test "back into the database, an object that reads back wrong stops it, the row unchanged" do
      server = fake_s3()
      held_in_database(2)
      assert %{moved: 2} = Mover.run(server.bucket, :s3, pause_ms: 0)

      for mode <- [:wrong_bytes, :short_bytes] do
        FakeS3.mode(server, mode)
        assert %{moved: 0, stopped: %{reason: reason}} = Mover.run(server.bucket, :database, pause_ms: 0)
        assert reason in [:wrong_digest, {:wrong_size, byte_size(image(1)), byte_size(image(1)) - 1}]
        assert Enum.all?(rows(), &match?([_, "s3" | _], &1))
        assert in_bucket(server) == 2
      end
    end

    test "the operator's task: a dry run counts, a write moves into FILE_STORE's store" do
      server = fake_s3()
      held_in_database(2)

      out = capture_io(fn -> assert Aveline.Release.move_files() == :ok end)
      assert out =~ "#{slug()}: 2 in the database, 0 in the bucket"
      assert out =~ "dry run: 2 files would move into the bucket"
      assert in_bucket(server) == 0

      out = capture_io(fn -> assert Aveline.Release.move_files(write: true, pause_ms: 0) == :ok end)
      assert out =~ "#{slug()}: 2 moved"
      assert out =~ "Done: 2 moved."
      assert in_bucket(server) == 2

      FakeS3.mode(server, :fail)

      out =
        capture_io(fn ->
          assert Aveline.Release.move_files(to: :database, write: true, pause_ms: 0) == {:error, :stopped}
        end)

      assert out =~ "Stopped after 0 moved"
      assert out =~ "Run it again to resume."

      Application.put_env(:aveline, :files, Setting.database())
      out = capture_io(fn -> assert Aveline.Release.move_files(write: true) == {:error, :no_bucket} end)
      assert out =~ "No bucket is configured"
    end

    test "the sweep lists objects no row names, over an hour old, and deletes them on write" do
      server = fake_s3()
      conn = held_in_database(1)
      assert %{moved: 1} = Mover.run(server.bucket, :s3, pause_ms: 0)
      [[_, _, named, _, _]] = rows()

      stray = "w/#{workspace_id()}/#{Ecto.UUID.generate()}"
      young = "w/#{workspace_id()}/#{Ecto.UUID.generate()}"
      FakeS3.plant(server, stray, "x")
      FakeS3.plant(server, young, "y")
      FakeS3.plant(server, "backups/keep-me", "z")
      for key <- [stray, named, "backups/keep-me"], do: FakeS3.age(server, key, 7200)

      out = capture_io(fn -> assert Aveline.Release.sweep_files() == :ok end)
      assert out =~ "orphan: #{stray}"
      refute out =~ named
      refute out =~ young
      assert out =~ "dry run: 1 orphans"
      assert in_bucket(server) == 4

      capture_io(fn -> assert Aveline.Release.sweep_files(write: true) == :ok end)
      assert Map.keys(FakeS3.objects(server)) |> Enum.sort() == Enum.sort(["backups/keep-me", named, young])
      assert length(served(conn)) == 1
    end
  end
end

defmodule AvelineWeb.FilesTenancyTest do
  @moduledoc """
  Tenancy under either store (docs/testing.md, "Tenancy"): a file of
  workspace A is never served through workspace B, to B's owner or B's
  agent, whether its bytes are in the row or in the bucket.
  """
  use AvelineWeb.WorkshopCase, async: false, parameterize: [%{file_store: :database}, %{file_store: :s3}]

  test "a file of workspace A is never served through workspace B, to B's owner or B's agent", %{file_store: store} do
    owner = account("owner")
    conn = signed_in(owner)
    id = conn |> post("/papi/workshop/threads", %{"text" => "Mine"}) |> json_response(200) |> get_in(["thread", "id"])

    [%{"id" => file_id}] =
      conn
      |> recycle()
      |> post("/papi/workshop/threads/#{id}/messages", %{"images" => [png_upload()]})
      |> json_response(200)
      |> get_in(["message", "images"])

    assert conn |> recycle() |> get("#{papi()}/files/#{file_id}") |> response(200) == png()
    held = Repo.query!("SELECT store FROM files WHERE id = $1", [file_id]).rows
    assert held == [[Atom.to_string(store)]]

    # B: another workspace, its owner and its deployer.
    other = account(nil, "other")
    slug_b = "b-#{System.unique_integer([:positive])}"
    new = %Aveline.Workspaces.NewWorkspace{name: slug_b, slug: slug_b}
    {:ok, place_b} = Aveline.Workspaces.Store.create(new, other.id, DateTime.utc_now())
    {:ok, %{key: key_b}} = Aveline.Agents.mint_deployer(Aveline.Chat.Scope.from_place(place_b), nil, DateTime.utc_now())

    tries = [
      fn -> other |> signed_in() |> get("/papi/workspaces/#{slug_b}/files/#{file_id}") end,
      fn -> other |> signed_in() |> get("#{papi()}/files/#{file_id}") end,
      fn -> agent(Phoenix.ConnTest.build_conn(), key_b) |> get("/api/workspaces/#{slug_b}/agent/files/#{file_id}") end,
      fn -> agent(Phoenix.ConnTest.build_conn(), key_b) |> get("/api/workspaces/#{slug()}/agent/files/#{file_id}") end
    ]

    for try <- tries, do: assert(unknown_answer(try) == {:unknown, 404})
  end
end
