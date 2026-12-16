defmodule AvelineWeb.PhotoTest do
  @moduledoc """
  A person's photo through its doors (docs/api.md, "A person's photo";
  `Aveline.Photos`), with the bytes in the bucket (`FILE_STORE=s3`, as
  the hosted instance runs) unless a test says the database: who may read
  one (oneself, and whoever is in a workspace with them now) and who
  gets the unknown answer; what is kept of the file sent; every refusal;
  the account's minute and the page's token; what a page is told, live
  and on load; two changes at once; and what happens to the object when
  the photo is changed, removed, read while it is replaced, refused by
  the bucket, or its account deleted; the mover, the sweep and the
  doctor; and a release from before photos beside this one.
  """
  use AvelineWeb.ChatCase, async: false

  import ExUnit.CaptureIO
  import ExUnit.CaptureLog

  alias Aveline.Chat.Store.Broadcasts
  alias Aveline.{FakeS3, Jpegs, Photos}
  alias Aveline.Files.{Mover, Setting}

  @photo Jpegs.photo()
  @another Jpegs.photo(shade: 150)

  setup do
    server = FakeS3.start()
    Application.put_env(:aveline, :files, %Setting{store: :s3, bucket: server.bucket})

    on_exit(fn ->
      Application.delete_env(:aveline, :files)
      FakeS3.stop(server)
    end)

    ann = account("ann")
    ben = account("ben")
    ws = workspace(ann, "lantern")
    member!(ws, ben, "member")
    cat = account("cat")
    other = workspace(cat, "other")
    %{server: server, ann: ann, ben: ben, ws: ws, cat: cat, other: other}
  end

  defp send_photo(conn, bytes, type \\ "image/jpeg") do
    conn
    |> Plug.Conn.put_req_header("content-type", type)
    |> Phoenix.ConnTest.dispatch(@endpoint, :post, "/papi/me/photo", bytes)
  end

  defp set(user, bytes \\ @photo), do: user |> signed_in() |> send_photo(bytes)
  defp set!(user, bytes \\ @photo), do: user |> set(bytes) |> ok!() |> Map.fetch!("photo")
  defp remove(user), do: Phoenix.ConnTest.dispatch(signed_in(user), @endpoint, :delete, "/papi/me/photo", nil)
  defp own(user, version), do: user |> signed_in() |> get("/papi/me/photo/#{version}")
  defp see(ws, reader, person, version), do: person_get(ws, reader, "/people/#{person.id}/photo/#{version}")
  defp said(status, message), do: {status, ~s({"ok":false,"error":{"code":"validation_failed","message":"#{message}"}})}

  defp rebuilt(bytes) do
    {:ok, %{bytes: rebuilt}} = Photos.Jpeg.rebuild(bytes)
    rebuilt
  end

  defp rows do
    Repo.query!("SELECT user_id::text, store, object_key, bytes IS NULL FROM user_photos ORDER BY id").rows
  end

  defp keys(server), do: server |> FakeS3.objects() |> Map.keys() |> Enum.sort()
  defp in_database, do: Application.put_env(:aveline, :files, Setting.database())
  defp later, do: DateTime.add(DateTime.utc_now(), 7200, :second)

  describe "who reads it" do
    test "oneself, and whoever is in a workspace with them: the rebuilt photo, with a file's headers", ctx do
      v = set!(ctx.ann)

      for conn <- [own(ctx.ann, v), see(ctx.ws, ctx.ben, ctx.ann, v), see(ctx.ws, ctx.ann, ctx.ann, v)] do
        assert {conn.status, conn.resp_body} == {200, rebuilt(@photo)}
        assert get_resp_header(conn, "content-type") == ["image/jpeg"]
        assert get_resp_header(conn, "x-content-type-options") == ["nosniff"]
        assert get_resp_header(conn, "content-security-policy") == ["default-src 'none'; sandbox"]
        assert get_resp_header(conn, "cache-control") == ["private, max-age=31536000, immutable"]
      end
    end

    test "an outsider, someone signed out, another workspace and an agent: the unknown answer", ctx do
      v = set!(ctx.ann)
      path = "/people/#{ctx.ann.id}/photo/#{v}"

      # Not in the workspace; in one she is not in; signed out of both doors.
      assert person_get(ctx.ws, ctx.cat, path) |> unknown?()
      assert person_get(ctx.other, ctx.cat, path) |> unknown?()
      assert guest() |> get(papi(ctx.ws) <> path) |> unknown?()
      assert guest() |> get("/papi/me/photo/#{v}") |> unknown?()
      # One's own door gives nobody else's, not even a colleague's.
      assert own(ctx.ben, v) |> unknown?()

      key = deployer(ctx.ws)
      assert agent_get(ctx.ws, key, path) |> unknown?()
      assert as_agent(key) |> get(papi(ctx.ws) <> path) |> unknown?()
      assert as_agent(key) |> get("/papi/me/photo/#{v}") |> unknown?()
      assert as_agent(key) |> send_photo(@photo) |> refused() == {401, "signed_out"}
      for p <- ["/api/me/photo", "/api/me/photo/#{v}"], do: assert(as_agent(key) |> get(p) |> unknown?())
    end

    test "someone who left, or was removed: nobody there reads theirs, and they read nobody's", ctx do
      {a, b} = {set!(ctx.ann), set!(ctx.ben, @another)}
      assert see(ctx.ws, ctx.ann, ctx.ben, b).status == 200
      unmember!(ctx.ws, ctx.ben)

      assert see(ctx.ws, ctx.ann, ctx.ben, b) |> unknown?()
      assert see(ctx.ws, ctx.ben, ctx.ann, a) |> unknown?()
      # Their own stays theirs; back in, it is seen again.
      assert own(ctx.ben, b).status == 200
      member!(ctx.ws, ctx.ben, "member")
      assert see(ctx.ws, ctx.ann, ctx.ben, b).status == 200
    end

    test "the same photo in every workspace they are in, by each one's own address", ctx do
      v = set!(ctx.ann)
      member!(ctx.other, ctx.ann, "member")
      assert see(ctx.other, ctx.cat, ctx.ann, v).resp_body == rebuilt(@photo)
      assert see(ctx.ws, ctx.cat, ctx.ann, v) |> unknown?()
    end

    test "only under the version it has now and the id it is written with", ctx do
      old = set!(ctx.ann)
      v = set!(ctx.ann, @another)
      theirs = set!(ctx.ben)

      for bad <- [old, theirs, v + 100, 0, "0#{v}", "latest", "#{v}.jpg", "-1", "99999999999999999999"] do
        assert see(ctx.ws, ctx.ben, ctx.ann, bad) |> unknown?(), "#{bad}"
        if bad != theirs, do: assert(own(ctx.ann, bad) |> unknown?(), "#{bad}")
      end

      for bad <- [ctx.ann.name, String.upcase(ctx.ann.id), "me", ctx.cat.id, Ecto.UUID.generate()] do
        assert person_get(ctx.ws, ctx.ben, "/people/#{bad}/photo/#{v}") |> unknown?(), bad
      end
    end
  end

  describe "setting and removing" do
    test "what is kept is the photo alone: no place, no thumbnail, no tail", ctx do
      [start | rest] = Jpegs.pieces()
      exif = {:segment, 0xE1, "Exif" <> <<0, 0>> <> "SECRETPLACE" <> Jpegs.photo(side: 64)}
      v = set!(ctx.ann, Jpegs.encode([start, exif | rest]) <> "SECRETPLACE")

      assert own(ctx.ann, v).resp_body == rebuilt(@photo)
      assert [bytes] = Map.values(FakeS3.objects(ctx.server))
      refute bytes =~ "SECRETPLACE"
    end

    test "every refusal a request reaches, byte for byte; the photo there was stays", ctx do
      v = set!(ctx.ann)
      jpeg = said(422, "A photo is sent as a JPEG.")

      driven = [
        {"nothing", set(ctx.ann, ""), said(422, "Choose a photo first.")},
        {"too big", set(ctx.ann, @photo <> :binary.copy(<<0>>, 200_000)), said(422, "A photo is 200 KB at most.")},
        {"one byte too big", set(ctx.ann, @photo <> :binary.copy(<<0>>, 200_001 - byte_size(@photo))),
         said(422, "A photo is 200 KB at most.")},
        {"a PNG called a JPEG", set(ctx.ann, png()), jpeg},
        {"cut short", set(ctx.ann, binary_part(@photo, 0, 2_000)), jpeg},
        {"another type", ctx.ann |> signed_in() |> send_photo(@photo, "image/png"), jpeg},
        {"a type that only begins so", ctx.ann |> signed_in() |> send_photo(@photo, "image/jpeg2000"), jpeg},
        {"JSON", ctx.ann |> signed_in() |> post("/papi/me/photo", %{"photo" => "x"}), jpeg},
        {"another size", set(ctx.ann, Jpegs.photo(side: 256)), said(422, "A photo is 512 by 512 pixels.")}
      ]

      for {what, conn, expected} <- driven do
        assert {conn.status, conn.resp_body} == expected, what
        assert get_resp_header(conn, "cache-control") == ["private, no-store"], what
      end

      assert own(ctx.ann, v).status == 200
      assert [[_, "s3", key, true]] = rows()
      assert keys(ctx.server) == [key]
    end

    test "its type in any case, with parameters", ctx do
      for type <- ["IMAGE/JPEG", "image/jpeg; q=1"],
          do: assert((ctx.ann |> signed_in() |> send_photo(@photo, type)).status == 200, type)
    end

    test "as large as a photo may be", ctx do
      assert set(ctx.ann, @photo <> :binary.copy(<<0>>, 200_000 - byte_size(@photo))).status == 200
    end

    test "signed out, neither; without the page's token, neither", ctx do
      v = set!(ctx.ann)
      assert guest() |> send_photo(@photo) |> refused() == {401, "signed_out"}

      assert guest() |> Phoenix.ConnTest.dispatch(@endpoint, :delete, "/papi/me/photo", nil) |> refused() ==
               {401, "signed_out"}

      forged = fn -> ctx.ann |> signed_in() |> Plug.Conn.put_private(:plug_skip_csrf_protection, false) end
      assert forged.() |> send_photo(@another) |> refused() == {403, "csrf"}

      assert forged.() |> Phoenix.ConnTest.dispatch(@endpoint, :delete, "/papi/me/photo", nil) |> refused() ==
               {403, "csrf"}

      assert Photos.version(ctx.ann.id) == v
    end

    test "an account's minute: past it, 429 before the body is looked at; another's is its own", ctx do
      for _ <- 1..Photos.changes_per_minute(), do: assert(set(ctx.ann, "x").status == 422)
      conn = set(ctx.ann)
      assert refused(conn) == {429, "rate_limited"}
      assert [_] = get_resp_header(conn, "retry-after")
      assert remove(ctx.ann) |> refused() == {429, "rate_limited"}
      assert set(ctx.ben).status == 200
    end

    test "reading has a minute of its own", ctx do
      v = set!(ctx.ann)
      reads = for _ <- 1..(Photos.reads_per_minute() + 1), do: own(ctx.ann, v).status
      assert {List.first(reads), List.last(reads)} == {200, 429}
    end

    test "removed: gone for everyone; removed again, nothing happens", ctx do
      v = set!(ctx.ann)
      assert remove(ctx.ann) |> ok!() == %{"ok" => true, "photo" => nil, "removed" => true}
      assert own(ctx.ann, v) |> unknown?()
      assert see(ctx.ws, ctx.ben, ctx.ann, v) |> unknown?()
      assert remove(ctx.ann) |> ok!() == %{"ok" => true, "photo" => nil, "removed" => false}
      assert rows() == []
    end
  end

  describe "what a page is told" do
    test "oneself and everyone of the workspace, with their photo's version or null, on load", ctx do
      v = set!(ctx.ann)
      {ann, ben} = {ctx.ann.id, ctx.ben.id}

      assert %{"user" => %{"id" => ^ann, "photo" => ^v}} = signed_in(ctx.ann) |> get("/papi/me") |> ok!()
      assert %{"user" => %{"id" => ^ben, "photo" => nil}} = signed_in(ctx.ben) |> get("/papi/me") |> ok!()
      assert signed_in(ctx.ann) |> get("/new") |> html_response(200) =~ ~s(&quot;photo&quot;:#{v})

      for path <- ["/", "/?archived=1", "/?archived=all"] do
        %{"people" => people} = person_get(ctx.ws, ctx.ben, path) |> ok!()
        assert Map.new(people, &{&1["id"], &1["photo"]}) == %{ann => v, ben => nil}, path
      end

      %{"members" => members} = person_get(ctx.ws, ctx.ben, "/members") |> ok!()
      assert Map.new(members, &{&1["id"], &1["photo"]}) == %{ann => v, ben => nil}

      # Renamed, the answer still says the photo.
      assert %{"user" => %{"photo" => ^v}} =
               signed_in(ctx.ann) |> post("/papi/me/username", %{"username" => ctx.ann.name <> "x"}) |> ok!()
    end

    test "agents are told nothing of it: no answer of theirs changes", ctx do
      key = deployer(ctx.ws)
      person_thread(ctx.ws, ctx.ann, "hello")
      before = agent_get(ctx.ws, key, "/threads").resp_body
      set!(ctx.ann)
      assert agent_get(ctx.ws, key, "/threads").resp_body == before
      refute before =~ "photo"
    end

    test "a change reaches every workspace they are in, and no other", ctx do
      third = workspace(ctx.ann, "third")
      for ws <- [ctx.ws, ctx.other, third], do: AvelineWeb.Endpoint.subscribe("w:" <> ws.id <> ":lobby")
      ann = ctx.ann.id

      heard = fn version ->
        for ws <- [ctx.ws, third] do
          topic = "w:" <> ws.id <> ":lobby"

          assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "activity", payload: payload}
          assert payload == %{"kind" => "photo", "user_id" => ann, "photo" => version}
        end
      end

      v = set!(ctx.ann)
      heard.(v)
      remove(ctx.ann) |> ok!()
      heard.(nil)

      # Refused, or nothing to remove: nobody is told.
      set(ctx.ann, "x")
      remove(ctx.ann) |> ok!()
      refute_receive %Phoenix.Socket.Broadcast{}, 50
      assert Broadcasts.lobby_topic(ctx.ws.scope) == "w:" <> ctx.ws.id <> ":lobby"
    end
  end

  describe "the object in the bucket" do
    test "the row names it and holds no bytes; changed or removed, the old one goes", ctx do
      set!(ctx.ann)
      assert [[ann, "s3", key, true]] = rows()
      assert ann == ctx.ann.id
      assert String.starts_with?(key, "u/#{ann}/")
      assert keys(ctx.server) == [key]

      set!(ctx.ann, @another)
      assert [[^ann, "s3", key2, true]] = rows()
      assert key2 != key
      assert keys(ctx.server) == [key2]

      remove(ctx.ann) |> ok!()
      assert keys(ctx.server) == []
    end

    test "a bucket that does not take the new one: a sentence, and the old photo stays", ctx do
      v = set!(ctx.ann)
      [row] = rows()
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.ws.id <> ":lobby")
      FakeS3.mode(ctx.server, :fail)
      {conn, _log} = with_log(fn -> set(ctx.ann, @another) end)

      assert {conn.status, conn.resp_body} ==
               {429,
                ~s({"ok":false,"error":{"code":"images_unavailable","message":"Your photo could not be stored just now. Try again in a minute.","retry_after_s":60}})}

      FakeS3.mode(ctx.server, :ok)
      assert rows() == [row]
      assert own(ctx.ann, v).resp_body == rebuilt(@photo)
      refute_receive %Phoenix.Socket.Broadcast{}, 20
    end

    test "an old object that cannot be deleted: the new photo stands, and the sweep takes the old one", ctx do
      set!(ctx.ann)
      [old] = keys(ctx.server)
      FakeS3.plant(ctx.server, old, "x")
      # Deleted from under us, then back: what a failed delete leaves.
      v = set!(ctx.ann, @another)
      FakeS3.plant(ctx.server, old, rebuilt(@photo))

      # Within the hour it may be someone's upload in flight: left alone.
      assert Mover.orphans(ctx.server.bucket, DateTime.utc_now(), true) == {:ok, []}
      assert Mover.orphans(ctx.server.bucket, later(), true) == {:ok, [old]}
      assert own(ctx.ann, v).status == 200
    end

    test "a read that finds the object gone (a change landed first) is the unknown answer, not a fault", ctx do
      v = set!(ctx.ann)
      [key] = keys(ctx.server)
      Agent.update(ctx.server.state, &%{&1 | objects: %{}})

      # Its row names it still: the bucket has lost it, and the log says so.
      for read <- [fn -> own(ctx.ann, v) end, fn -> see(ctx.ws, ctx.ben, ctx.ann, v) end] do
        {conn, log} = with_log(read)
        assert unknown?(conn)
        assert log =~ "photos: #{key} is not in the bucket, and its row names it"
      end

      # Any other answer of the bucket's is the operator's to see; bytes
      # that come back wrong are never served.
      w = set!(ctx.ann)

      for mode <- [:fail, :wrong_bytes, :short_bytes] do
        FakeS3.mode(ctx.server, mode)

        with_log(fn ->
          assert_raise RuntimeError, ~r/could not be read from the bucket/, fn -> own(ctx.ann, w) end
        end)
      end
    end

    test "the account deleted: the photo is nobody's to read at once, and the sweep takes its object", ctx do
      v = set!(ctx.ben)
      kept = set!(ctx.ann)
      [[_, _, key, _]] = Enum.filter(rows(), fn [id | _] -> id == ctx.ben.id end)
      Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [ctx.ben.id])

      assert [[ann, _, _, _]] = rows()
      assert ann == ctx.ann.id
      assert see(ctx.ws, ctx.ann, ctx.ben, v) |> unknown?()
      assert Mover.orphans(ctx.server.bucket, later(), true) == {:ok, [key]}
      assert own(ctx.ann, kept).status == 200
      assert length(keys(ctx.server)) == 1
    end

    test "set for an account deleted while the photo was on its way: refused, and its object goes", ctx do
      reader = %Aveline.Accounts.Reader{user_id: Ecto.UUID.generate(), email: "x", username: "x", session_id: "x"}

      assert Photos.set_json(reader, @photo, Aveline.Settings.files(), DateTime.utc_now()) == {:error, :not_found}
      assert rows() == []
      assert keys(ctx.server) == []
    end
  end

  describe "in the database (FILE_STORE=database)" do
    test "the row holds the bytes; set, read, changed, removed", ctx do
      in_database()
      v = set!(ctx.ann)
      assert [[_, "database", nil, false]] = rows()
      assert own(ctx.ann, v).resp_body == rebuilt(@photo)
      w = set!(ctx.ann, @another)
      assert own(ctx.ann, v) |> unknown?()
      assert see(ctx.ws, ctx.ben, ctx.ann, w).resp_body == rebuilt(@another)
      remove(ctx.ann) |> ok!()
      assert rows() == []
      assert keys(ctx.server) == []
    end

    test "a row holds its bytes or names its object, never both or neither", ctx do
      insert = fn bytes, store, key ->
        Repo.query(
          "INSERT INTO user_photos (user_id, size, bytes, store, object_key, sha256, inserted_at) " <>
            "VALUES ($1::text::uuid, 1, $2, $3, $4, $5, now())",
          [ctx.ann.id, bytes, store, key, :crypto.hash(:sha256, "x")],
          mode: :savepoint
        )
      end

      for {bytes, store, key} <- [
            {"x", "s3", "u/a"},
            {nil, "s3", nil},
            {nil, "database", nil},
            {"x", "database", "u/a"}
          ] do
        assert {:error, %{postgres: %{constraint: "user_photos_store"}}} = insert.(bytes, store, key)
      end

      assert {:ok, _} = insert.("x", "database", nil)
      assert {:error, %{postgres: %{constraint: "user_photos_user_id_index"}}} = insert.("x", "database", nil)
    end
  end

  describe "the operator's tasks" do
    test "the mover, both ways: the photos after the workspaces' files, the version kept", ctx do
      in_database()
      {a, b} = {set!(ctx.ann), set!(ctx.ben, @another)}
      both = fn -> {own(ctx.ann, a).resp_body, own(ctx.ben, b).resp_body} end
      photos = {rebuilt(@photo), rebuilt(@another)}
      setting = %Setting{store: :s3, bucket: ctx.server.bucket}
      Application.put_env(:aveline, :files, setting)

      dry = capture_io(fn -> Aveline.Release.move_files() end)
      assert dry =~ "people's photos: 2 in the database, 0 in the bucket"
      assert dry =~ "2 files would move into the bucket"
      assert {"people's photos", %{database: 2, s3: 0}} = List.last(Mover.plan())

      out = capture_io(fn -> assert Aveline.Release.move_files(write: true, pause_ms: 0) == :ok end)
      assert out =~ "people's photos: 2 moved"
      assert [[_, "s3", "u/" <> _ = key, true], [_, "s3", "u/" <> _, true]] = rows()
      assert key =~ ctx.ann.id
      assert both.() == photos
      assert length(keys(ctx.server)) == 2
      # Again: nothing is left to move.
      assert Mover.run(ctx.server.bucket, :s3, pause_ms: 0) == %{moved: 0, stopped: nil}

      assert Mover.run(ctx.server.bucket, :database, pause_ms: 0) == %{moved: 2, stopped: nil}
      assert [[_, "database", nil, false], [_, "database", nil, false]] = rows()
      assert both.() == photos
      assert keys(ctx.server) == []
    end

    test "the mover stops at a bucket that fails or lies, names the photos, and goes on from there", ctx do
      in_database()
      v = set!(ctx.ann)

      for {mode, reason} <- [{:fail, {:status, 500}}, {:wrong_bytes, :copy_differs}] do
        FakeS3.mode(ctx.server, mode)

        {report, _log} = with_log(fn -> Mover.run(ctx.server.bucket, :s3, pause_ms: 0) end)
        assert report == %{moved: 0, stopped: %{workspace: "people's photos", file_id: v, reason: reason}}
        assert [[_, "database", nil, false]] = rows()
      end

      FakeS3.mode(ctx.server, :ok)
      assert Mover.run(ctx.server.bucket, :s3, pause_ms: 0) == %{moved: 1, stopped: nil}
      Application.put_env(:aveline, :files, %Setting{store: :s3, bucket: ctx.server.bucket})
      assert own(ctx.ann, v).status == 200
    end

    test "a photo replaced while the mover holds its row is passed over, and what it put goes", ctx do
      in_database()
      v = set!(ctx.ann)
      w = set!(ctx.ann, @another)
      assert v != w
      # The mover's switch, on the row that was: it names nothing now.
      assert Aveline.Files.Store.point_to_bucket(:photos, v, "u/a/b", :crypto.hash(:sha256, "x")) == :changed
      assert Aveline.Files.Database.put({:photos, v}, rebuilt(@photo)) == {:error, :not_found}
      refute Aveline.Files.Store.there?(:photos, v)
      assert Aveline.Files.Store.there?(:photos, w)
      assert own(ctx.ann, w).resp_body == rebuilt(@another)
    end

    test "the sweep takes no photo for an orphan, nor a file of a workspace for one", ctx do
      v = set!(ctx.ann)
      %{"logo" => logo} = person_post(ctx.ws, ctx.ann, "/logo", %{"logo" => png_upload()}) |> ok!()
      stray = "u/#{Ecto.UUID.generate()}/#{Ecto.UUID.generate()}"
      FakeS3.plant(ctx.server, stray, "x")
      FakeS3.plant(ctx.server, "u/not-ours", "x")

      assert Mover.orphans(ctx.server.bucket, later(), true) == {:ok, [stray]}
      assert own(ctx.ann, v).status == 200
      assert person_get(ctx.ws, ctx.ann, "/logo/#{logo}").status == 200
    end

    test "the doctor counts photos a bucket holds when no bucket is configured", ctx do
      set!(ctx.ann)
      in_database()
      out = capture_io(fn -> Aveline.Release.doctor() end)
      assert out =~ "1 files are in a bucket, and no bucket is configured"
    end
  end

  describe "a release from before photos, beside this one (a deploy, a rollback)" do
    # Its sweep, word for word as that release has it (v2 at cbef932,
    # `Aveline.Files.Mover.orphans/3` and `Aveline.Files.Rules.orphan?/3`):
    # it lists `w/`, and knows `w/` keys alone as its own.
    defp the_sweep_before(bucket, now) do
      named = Aveline.Files.Store.workspaces() |> Enum.flat_map(&Aveline.Files.Store.keys/1) |> MapSet.new()
      {:ok, objects, nil} = Aveline.Files.S3.list(bucket, "w/", nil)

      ours? = fn key ->
        case String.split(key, "/") do
          ["w", workspace_id, token] -> match?({:ok, _}, Ecto.UUID.cast(workspace_id)) and byte_size(token) == 36
          _ -> false
        end
      end

      for %{key: key, last_modified: at} <- objects,
          ours?.(key) and not MapSet.member?(named, key) and DateTime.diff(now, at, :second) > 3600,
          do: Aveline.Files.S3.delete({bucket, key})

      # Nor would it take one for its own, were it to list them all.
      {:ok, all, nil} = Aveline.Files.S3.list(bucket, "", nil)
      refute Enum.any?(all, &(String.starts_with?(&1.key, "u/") and ours?.(&1.key)))
    end

    test "its sweep deletes no photo: it never lists them, and would not know one for its own", ctx do
      v = set!(ctx.ann)
      stray = "w/#{Ecto.UUID.generate()}/#{Ecto.UUID.generate()}"
      FakeS3.plant(ctx.server, stray, "x")

      the_sweep_before(ctx.server.bucket, later())

      refute stray in keys(ctx.server)
      assert own(ctx.ann, v).resp_body == rebuilt(@photo)
    end

    test "its schema and this one's are the same for it: the table is new, and nothing it writes touches it", ctx do
      v = set!(ctx.ann)

      # What it does to an account (a sign-in, a rename) leaves the photo.
      :ok = Aveline.Accounts.Users.touch_login(ctx.ann.id, DateTime.utc_now())
      :ok = Aveline.Accounts.Users.claim_username(ctx.ann.id, ctx.ann.name <> "y")
      assert own(ctx.ann, v).status == 200

      # The migration adds one table and alters none.
      source = File.read!("priv/repo/migrations/20261222000000_user_photos.exs")
      assert source =~ "SET LOCAL lock_timeout TO '5s'"
      assert source =~ "create table(:user_photos"
      refute source =~ ~r/alter table|ALTER TABLE|execute|drop /
    end
  end
end
