defmodule AvelineWeb.LogoTest do
  @moduledoc """
  A workspace's logo through its doors (docs/api.md, "A workspace's
  logo"; `Aveline.Workspaces.LogoDoors`): an owner sets and removes it,
  any member reads it, and nobody else learns it is there. Every caller
  at every door (the door matrix tries the strangers again, with every
  other door); every refusal a request reaches, byte for byte; what is
  kept (the file, the record of who and when); the version a page is told
  (the shell, `/papi/me`, the lobby); tenancy; the bucket; the schema.
  """
  use AvelineWeb.ChatCase, async: false

  import ExUnit.CaptureLog

  alias Aveline.FakeS3

  @jpeg <<0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, 32, 0, 48, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1>>
  @webp "RIFF" <> <<30::little-32>> <> "WEBP" <> "VP8X" <> <<10::little-32, 0::32, 63::little-24, 31::little-24>>
  @gif "GIF89a" <> <<4::little-16, 4::little-16, 0, 0, 0>>
  @svg ~s|<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><script>alert(1)</script></svg>|

  setup do
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "logo")
    member!(ws, member, "member")
    other_owner = account("oth")
    other = workspace(other_owner, "other")
    %{owner: owner, member: member, ws: ws, other: other, other_owner: other_owner, outsider: account("out")}
  end

  defp upload(bytes, name \\ "logo.png", type \\ "image/png") do
    path = Path.join(System.tmp_dir!(), "avl-logo-#{System.unique_integer([:positive])}")
    File.write!(path, bytes)
    %Plug.Upload{path: path, filename: name, content_type: type}
  end

  defp set(ws, user, bytes \\ png()), do: person_post(ws, user, "/logo", %{"logo" => upload(bytes)})
  defp remove(ws, user), do: Phoenix.ConnTest.dispatch(signed_in(user), @endpoint, :delete, papi(ws) <> "/logo", nil)
  defp bytes(conn), do: {conn.status, conn.resp_body}
  defp said(status, code, message), do: {status, ~s({"ok":false,"error":{"code":"#{code}","message":"#{message}"}})}

  defp logo_rows(ws),
    do:
      Repo.query!("SELECT kind, file_id FROM workspace_logos WHERE workspace_id = $1::text::uuid ORDER BY id", [ws.id]).rows

  defp file_rows(ws),
    do:
      Repo.query!("SELECT id FROM files WHERE workspace_id = $1::text::uuid AND message_id IS NULL ORDER BY id", [ws.id]).rows

  describe "an owner sets, a member reads, an owner removes" do
    test "the whole round, with who did it and when", ctx do
      assert %{"logo" => nil, "change" => nil} = person_get(ctx.ws, ctx.member, "/logo") |> ok!()

      before = System.system_time(:millisecond)
      assert %{"logo" => v1, "change" => change} = set(ctx.ws, ctx.owner) |> ok!()
      assert is_integer(v1)
      assert %{"kind" => "set", "role" => "owner", "by" => %{"name" => name, "id" => id}, "at_ms" => at} = change
      assert {name, id} == {ctx.owner.name, ctx.owner.id}
      assert at >= before

      # Any member reads the facts and the image: the stored, sniffed type,
      # never sniffed again, private to this browser.
      for who <- [ctx.owner, ctx.member] do
        assert %{"logo" => ^v1, "change" => %{"kind" => "set"}} = person_get(ctx.ws, who, "/logo") |> ok!()
        image = person_get(ctx.ws, who, "/logo/#{v1}")
        assert image.status == 200
        assert image.resp_body == png()
        assert get_resp_header(image, "content-type") == ["image/png"]
        assert get_resp_header(image, "x-content-type-options") == ["nosniff"]
        assert get_resp_header(image, "cache-control") == ["private, max-age=31536000, immutable"]
        assert get_resp_header(image, "content-security-policy") == ["default-src 'none'; sandbox"]
      end

      # A new logo is a new version; the old address names nothing now.
      assert %{"logo" => v2} = set(ctx.ws, ctx.owner, @jpeg) |> ok!()
      assert v2 != v1
      assert person_get(ctx.ws, ctx.member, "/logo/#{v1}") |> unknown?()
      image = person_get(ctx.ws, ctx.member, "/logo/#{v2}")
      assert {image.resp_body, get_resp_header(image, "content-type")} == {@jpeg, ["image/jpeg"]}
      assert file_rows(ctx.ws) == [[v2]]

      assert %{"logo" => nil, "removed" => true, "change" => %{"kind" => "removed", "role" => "owner", "by" => by}} =
               remove(ctx.ws, ctx.owner) |> ok!()

      assert by["name"] == ctx.owner.name
      assert person_get(ctx.ws, ctx.member, "/logo/#{v2}") |> unknown?()
      assert %{"logo" => nil, "change" => %{"kind" => "removed"}} = person_get(ctx.ws, ctx.member, "/logo") |> ok!()

      # The record stays, the files are gone; a second remove records nothing.
      assert logo_rows(ctx.ws) == [["set", nil], ["set", nil], ["removed", nil]]
      assert file_rows(ctx.ws) == []
      assert %{"removed" => false} = remove(ctx.ws, ctx.owner) |> ok!()
      assert length(logo_rows(ctx.ws)) == 3
    end

    test "a WebP is a logo too, served as what its bytes are whatever the browser called it", ctx do
      conn = person_post(ctx.ws, ctx.owner, "/logo", %{"logo" => upload(@webp, "logo.svg", "image/svg+xml")})
      %{"logo" => v} = ok!(conn)
      image = person_get(ctx.ws, ctx.owner, "/logo/#{v}")
      assert get_resp_header(image, "content-type") == ["image/webp"]
    end

    test "the record names the role at that moment, and survives the account", ctx do
      %{"logo" => _} = set(ctx.ws, ctx.owner) |> ok!()

      assert [[role, actor]] =
               Repo.query!(
                 "SELECT actor_role, actor_id::text FROM workspace_logos WHERE workspace_id = $1::text::uuid",
                 [
                   ctx.ws.id
                 ]
               ).rows

      assert {role, actor} == {"owner", ctx.owner.id}

      # Demoted since: the record still says an owner set it.
      second = account("own2")
      member!(ctx.ws, second, "owner")
      member!(ctx.ws, ctx.owner, "member")

      assert %{"change" => %{"role" => "owner", "by" => %{"name" => name}}} =
               person_get(ctx.ws, second, "/logo") |> ok!()

      assert name == ctx.owner.name
    end
  end

  describe "every caller" do
    test "a member may read and may not set or remove: the unknown answer, and nothing changes", ctx do
      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()

      assert set(ctx.ws, ctx.member, @jpeg) |> unknown?()
      assert remove(ctx.ws, ctx.member) |> unknown?()
      assert %{"logo" => ^v} = person_get(ctx.ws, ctx.member, "/logo") |> ok!()
      assert person_get(ctx.ws, ctx.member, "/logo/#{v}").resp_body == png()
    end

    test "a stranger, a signed-out browser and another workspace's owner get the unknown answer at every door", ctx do
      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()
      csrf_on = &Plug.Conn.put_private(&1, :plug_skip_csrf_protection, false)

      for {who, conn} <- [
            {"signed out", fn -> csrf_on.(guest()) end},
            {"an outsider", fn -> csrf_on.(signed_in(ctx.outsider)) end},
            {"another workspace's owner", fn -> csrf_on.(signed_in(ctx.other_owner)) end}
          ] do
        base = papi(ctx.ws)
        assert Phoenix.ConnTest.dispatch(conn.(), @endpoint, :get, base <> "/logo", nil) |> unknown?(), who
        assert Phoenix.ConnTest.dispatch(conn.(), @endpoint, :get, base <> "/logo/#{v}", nil) |> unknown?(), who
        assert post(conn.(), base <> "/logo", %{"logo" => upload(@jpeg)}) |> unknown?(), who
        assert Phoenix.ConnTest.dispatch(conn.(), @endpoint, :delete, base <> "/logo", nil) |> unknown?(), who
      end

      assert %{"logo" => ^v} = person_get(ctx.ws, ctx.owner, "/logo") |> ok!()
    end

    test "a write without the page's token is refused as forged; with it, it lands", ctx do
      forged =
        signed_in(ctx.owner)
        |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
        |> post(papi(ctx.ws) <> "/logo", %{"logo" => upload(png())})

      assert refused(forged) == {403, "csrf"}

      forged =
        signed_in(ctx.owner)
        |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
        |> Phoenix.ConnTest.dispatch(@endpoint, :delete, papi(ctx.ws) <> "/logo", nil)

      assert refused(forged) == {403, "csrf"}
      assert logo_rows(ctx.ws) == []
    end

    test "no agent door: a deployer's key and a builder's reach no logo, by any address", ctx do
      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()
      key = deployer(ctx.ws)

      for path <- ["/logo", "/logo/#{v}", "/files/#{v}"] do
        assert agent_get(ctx.ws, key, path) |> unknown?(), path
      end

      assert agent_post(ctx.ws, key, "/logo", %{"logo" => upload(png())}) |> unknown?()
      # A key is nobody at the people's doors.
      assert Phoenix.ConnTest.dispatch(as_agent(key), @endpoint, :get, papi(ctx.ws) <> "/logo/#{v}", nil) |> unknown?()
      # Nor is the logo a chat file for a person: it has its own door.
      assert person_get(ctx.ws, ctx.owner, "/files/#{v}") |> unknown?()
    end
  end

  describe "what is refused" do
    test "every refusal a request reaches, byte for byte; nothing is kept", ctx do
      not_an_image = said(422, "validation_failed", "A logo is a PNG, JPEG or WebP image.")
      too_big = png() <> :binary.copy(<<0>>, 6_000_000)

      driven = [
        {"no file", person_post(ctx.ws, ctx.owner, "/logo", %{}),
         said(422, "validation_failed", "Choose an image to upload.")},
        {"a field that is no file", person_post(ctx.ws, ctx.owner, "/logo", %{"logo" => "logo.png"}),
         said(422, "validation_failed", "Choose an image to upload.")},
        {"two files", person_post(ctx.ws, ctx.owner, "/logo", %{"logo" => [upload(png()), upload(@jpeg)]}),
         said(422, "validation_failed", "A workspace has one logo: send one image.")},
        {"too big", set(ctx.ws, ctx.owner, too_big), said(422, "validation_failed", "A logo is 6 MB at most.")},
        {"an SVG", set(ctx.ws, ctx.owner, @svg), not_an_image},
        {"an SVG called a PNG",
         person_post(ctx.ws, ctx.owner, "/logo", %{"logo" => upload(@svg, "logo.png", "image/png")}), not_an_image},
        {"a GIF", set(ctx.ws, ctx.owner, @gif), not_an_image},
        {"HTML", set(ctx.ws, ctx.owner, "<!doctype html><script>alert(1);</script>"), not_an_image},
        {"an empty file", set(ctx.ws, ctx.owner, ""), not_an_image}
      ]

      for {what, conn, expected} <- driven do
        assert bytes(conn) == expected, what
        assert get_resp_header(conn, "cache-control") == ["private, no-store"], what
      end

      assert logo_rows(ctx.ws) == []
      assert file_rows(ctx.ws) == []
    end

    test "a version that is not the logo now names nothing: another number, words, a path", ctx do
      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()

      for bad <- ["#{v + 1}", "0", "0#{v}", "latest", "#{v}.png", "..%2F#{v}"] do
        assert person_get(ctx.ws, ctx.owner, "/logo/#{bad}") |> unknown?(), bad
      end
    end

    test "uploads are counted as a chat upload is: past the account's minute, 429 before the body is read", ctx do
      results = for _ <- 1..(Aveline.Chat.People.uploads_per_minute() + 1), do: set(ctx.ws, ctx.owner)
      assert List.last(results) |> refused() == {429, "rate_limited"}
      assert get_resp_header(List.last(results), "retry-after") != []
    end

    test "reading and removing have their own minute", ctx do
      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()

      reads =
        for _ <- 1..(Aveline.Workspaces.LogoDoors.reads_per_minute() + 1),
            do: person_get(ctx.ws, ctx.member, "/logo/#{v}")

      assert List.last(reads) |> refused() == {429, "rate_limited"}

      removes = for _ <- 1..(Aveline.Workspaces.LogoDoors.removes_per_minute() + 1), do: remove(ctx.ws, ctx.owner)
      assert List.last(removes) |> refused() == {429, "rate_limited"}
    end
  end

  describe "tenancy" do
    test "workspace A's logo is never served for B, to B's owner or to someone in both", ctx do
      %{"logo" => a} = set(ctx.ws, ctx.owner) |> ok!()
      %{"logo" => b} = set(ctx.other, ctx.other_owner, @jpeg) |> ok!()
      assert a != b

      # B's owner asks B for A's version; and someone who is in both asks
      # each for the other's: as a version that names nothing.
      assert person_get(ctx.other, ctx.other_owner, "/logo/#{a}") |> unknown?()
      member!(ctx.other, ctx.owner, "owner")
      assert person_get(ctx.other, ctx.owner, "/logo/#{a}") |> unknown?()
      assert person_get(ctx.ws, ctx.owner, "/logo/#{b}") |> unknown?()
      assert person_get(ctx.other, ctx.owner, "/logo/#{b}").resp_body == @jpeg
      assert person_get(ctx.ws, ctx.owner, "/logo/#{a}").resp_body == png()

      # Removing B's leaves A's.
      remove(ctx.other, ctx.other_owner) |> ok!()
      assert person_get(ctx.ws, ctx.owner, "/logo/#{a}").resp_body == png()
      assert %{"logo" => ^a} = person_get(ctx.ws, ctx.owner, "/logo") |> ok!()
    end

    test "a row cannot name another workspace's file", ctx do
      %{"logo" => a} = set(ctx.ws, ctx.owner) |> ok!()

      assert_raise Postgrex.Error, ~r/workspace_logos_file_id_fkey/, fn ->
        Repo.query!(
          "INSERT INTO workspace_logos (workspace_id, kind, file_id, actor_role, inserted_at) " <>
            "VALUES ($1::text::uuid, 'set', $2, 'owner', now())",
          [ctx.other.id, a]
        )
      end
    end
  end

  describe "what a page is told" do
    test "the shell, /papi/me and the workspace's overview carry the version, never bytes", ctx do
      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()

      %{"user" => %{"workspaces" => places}} = signed_in(ctx.owner) |> get("/papi/me") |> ok!()
      assert [%{"slug" => slug, "logo" => ^v}] = places
      assert slug == ctx.ws.slug

      # Someone in two workspaces: one with a logo, one without.
      member!(ctx.other, ctx.owner, "member")
      %{"user" => %{"workspaces" => places}} = signed_in(ctx.owner) |> get("/papi/me") |> ok!()
      assert Map.new(places, &{&1["slug"], &1["logo"]}) == %{ctx.ws.slug => v, ctx.other.slug => nil}

      page = signed_in(ctx.owner) |> get("/w/" <> ctx.ws.slug) |> html_response(200)
      assert page =~ ~s(&quot;logo&quot;:#{v})

      %{"workspace" => %{"logo" => ^v}} = person_get(ctx.ws, ctx.member, "/") |> ok!()

      remove(ctx.ws, ctx.owner) |> ok!()
      %{"user" => %{"workspaces" => places}} = signed_in(ctx.member) |> get("/papi/me") |> ok!()
      assert [%{"logo" => nil}] = places
    end

    test "a change tells the workspace's open pages: the lobby's activity, kind logo", ctx do
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.ws.id <> ":lobby")
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.other.id <> ":lobby")

      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()
      topic = "w:" <> ctx.ws.id <> ":lobby"

      assert_receive %Phoenix.Socket.Broadcast{
        topic: ^topic,
        event: "activity",
        payload: %{"kind" => "logo", "logo" => ^v}
      }

      remove(ctx.ws, ctx.owner) |> ok!()

      assert_receive %Phoenix.Socket.Broadcast{
        topic: ^topic,
        event: "activity",
        payload: %{"kind" => "logo", "logo" => nil}
      }

      # A refused set, and a remove of nothing, tell nobody; nor does B hear A.
      set(ctx.ws, ctx.owner, @gif)
      remove(ctx.ws, ctx.owner) |> ok!()
      refute_receive %Phoenix.Socket.Broadcast{}, 50
    end
  end

  describe "in the bucket (FILE_STORE=s3)" do
    setup do
      server = FakeS3.start()
      Application.put_env(:aveline, :files, %Aveline.Files.Setting{store: :s3, bucket: server.bucket})

      on_exit(fn ->
        Application.delete_env(:aveline, :files)
        FakeS3.stop(server)
      end)

      %{server: server}
    end

    test "the logo's bytes are an object its row names; replaced or removed, the object goes", ctx do
      %{"logo" => v1} = set(ctx.ws, ctx.owner) |> ok!()

      assert [[^v1, "s3", key, true]] =
               Repo.query!("SELECT id, store, object_key, bytes IS NULL FROM files WHERE id = $1", [v1]).rows

      assert String.starts_with?(key, "w/#{ctx.ws.id}/")
      assert Map.keys(FakeS3.objects(ctx.server)) == [key]
      assert person_get(ctx.ws, ctx.member, "/logo/#{v1}").resp_body == png()

      %{"logo" => v2} = set(ctx.ws, ctx.owner, @jpeg) |> ok!()
      assert [key2] = Map.keys(FakeS3.objects(ctx.server))
      assert key2 != key
      assert person_get(ctx.ws, ctx.member, "/logo/#{v2}").resp_body == @jpeg

      remove(ctx.ws, ctx.owner) |> ok!()
      assert FakeS3.objects(ctx.server) == %{}
    end

    test "a bucket that does not take the logo refuses it with a sentence and keeps nothing", ctx do
      FakeS3.mode(ctx.server, :fail)

      {conn, _log} = with_log(fn -> set(ctx.ws, ctx.owner) end)

      assert bytes(conn) ==
               {429,
                ~s({"ok":false,"error":{"code":"images_unavailable","message":"The logo could not be stored just now. Try again in a minute.","retry_after_s":60}})}

      assert logo_rows(ctx.ws) == []
      assert file_rows(ctx.ws) == []
    end

    test "the sweep does not take a logo's object for an orphan", ctx do
      %{"logo" => _} = set(ctx.ws, ctx.owner) |> ok!()
      later = DateTime.add(DateTime.utc_now(), 7200, :second)
      assert Aveline.Files.Mover.orphans(ctx.server.bucket, later, true) == {:ok, []}
      assert map_size(FakeS3.objects(ctx.server)) == 1
    end
  end

  describe "the schema" do
    test "a file may be held by no message; the log's kinds and roles are closed sets", ctx do
      assert Repo.query!(
               "SELECT is_nullable FROM information_schema.columns WHERE table_name = 'files' AND column_name = 'message_id'",
               []
             ).rows == [["YES"]]

      insert = fn kind, role, file ->
        Repo.query(
          "INSERT INTO workspace_logos (workspace_id, kind, file_id, actor_role, inserted_at) " <>
            "VALUES ($1::text::uuid, $2, $3, $4, now())",
          [ctx.ws.id, kind, file, role]
        )
      end

      %{"logo" => v} = set(ctx.ws, ctx.owner) |> ok!()

      assert {:error, %Postgrex.Error{postgres: %{constraint: "workspace_logos_kind"}}} =
               insert.("changed", "owner", nil)

      assert {:error, %Postgrex.Error{postgres: %{constraint: "workspace_logos_kind"}}} = insert.("removed", "owner", v)

      assert {:error, %Postgrex.Error{postgres: %{constraint: "workspace_logos_actor_role"}}} =
               insert.("set", "member", nil)
    end

    test "the account gone, the record stays with nobody's name; the workspace gone, its logo goes", ctx do
      second = account("own2")
      member!(ctx.ws, second, "owner")
      %{"logo" => v} = set(ctx.ws, second) |> ok!()
      Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [second.id])

      assert %{"logo" => ^v, "change" => %{"kind" => "set", "by" => nil}} =
               person_get(ctx.ws, ctx.owner, "/logo") |> ok!()

      Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [ctx.ws.id])
      assert Repo.query!("SELECT count(*) FROM workspace_logos", []).rows == [[0]]
      assert Repo.query!("SELECT count(*) FROM files WHERE id = $1", [v]).rows == [[0]]
    end
  end
end
