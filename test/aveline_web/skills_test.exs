defmodule AvelineWeb.SkillsTest do
  @moduledoc """
  A workspace's skills through their doors (docs/api.md, "Skills";
  `Aveline.Skills`): the deployer sends what its checkout holds, people
  read it and may ask for a sync, and nobody else learns anything. Every
  caller at every door (the door matrix tries the strangers again, with
  every other door); every refusal a request reaches, byte for byte, with
  nothing written; the sync's atomicity; the cap on a real request body;
  the request in the deployer's inbox and in nobody else's; what a page
  is told; tenancy; the schema.
  """
  use AvelineWeb.ChatCase, async: false

  alias Aveline.Chat.Store.Broadcasts
  alias Aveline.Skills.{Request, Rules, Store}

  @commit String.duplicate("a", 40)
  @commit2 String.duplicate("b", 40)

  @pdf "---\nname: PDF reader\ndescription: Reads a PDF and says what is in it.\n---\n# PDF\n\nRead it.\n"
  @plain "# Just words\n\nNo frontmatter here.\n"

  setup do
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "skills")
    member!(ws, member, "member")
    # The deployer's key as an owner mints it in the page (so `minted_by` names them).
    %{"key" => key, "agent" => %{"id" => key_id}} = person_post(ws, owner, "/agents/deployer") |> ok!()
    builder = Aveline.Agents.new_key()

    {:ok, %{id: builder_id}} =
      Aveline.Agents.Builders.insert(ws.scope, member.id, member.id, builder, DateTime.utc_now())

    other_owner = account("oth")
    other = workspace(other_owner, "other")
    other_key = deployer(other)

    %{
      owner: owner,
      member: member,
      ws: ws,
      key: key,
      key_id: key_id,
      builder: builder,
      builder_id: builder_id,
      other: other,
      other_owner: other_owner,
      other_key: other_key,
      outsider: account("out")
    }
  end

  defp digest(body), do: :sha256 |> :crypto.hash(body) |> Base.encode16(case: :lower)
  defp full(name, body, files \\ []), do: %{"name" => name, "sha256" => digest(body), "body" => body, "files" => files}
  defp named(name, body), do: %{"name" => name, "sha256" => digest(body)}

  defp sync(ws, key, skills, commit \\ @commit),
    do: agent_post(ws, key, "/skills/sync", %{"commit" => commit, "skills" => skills})

  defp ask(ws, user), do: person_post(ws, user, "/skills/sync-request")
  defp list(ws, user), do: person_get(ws, user, "/skills") |> ok!()
  defp inbox(ws, key, cursor \\ 0), do: agent_get(ws, key, "/inbox?after=#{cursor}&wait=0") |> ok!()

  defp bytes(conn), do: {conn.status, conn.resp_body}
  defp said(status, code, message), do: {status, ~s({"ok":false,"error":{"code":"#{code}","message":"#{message}"}})}
  defp invalid(message), do: said(422, "validation_failed", message)

  defp rows(ws, table),
    do: Repo.query!("SELECT count(*) FROM #{table} WHERE workspace_id = $1::text::uuid", [ws.id]).rows |> hd() |> hd()

  # Everything the workspace holds of skills: what a refused request must leave as it was.
  defp state(ws) do
    %{
      skills:
        Repo.query!(
          "SELECT name, sha256, body, title, description, files, sync_id FROM skills " <>
            "WHERE workspace_id = $1::text::uuid ORDER BY name",
          [ws.id]
        ).rows,
      syncs: Repo.query!("SELECT id FROM skill_syncs WHERE workspace_id = $1::text::uuid ORDER BY id", [ws.id]).rows,
      requests:
        Repo.query!("SELECT id, role FROM skill_sync_requests WHERE workspace_id = $1::text::uuid", [ws.id]).rows
    }
  end

  defp raw_post(conn, path, body, type \\ "application/json") do
    conn |> put_req_header("content-type", type) |> Phoenix.ConnTest.dispatch(@endpoint, :post, path, body)
  end

  defp none_held, do: Aveline.Chat.UploadSlots.held() == {0, %{}}

  describe "the deployer syncs, people read" do
    test "the whole round, with who sent it, at which commit, and when", ctx do
      assert list(ctx.ws, ctx.member) == %{"ok" => true, "skills" => [], "last_sync" => nil, "pending" => nil}

      assert agent_get(ctx.ws, ctx.key, "/skills") |> ok!() == %{
               "ok" => true,
               "skills" => [],
               "last_sync" => nil,
               "pending" => nil,
               "caps" => %{
                 "skills" => 200,
                 "skill_bytes" => 262_144,
                 "files" => 200,
                 "total_files" => 5_000,
                 "path_bytes" => 255,
                 "sync_bytes" => 8_000_000
               }
             }

      files = [%{"path" => "scripts/read.py", "size" => 812}, %{"path" => "REFERENCE.md", "size" => 40}]
      before = System.system_time(:millisecond)

      assert %{"sync" => sync, "added" => ["pdf", "plain"], "changed" => [], "removed" => []} =
               sync(ctx.ws, ctx.key, [full("plain", @plain), full("pdf", @pdf, files)]) |> ok!()

      assert %{
               "id" => sync_id,
               "commit" => @commit,
               "at_ms" => at_ms,
               "added" => 2,
               "changed" => 0,
               "removed" => 0,
               "unchanged" => 0,
               "requested" => nil,
               "by" => by
             } = sync

      assert at_ms >= before

      # Who wrote it (docs/api.md, "Who wrote it"): the agent's key and who minted it.
      assert by == %{
               "kind" => "agent",
               "name" => "Agent",
               "agent_key_id" => ctx.key_id,
               "agent_kind" => "deployer",
               "minted_by" => %{"id" => ctx.owner.id, "name" => ctx.owner.name},
               "for" => nil
             }

      assert %{"skills" => [pdf, plain], "last_sync" => ^sync, "pending" => nil} = list(ctx.ws, ctx.member)

      assert pdf == %{
               "name" => "pdf",
               "description" => "Reads a PDF and says what is in it.",
               "sha256" => digest(@pdf),
               "bytes" => byte_size(@pdf),
               "file_count" => 2,
               "synced" => %{"id" => sync_id, "commit" => @commit, "at_ms" => at_ms}
             }

      assert %{"name" => "plain", "description" => nil, "file_count" => 0} = plain

      # One skill: its text as it arrived (never HTML), where its Markdown starts, its manifest by path.
      assert person_get(ctx.ws, ctx.member, "/skills/pdf") |> ok!() == %{
               "ok" => true,
               "skill" => %{
                 "name" => "pdf",
                 "sha256" => digest(@pdf),
                 "bytes" => byte_size(@pdf),
                 "text" => @pdf,
                 "body_line" => 5,
                 "frontmatter" => %{"name" => "PDF reader", "description" => "Reads a PDF and says what is in it."},
                 "files" => [%{"path" => "REFERENCE.md", "size" => 40}, %{"path" => "scripts/read.py", "size" => 812}],
                 "sync" => sync
               }
             }

      assert %{
               "skill" => %{"text" => @plain, "body_line" => 1, "frontmatter" => %{"name" => nil, "description" => nil}}
             } =
               person_get(ctx.ws, ctx.owner, "/skills/plain") |> ok!()

      # What the deployer compares its checkout with: names, hashes and manifests, no text.
      assert %{"skills" => held, "last_sync" => ^sync} = agent_get(ctx.ws, ctx.key, "/skills") |> ok!()

      assert held == [
               %{
                 "name" => "pdf",
                 "sha256" => digest(@pdf),
                 "files" => [%{"path" => "REFERENCE.md", "size" => 40}, %{"path" => "scripts/read.py", "size" => 812}]
               },
               %{"name" => "plain", "sha256" => digest(@plain), "files" => []}
             ]

      # The workspace's overview counts them.
      assert %{"skills" => 2} = person_get(ctx.ws, ctx.member, "/") |> ok!()
      assert %{"skills" => 0} = person_get(ctx.other, ctx.other_owner, "/") |> ok!()
    end

    test "a second sync: changed, named by hash, removed, added; an unchanged skill keeps the sync that wrote it",
         ctx do
      %{"sync" => %{"id" => first}} =
        sync(ctx.ws, ctx.key, [full("keep", "k"), full("edit", "old"), full("gone", "g"), full("same", "s")]) |> ok!()

      assert %{"sync" => second, "added" => ["fresh"], "changed" => ["edit"], "removed" => ["gone"]} =
               sync(
                 ctx.ws,
                 ctx.key,
                 [named("keep", "k"), full("edit", "new"), full("same", "s"), full("fresh", "f")],
                 @commit2
               )
               |> ok!()

      assert %{"commit" => @commit2, "added" => 1, "changed" => 1, "removed" => 1, "unchanged" => 2} = second

      %{"skills" => skills, "last_sync" => ^second} = list(ctx.ws, ctx.owner)

      assert Enum.map(skills, &{&1["name"], &1["sha256"], &1["synced"]["id"], &1["synced"]["commit"]}) == [
               {"edit", digest("new"), second["id"], @commit2},
               {"fresh", digest("f"), second["id"], @commit2},
               {"keep", digest("k"), first, @commit},
               {"same", digest("s"), first, @commit}
             ]

      assert person_get(ctx.ws, ctx.owner, "/skills/gone") |> unknown?()
      assert %{"skill" => %{"text" => "new"}} = person_get(ctx.ws, ctx.owner, "/skills/edit") |> ok!()
    end

    test "a manifest alone changing is a change; a sync that changes nothing still records itself", ctx do
      sync(ctx.ws, ctx.key, [full("a", "x", [%{"path" => "f", "size" => 1}])]) |> ok!()

      assert %{"changed" => ["a"]} = sync(ctx.ws, ctx.key, [full("a", "x", [%{"path" => "f", "size" => 2}])]) |> ok!()
      %{"last_sync" => %{"id" => before}} = list(ctx.ws, ctx.owner)

      assert %{"sync" => nothing, "added" => [], "changed" => [], "removed" => []} =
               sync(ctx.ws, ctx.key, [named("a", "x")], @commit2) |> ok!()

      assert %{"added" => 0, "changed" => 0, "removed" => 0, "unchanged" => 1, "commit" => @commit2} = nothing
      assert nothing["id"] > before

      # The page's "synced" moves; the skill still names the sync that last wrote it.
      assert %{"last_sync" => ^nothing, "skills" => [%{"synced" => %{"id" => ^before}}]} = list(ctx.ws, ctx.owner)
      assert rows(ctx.ws, "skill_syncs") == 3
    end

    test "naming no skill removes every one", ctx do
      sync(ctx.ws, ctx.key, [full("a", "1"), full("b", "2")]) |> ok!()
      assert %{"removed" => ["a", "b"], "sync" => %{"removed" => 2}} = sync(ctx.ws, ctx.key, []) |> ok!()
      assert %{"skills" => []} = list(ctx.ws, ctx.owner)
    end

    test "an operator's key has nobody who minted it", ctx do
      assert %{"sync" => %{"by" => %{"minted_by" => nil, "agent_kind" => "deployer"}}} =
               sync(ctx.other, ctx.other_key, []) |> ok!()
    end

    test "a skill's words are stored and sent back as they arrived: nothing is rendered, nothing trimmed", ctx do
      body = "\uFEFF---\r\nname: <b>x</b>\r\n---\r\n<script>alert(1)</script>\r\n\r\n  trailing  \n\n"
      sync(ctx.ws, ctx.key, [full("odd", body)]) |> ok!()

      assert %{"skill" => %{"text" => ^body, "sha256" => sha256, "body_line" => 4, "frontmatter" => front}} =
               person_get(ctx.ws, ctx.member, "/skills/odd") |> ok!()

      assert sha256 == digest(body)
      assert front == %{"name" => "<b>x</b>", "description" => nil}
    end
  end

  describe "every caller" do
    setup ctx do
      sync(ctx.ws, ctx.key, [full("pdf", @pdf)]) |> ok!()
      :ok
    end

    test "an owner and a member read and ask", ctx do
      for who <- [ctx.owner, ctx.member] do
        assert %{"skills" => [%{"name" => "pdf"}]} = list(ctx.ws, who)
        assert %{"skill" => %{"name" => "pdf"}} = person_get(ctx.ws, who, "/skills/pdf") |> ok!()
        assert %{"pending" => %{"by" => %{"id" => _}}} = ask(ctx.ws, who) |> ok!()
      end
    end

    test "a stranger, a signed-out browser and another workspace's owner get the unknown answer at every door", ctx do
      base = papi(ctx.ws)

      for {who, conn} <- [
            {"signed out", fn -> guest() end},
            {"an outsider", fn -> signed_in(ctx.outsider) end},
            {"another workspace's owner", fn -> signed_in(ctx.other_owner) end}
          ] do
        assert get(conn.(), base <> "/skills") |> unknown?(), who
        assert get(conn.(), base <> "/skills/pdf") |> unknown?(), who
        assert post(conn.(), base <> "/skills/sync-request", %{}) |> unknown?(), who

        # Forgery protection on and no token: still the door first, never a 403.
        forged = conn.() |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
        assert post(forged, base <> "/skills/sync-request", %{}) |> unknown?(), who
      end

      assert state(ctx.ws).requests == []
    end

    test "an agent's key is nobody at the people's doors", ctx do
      for key <- [ctx.key, ctx.builder] do
        assert as_agent(key) |> get(papi(ctx.ws) <> "/skills") |> unknown?()
        assert as_agent(key) |> get(papi(ctx.ws) <> "/skills/pdf") |> unknown?()
        assert as_agent(key) |> post(papi(ctx.ws) <> "/skills/sync-request", %{}) |> unknown?()
      end
    end

    test "a builder is refused by name at both of the deployer's doors, and changes nothing", ctx do
      was = state(ctx.ws)

      refusal =
        {403,
         ~s({"ok":false,"error":{"code":"deployer_only","message":"Only the deploying agent may do that. ) <>
           ~s(A builder hands its work over \(POST handover\)."}})}

      assert agent_get(ctx.ws, ctx.builder, "/skills") |> bytes() == refusal
      assert sync(ctx.ws, ctx.builder, [full("mine", "x")]) |> bytes() == refusal
      assert sync(ctx.ws, ctx.builder, []) |> bytes() == refusal
      # Before its body is read: whatever it says it is, and however long.
      conn = as_agent(ctx.builder) |> raw_post(api(ctx.ws) <> "/skills/sync", :binary.copy("x", 9_000_000))
      assert bytes(conn) == refusal
      assert none_held()
      assert state(ctx.ws) == was

      # The rule itself says so too (the handlers ask again, past the door's gate).
      builder = %Aveline.Agents.Agent{
        id: ctx.builder_id,
        workspace_id: ctx.ws.id,
        kind: "builder",
        user_id: ctx.member.id,
        minted_by: ctx.member.id,
        name: "x's agent"
      }

      now = DateTime.utc_now()
      assert Aveline.Skills.held_json(ctx.ws.scope, builder) == {:error, :deployer_only}

      assert Aveline.Skills.sync_json(ctx.ws.scope, builder, %{"commit" => @commit, "skills" => []}, now) ==
               {:error, :deployer_only}

      assert state(ctx.ws) == was
    end

    test "no key, another workspace's key, a revoked key and a session get the unknown answer at the deployer's doors",
         ctx do
      was = state(ctx.ws)
      revoked = ctx.key
      # Rotating the deployer's key revokes the one that synced.
      fresh = deployer(ctx.ws)

      for {who, conn} <- [
            {"no key", fn -> guest() end},
            {"another workspace's key", fn -> as_agent(ctx.other_key) end},
            {"a revoked key", fn -> as_agent(revoked) end},
            {"a key that names nothing", fn -> as_agent(Aveline.Agents.new_key()) end},
            {"an owner's session", fn -> signed_in(ctx.owner) end}
          ] do
        assert get(conn.(), api(ctx.ws) <> "/skills") |> unknown?(), who
        assert post(conn.(), api(ctx.ws) <> "/skills/sync", %{"commit" => @commit, "skills" => []}) |> unknown?(), who
      end

      assert state(ctx.ws) == was
      # The new key reads what the old one wrote, and the record still names the old key.
      assert %{"skills" => [%{"name" => "pdf"}], "last_sync" => %{"by" => %{"agent_key_id" => id}}} =
               agent_get(ctx.ws, fresh, "/skills") |> ok!()

      assert id == ctx.key_id
    end

    test "a key rotated while its sync arrived writes nothing: the key is read again at the write", ctx do
      deployer(ctx.ws)
      was = state(ctx.ws)
      {:ok, command} = Rules.parse_sync(%{"commit" => @commit2, "skills" => []})

      assert Store.sync(ctx.ws.scope, ctx.key_id, command, DateTime.utc_now()) == {:error, :not_found}
      # Nor a builder's id, nor another workspace's deployer's, whatever called the store.
      assert Store.sync(ctx.ws.scope, ctx.builder_id, command, DateTime.utc_now()) == {:error, :not_found}
      [[other_id]] = Repo.query!("SELECT id FROM agents WHERE workspace_id = $1::text::uuid", [ctx.other.id]).rows
      assert Store.sync(ctx.ws.scope, other_id, command, DateTime.utc_now()) == {:error, :not_found}
      assert state(ctx.ws) == was
    end

    test "asking is forgery-protected: without the page's token it is refused, with nothing pending", ctx do
      forged =
        signed_in(ctx.member)
        |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
        |> post(papi(ctx.ws) <> "/skills/sync-request", %{})

      assert refused(forged) == {403, "csrf"}
      assert state(ctx.ws).requests == []
    end

    test "a name in the path that is no skill's name, or names none, is the unknown answer", ctx do
      for name <- ["nope", "PDF", "..", "a_b", String.duplicate("a", 65), "pdf%00", "pdf%2F..", "%2e%2e"] do
        assert person_get(ctx.ws, ctx.member, "/skills/#{name}") |> unknown?(), name
      end
    end
  end

  describe "what a sync is refused for" do
    setup ctx do
      sync(ctx.ws, ctx.key, [full("held", "h", [%{"path" => "f", "size" => 1}])]) |> ok!()
      ask(ctx.ws, ctx.member) |> ok!()
      :ok
    end

    test "every refusal a request reaches, byte for byte; nothing is written and the request stays pending", ctx do
      was = state(ctx.ws)
      held = named("held", "h")
      big = String.duplicate("a", 262_145)

      name_rule =
        "a name is lowercase letters, digits and hyphens, starting with a letter or a digit, 64 characters at most."

      for {body, answer} <- [
            {%{"skills" => []}, invalid("A commit is its full id: 40 or 64 lowercase hex characters.")},
            {%{"commit" => "abc1234", "skills" => []},
             invalid("A commit is its full id: 40 or 64 lowercase hex characters.")},
            {%{"commit" => String.duplicate("A", 40), "skills" => []},
             invalid("A commit is its full id: 40 or 64 lowercase hex characters.")},
            {%{"commit" => @commit}, invalid("Send skills: the list of every skill the checkout holds.")},
            {%{"commit" => @commit, "skills" => %{"held" => held}},
             invalid("Send skills: the list of every skill the checkout holds.")},
            {%{"commit" => @commit, "skills" => for(i <- 1..201, do: named("s#{i}", "x"))},
             invalid("A workspace holds 200 skills at most.")},
            {%{"commit" => @commit, "skills" => [held, "held"]},
             invalid("Skill 2: send an object with a name and a sha256.")},
            {%{"commit" => @commit, "skills" => [held, full("Bad_Name", "x")]}, invalid("Skill 2: " <> name_rule)},
            {%{"commit" => @commit, "skills" => [full("../../etc", "x")]}, invalid("Skill 1: " <> name_rule)},
            {%{"commit" => @commit, "skills" => [full(String.duplicate("a", 65), "x")]},
             invalid("Skill 1: " <> name_rule)},
            {%{"commit" => @commit, "skills" => [held, full("new", "x"), named("held", "h")]},
             invalid("held: named twice.")},
            {%{"commit" => @commit, "skills" => [%{"name" => "new", "sha256" => "abc"}]},
             invalid("new: a sha256 is 64 lowercase hex characters.")},
            {%{"commit" => @commit, "skills" => [%{"name" => "new", "sha256" => digest("x"), "body" => 7}]},
             invalid("new: body is SKILL.md's text.")},
            {%{"commit" => @commit, "skills" => [held, full("new", big)]}, invalid("new: SKILL.md is 256 KB at most.")},
            {%{"commit" => @commit, "skills" => [full("new", "a\0b")]},
             invalid("new: SKILL.md holds a NUL character.")},
            {%{"commit" => @commit, "skills" => [%{"name" => "new", "sha256" => digest("x"), "body" => "y"}]},
             invalid("new: sha256 is not the sha256 of the body sent.")},
            {%{"commit" => @commit, "skills" => [%{"name" => "held", "sha256" => digest("h"), "files" => []}]},
             invalid("held: files come with the body: send the skill in full.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", "all")]},
             invalid("new: files is a list of {path, size}.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "a"}])]},
             invalid("new: files is a list of {path, size}.")},
            {%{
               "commit" => @commit,
               "skills" => [full("new", "x", for(i <- 1..201, do: %{"path" => "f#{i}", "size" => 1}))]
             }, invalid("new: 200 files at most.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "a", "size" => -1}])]},
             invalid("new: a file's size is a whole number of bytes.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "a", "size" => 1.5}])]},
             invalid("new: a file's size is a whole number of bytes.")},
            {%{
               "commit" => @commit,
               "skills" => [full("new", "x", [%{"path" => "a", "size" => 1}, %{"path" => "a", "size" => 1}])]
             }, invalid("new: a file is listed twice.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => 1, "size" => 1}])]},
             invalid("new: a file's path is text.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "", "size" => 1}])]},
             invalid("new: a file's path cannot be empty.")},
            {%{
               "commit" => @commit,
               "skills" => [full("new", "x", [%{"path" => String.duplicate("a", 256), "size" => 1}])]
             }, invalid("new: a file's path is 255 bytes at most.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "a\0b", "size" => 1}])]},
             invalid("new: a file's path holds a NUL character.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "..\\up", "size" => 1}])]},
             invalid("new: a file's path uses forward slashes, never a backslash.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "a\nb", "size" => 1}])]},
             invalid("new: a file's path is plain text: no control or invisible characters.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "/etc/passwd", "size" => 1}])]},
             invalid("new: a file's path is relative to the skill's folder: no leading slash.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "a/../../b", "size" => 1}])]},
             invalid("new: a file's path has no empty part, no . and no .. in it.")},
            {%{"commit" => @commit, "skills" => [full("new", "x", [%{"path" => "SKILL.md", "size" => 1}])]},
             invalid("new: SKILL.md is the skill itself: files lists the others.")},
            {%{
               "commit" => @commit,
               "skills" => [named("held", "not what is held"), full("new", "x"), named("ghost", "g")]
             },
             {409,
              ~s({"ok":false,"error":{"code":"skills_stale","message":"The instance does not hold these skills ) <>
                ~s(under the sha256 given: send them in full.","skills":["ghost","held"]}})}}
          ] do
        # Each try from a fresh minute: a key syncs thirty times a minute.
        Aveline.Chat.Limiter.reset()
        assert agent_post(ctx.ws, ctx.key, "/skills/sync", body) |> bytes() == answer, inspect(answer)
        assert state(ctx.ws) == was, inspect(answer)
      end

      assert %{"pending" => %{"role" => "member"}, "skills" => [%{"name" => "held"}]} = list(ctx.ws, ctx.owner)
    end

    test "atomic: one skill the instance does not hold as named refuses the rest of the sync too", ctx do
      was = state(ctx.ws)

      conn =
        sync(ctx.ws, ctx.key, [
          full("first", "1"),
          full("held", "changed"),
          named("zzz-missing", "?"),
          full("last", "2")
        ])

      assert {409, body} = bytes(conn)
      assert Jason.decode!(body)["error"]["skills"] == ["zzz-missing"]

      assert state(ctx.ws) == was
      assert %{"skills" => [%{"name" => "held", "sha256" => sha}]} = list(ctx.ws, ctx.owner)
      assert sha == digest("h")
    end

    test "a body under another content type, or under none, is no request: 400, never a crash", ctx do
      ok!(sync(ctx.ws, ctx.key, [full("held", "h")]))
      was = state(ctx.ws)
      path = api(ctx.ws) <> "/skills/sync"
      not_a_request = {400, ~s({"ok":false,"error":{"code":"bad_request","message":"That is not a request."}})}
      a_sync = ~s({"commit":"#{@commit2}","skills":[]})

      for type <- ["text/plain", "application/octet-stream", "text/json", "application/xml", "nonsense", "*/*"],
          body <- [a_sync, "", "words"] do
        assert as_agent(ctx.key) |> raw_post(path, body, type) |> bytes() == not_a_request, inspect({type, body})
      end

      # No content type at all: the body is not read as JSON, so it is no request.
      bare = fn body ->
        as_agent(ctx.key)
        |> Plug.Adapters.Test.Conn.conn(:post, path, body)
        |> delete_req_header("content-type")
        |> @endpoint.call(@endpoint.init([]))
      end

      assert bare.(a_sync) |> bytes() == not_a_request
      assert bare.("") |> bytes() == not_a_request

      # A JSON type by another name is JSON, as at every door.
      assert %{"sync" => %{"unchanged" => 1}} =
               as_agent(ctx.key)
               |> raw_post(
                 path,
                 Jason.encode!(%{"commit" => @commit2, "skills" => [named("held", "h")]}),
                 "application/vnd.x+json"
               )
               |> ok!()

      # The door still comes first: a builder is told so whatever it sent, a stranger learns nothing.
      assert as_agent(ctx.builder) |> raw_post(path, a_sync, "text/plain") |> refused() == {403, "deployer_only"}
      assert as_agent("avk_" <> String.duplicate("0", 40)) |> raw_post(path, a_sync, "text/plain") |> unknown?()

      assert state(ctx.ws).skills == was.skills
      assert none_held()
    end

    test "5,000 files in all a workspace's manifests: one more refuses the whole sync, nothing written", ctx do
      files = fn tag, n -> for i <- 1..n, do: %{"path" => "#{tag}/f#{i}", "size" => i} end
      first = for s <- 1..25, do: full("s-#{s}", "b#{s}", files.("d", 200))
      assert %{"sync" => %{"added" => 25}} = sync(ctx.ws, ctx.key, first) |> ok!()
      was = state(ctx.ws)
      as_held = for s <- 1..25, do: named("s-#{s}", "b#{s}")
      too_many = invalid("A workspace's skills list 5,000 files at most in all.")

      # What is held counts, though none of it was sent this time.
      assert sync(ctx.ws, ctx.key, as_held ++ [full("more", "m", files.("d", 1))], @commit2) |> bytes() == too_many
      assert state(ctx.ws) == was

      # A skill with no files fits; so does one that takes a removed skill's place.
      assert %{"sync" => %{"added" => 1, "unchanged" => 25}} =
               sync(ctx.ws, ctx.key, as_held ++ [full("none", "n")], @commit2) |> ok!()

      assert %{"sync" => %{"added" => 1, "removed" => 2, "unchanged" => 24}} =
               sync(ctx.ws, ctx.key, tl(as_held) ++ [full("swap", "w", files.("e", 200))], @commit2) |> ok!()

      # The deployer still reads every manifest, and the cap, in one call.
      assert %{"skills" => held, "caps" => %{"total_files" => 5_000}} = agent_get(ctx.ws, ctx.key, "/skills") |> ok!()
      assert held |> Enum.map(&length(&1["files"])) |> Enum.sum() == 5_000
    end

    test "paths a reader could not tell apart are refused, with nothing written", ctx do
      ok!(sync(ctx.ws, ctx.key, [full("held", "h")]))
      was = state(ctx.ws)
      one = fn path -> [full("new", "x", [%{"path" => path, "size" => 1}])] end
      unseen = invalid("new: a file's path is plain text: no control or invisible characters.")
      spaces = invalid("new: a file's path has no part that starts or ends with a space.")
      itself = invalid("new: SKILL.md is the skill itself: files lists the others.")

      for path <- [
            "a\u061Cb.md",
            "a\u200Bb.md",
            "a\u200Cb.md",
            "a\u200Db.md",
            "a\u2060b.md",
            "\uFEFFa.md",
            "a\u00ADb.md",
            "a" <> <<0xE0001::utf8>> <> ".md",
            "a" <> <<0xE007F::utf8>> <> ".md"
          ] do
        assert sync(ctx.ws, ctx.key, one.(path)) |> bytes() == unseen, inspect(path)
      end

      for path <- ["a.md ", " a.md", "dir /a.md", "dir/ a.md"],
          do: assert(sync(ctx.ws, ctx.key, one.(path)) |> bytes() == spaces, inspect(path))

      for path <- ["skill.md", "Skill.md", "SKILL.MD"],
          do: assert(sync(ctx.ws, ctx.key, one.(path)) |> bytes() == itself, inspect(path))

      both = [%{"path" => "caf\u00E9.md", "size" => 1}, %{"path" => "cafe\u0301.md", "size" => 1}]
      assert sync(ctx.ws, ctx.key, [full("new", "x", both)]) |> bytes() == invalid("new: a file is listed twice.")
      assert state(ctx.ws) == was

      # A path is stored as it was sent, whichever spelling that was.
      assert %{"sync" => %{"added" => 1}} =
               sync(ctx.ws, ctx.key, [named("held", "h"), full("new", "x", [hd(tl(both))])]) |> ok!()

      assert %{"skill" => %{"files" => [%{"path" => "cafe\u0301.md", "size" => 1}]}} =
               person_get(ctx.ws, ctx.member, "/skills/new") |> ok!()
    end

    test "a refusal tells no open page and wakes no agent", ctx do
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.ws.id <> ":lobby")
      Broadcasts.subscribe_inbox(ctx.ws.scope)
      assert {409, _} = sync(ctx.ws, ctx.key, [named("ghost", "g")]) |> bytes()
      assert {422, _} = sync(ctx.ws, ctx.key, [full("Bad", "x")]) |> bytes()
      # Nothing is told.
      refute_receive %Phoenix.Socket.Broadcast{}, 50
      refute_receive :aveline_inbox, 10
      Broadcasts.unsubscribe_inbox(ctx.ws.scope)
    end

    test "a body that is not JSON, or not JSON's UTF-8, is no request; a form is not taken", ctx do
      was = state(ctx.ws)
      path = api(ctx.ws) <> "/skills/sync"
      not_a_request = {400, ~s({"ok":false,"error":{"code":"bad_request","message":"That is not a request."}})}

      latin1 =
        ~s({"commit":"#{@commit}","skills":[{"name":"a","sha256":"#{digest("x")}","body":"caf) <> <<0xE9>> <> ~s("}]})

      assert as_agent(ctx.key) |> raw_post(path, latin1) |> bytes() == not_a_request
      assert as_agent(ctx.key) |> raw_post(path, "{not json") |> bytes() == not_a_request

      form = as_agent(ctx.key) |> raw_post(path, "commit=#{@commit}", "application/x-www-form-urlencoded")
      assert bytes(form) == {415, ~s({"ok":false,"error":{"code":"unsupported_media_type","message":"Send JSON."}})}

      # JSON that is no object is no request either: an array, a string, a number, null, no bytes at all.
      for body <- ["[]", ~s([{"commit":"#{@commit}","skills":[]}]), ~s("commit"), "7", "null", "true", ""] do
        assert as_agent(ctx.key) |> raw_post(path, body) |> bytes() == not_a_request, inspect(body)
      end

      # An object that only looks like Plug's wrapping of one is still judged as the object it is.
      assert as_agent(ctx.key) |> raw_post(path, ~s({"_json":{"commit":"#{@commit}","skills":[]}})) |> bytes() ==
               invalid("A commit is its full id: 40 or 64 lowercase hex characters.")

      assert none_held()
      assert state(ctx.ws) == was
    end

    test "thirty syncs a minute a key: past it, told to slow down, and nothing is written", ctx do
      for _ <- 1..29, do: sync(ctx.ws, ctx.key, [named("held", "h")]) |> ok!()
      was = state(ctx.ws)
      conn = sync(ctx.ws, ctx.key, [])
      assert {429, body} = bytes(conn)

      assert %{"error" => %{"code" => "rate_limited", "message" => "That's a lot at once. Try again in a minute."}} =
               Jason.decode!(body)

      assert state(ctx.ws) == was
    end
  end

  describe "the cap on a sync's body" do
    test "a real JSON body under it lands; one past it is refused unread, and nothing is kept", ctx do
      path = api(ctx.ws) <> "/skills/sync"
      assert Rules.max_sync_bytes() == 8_000_000

      # Thirty skills of 250 KB each: 7.5 MB of JSON, read by the router's own parser.
      skills = for i <- 1..30, do: full("big-#{i}", String.duplicate("#{rem(i, 10)}", 250_000))
      body = Jason.encode!(%{"commit" => @commit, "skills" => skills})
      assert byte_size(body) > 7_500_000 and byte_size(body) < 8_000_000

      assert %{"sync" => %{"added" => 30}} = as_agent(ctx.key) |> raw_post(path, body) |> ok!()
      assert none_held()
      was = state(ctx.ws)

      more = for i <- 1..2, do: full("more-#{i}", String.duplicate("z", 255_000))
      over = Jason.encode!(%{"commit" => @commit2, "skills" => skills ++ more})
      assert byte_size(over) > 8_000_000

      refusal = said(422, "sync_too_big", "A sync is 8 MB at most: send fewer changed skills at once.")
      assert as_agent(ctx.key) |> raw_post(path, over) |> bytes() == refusal

      # Whatever the body is: the length alone refuses it, before anything decodes it.
      assert as_agent(ctx.key) |> raw_post(path, :binary.copy("x", 8_000_001)) |> bytes() == refusal
      assert as_agent(ctx.key) |> raw_post(path, :binary.copy("x", 30_000_000)) |> bytes() == refusal

      assert none_held()
      assert state(ctx.ws) == was
    end

    test "a SKILL.md at its cap is taken whatever its characters: every byte one JSON must escape", ctx do
      path = api(ctx.ws) <> "/skills/sync"
      cap = Rules.max_skill_bytes()

      post = fn skills, commit ->
        as_agent(ctx.key) |> raw_post(path, Jason.encode!(%{"commit" => commit, "skills" => skills}))
      end

      # 262,144 newlines, quotes, backslashes, control characters (six bytes each on the wire), and a mix.
      worst = [
        {"newlines", String.duplicate("\n", cap)},
        {"quotes", String.duplicate("\"", cap)},
        {"backslashes", String.duplicate("\\", cap)},
        {"controls", String.duplicate(<<1>>, cap)},
        {"mixed", String.duplicate("a\n", div(cap, 2))}
      ]

      for {name, text} <- worst do
        assert byte_size(text) == cap
        assert %{"sync" => %{"added" => 1}} = post.([full(name, text)], @commit) |> ok!(), name

        assert %{"skill" => %{"text" => ^text, "bytes" => ^cap}} =
                 person_get(ctx.ws, ctx.member, "/skills/#{name}") |> ok!()
      end

      # As many of them as one body holds: fifteen of two bytes a byte, five of six.
      newlines = for i <- 1..15, do: full("n-#{i}", String.duplicate("\n", cap - i))
      body = Jason.encode!(%{"commit" => @commit2, "skills" => newlines})
      assert byte_size(body) > 7_800_000 and byte_size(body) < 8_000_000
      assert %{"sync" => %{"added" => 15, "removed" => 1}} = post.(newlines, @commit2) |> ok!()

      controls = for i <- 1..5, do: full("c-#{i}", String.duplicate(<<1>>, cap - i))
      body = Jason.encode!(%{"commit" => @commit, "skills" => controls})
      assert byte_size(body) > 7_800_000 and byte_size(body) < 8_000_000
      assert %{"sync" => %{"added" => 5, "removed" => 15}} = post.(controls, @commit) |> ok!()

      mixed = for i <- 1..20, do: full("m-#{i}", String.duplicate("a\n", div(cap, 2) - i))
      assert %{"sync" => %{"added" => 20, "removed" => 5}} = post.(mixed, @commit2) |> ok!()
      assert none_held()
    end

    test "JSON within the length and built to be dense is refused by its memory, with nothing kept", ctx do
      ok!(sync(ctx.ws, ctx.key, [full("held", "h")]))
      was = state(ctx.ws)
      path = api(ctx.ws) <> "/skills/sync"
      dense = ~s({"commit":"#{@commit2}","skills":[) <> String.duplicate("[],", 2_600_000) <> "[]]}"
      assert byte_size(dense) < 8_000_000

      assert as_agent(ctx.key) |> raw_post(path, dense) |> bytes() ==
               said(
                 422,
                 "sync_too_big",
                 "A sync's JSON takes more memory to read than the server allows: send fewer changed skills at once."
               )

      assert state(ctx.ws) == was
      assert none_held()
    end

    test "a sync holds an upload slot while it is read: two at once a key, and the third is told to wait", ctx do
      holder = "agent:" <> Integer.to_string(ctx.key_id)
      {:ok, one} = Aveline.Chat.UploadSlots.acquire(holder)
      {:ok, two} = Aveline.Chat.UploadSlots.acquire(holder)

      conn = sync(ctx.ws, ctx.key, [])
      assert refused(conn) == {429, "upload_busy"}
      assert get_resp_header(conn, "retry-after") == ["2"]
      assert state(ctx.ws).syncs == []

      # Reading what is held takes no slot.
      agent_get(ctx.ws, ctx.key, "/skills") |> ok!()

      Aveline.Chat.UploadSlots.release(one)
      Aveline.Chat.UploadSlots.release(two)
      assert Aveline.Chat.UploadSlots.held() == {0, %{}}
      sync(ctx.ws, ctx.key, []) |> ok!()
      assert none_held()
    end
  end

  describe "asking for a sync" do
    test "a member asks: the answer says a request is pending, and the list says who asked, in what role, when", ctx do
      before = System.system_time(:millisecond)
      assert %{"pending" => pending, "asked" => true} = ask(ctx.ws, ctx.member) |> ok!()

      assert %{"by" => by, "role" => "member", "at_ms" => at_ms} = pending
      assert by == %{"id" => ctx.member.id, "name" => ctx.member.name}
      assert at_ms >= before

      assert %{"pending" => ^pending} = list(ctx.ws, ctx.owner)
      assert %{"pending" => ^pending} = agent_get(ctx.ws, ctx.key, "/skills") |> ok!()
    end

    test "it reaches the deployer's inbox as one line of its own kind, in no thread, with nothing to run", ctx do
      thread = person_thread(ctx.ws, ctx.owner, "Before")
      %{"cursor" => cursor} = inbox(ctx.ws, ctx.key)
      messages = rows(ctx.ws, "messages")

      %{"pending" => %{"at_ms" => at_ms}} = ask(ctx.ws, ctx.member) |> ok!()

      assert %{"messages" => [line], "cursor" => next} = inbox(ctx.ws, ctx.key, cursor)

      assert line == %{
               "id" => next,
               "thread_id" => nil,
               "thread_title" => "",
               "kind" => "skills_sync",
               "author" => "user",
               "author_id" => ctx.member.id,
               "name" => ctx.member.name,
               "role" => "member",
               "text" => "",
               "replies" => [],
               "file_ids" => [],
               "approval" => nil,
               "at_ms" => at_ms,
               "ref" => nil,
               "agent" => nil
             }

      assert next > cursor

      # Once heard, never again: the cursor is past it.
      assert %{"messages" => [], "cursor" => ^next} = inbox(ctx.ws, ctx.key, next)

      # It takes its place among the messages: a later message comes after it.
      person_post(ctx.ws, ctx.owner, "/threads/#{thread}/messages", %{"text" => "After"}) |> ok!()
      assert %{"messages" => [first, second]} = inbox(ctx.ws, ctx.key, cursor)
      assert {first["kind"], second["kind"], second["text"]} == {"skills_sync", "text", "After"}
      assert first["id"] < second["id"]

      # It wrote no message, and it rings nobody's bell.
      assert rows(ctx.ws, "messages") == messages + 1
      assert %{"unread" => 0} = person_get(ctx.ws, ctx.owner, "/bell") |> ok!()
      assert %{"threads" => [%{"id" => ^thread}]} = person_get(ctx.ws, ctx.owner, "/") |> ok!()
    end

    test "an owner's request says owner: the role is the one held at that moment", ctx do
      ask(ctx.ws, ctx.owner) |> ok!()

      assert %{"messages" => [%{"kind" => "skills_sync", "role" => "owner", "author_id" => id}]} =
               inbox(ctx.ws, ctx.key)

      assert id == ctx.owner.id

      # A later promotion does not rewrite who asked, or as what.
      sync(ctx.ws, ctx.key, []) |> ok!()
      ask(ctx.ws, ctx.member) |> ok!()
      member!(ctx.ws, ctx.member, "owner")
      assert %{"pending" => %{"role" => "member"}} = list(ctx.ws, ctx.owner)
      assert %{"messages" => [%{"kind" => "skills_sync", "role" => "member"}]} = inbox(ctx.ws, ctx.key)
    end

    test "a builder never hears it, nor does another workspace's deployer; the long poll's wake-up is this workspace's",
         ctx do
      Broadcasts.subscribe_inbox(ctx.ws.scope)
      ask(ctx.ws, ctx.member) |> ok!()
      assert_receive :aveline_inbox
      Broadcasts.unsubscribe_inbox(ctx.ws.scope)

      assert %{"messages" => []} = inbox(ctx.ws, ctx.builder)
      assert %{"messages" => []} = inbox(ctx.other, ctx.other_key)
      assert %{"messages" => [%{"kind" => "skills_sync"}]} = inbox(ctx.ws, ctx.key)

      # Another workspace's request wakes nobody here and is nobody's line here.
      Broadcasts.subscribe_inbox(ctx.ws.scope)
      ask(ctx.other, ctx.other_owner) |> ok!()
      # Another workspace's wake-up never arrives here.
      refute_receive :aveline_inbox, 50
      Broadcasts.unsubscribe_inbox(ctx.ws.scope)
      assert %{"messages" => [%{"author_id" => asker}]} = inbox(ctx.ws, ctx.key)
      assert asker == ctx.member.id
      assert %{"messages" => [%{"author_id" => other_asker}]} = inbox(ctx.other, ctx.other_key)
      assert other_asker == ctx.other_owner.id
    end

    test "a request whose id the cursor had passed is still heard, once, and the cursor never goes back", ctx do
      thread = person_thread(ctx.ws, ctx.owner, "T")
      %{"cursor" => start} = inbox(ctx.ws, ctx.key)

      # The ask's transaction draws its id (the INSERT's default) and has not committed yet ...
      [[drawn]] = Repo.query!("SELECT nextval('messages_id_seq')").rows
      # ... a message is committed meanwhile, with a later id, and the deployer reads it ...
      person_post(ctx.ws, ctx.owner, "/threads/#{thread}/messages", %{"text" => "meanwhile"}) |> ok!()
      assert %{"messages" => [%{"id" => message}], "cursor" => cursor} = inbox(ctx.ws, ctx.key, start)
      assert message > drawn and cursor == message

      # ... and now the ask commits, with the id it drew: behind the deployer's cursor.
      Repo.query!(
        "INSERT INTO skill_sync_requests (id, workspace_id, user_id, role, inserted_at) " <>
          "VALUES ($1, $2::text::uuid, $3::text::uuid, 'member', $4)",
        [drawn, ctx.ws.id, ctx.member.id, DateTime.utc_now()]
      )

      heard_at = fn ->
        Repo.query!("SELECT heard_at FROM skill_sync_requests WHERE workspace_id = $1::text::uuid", [ctx.ws.id]).rows
      end

      # Nobody else's read hears it or marks it: a builder's, another workspace's deployer's.
      assert %{"messages" => []} = inbox(ctx.ws, ctx.builder, cursor)
      assert %{"messages" => []} = inbox(ctx.other, ctx.other_key, cursor)
      assert heard_at.() == [[nil]]

      # The deployer's next read returns it, whatever its cursor; the cursor it is answered stays where it was.
      assert %{"messages" => [%{"kind" => "skills_sync", "id" => ^drawn, "author_id" => asker}], "cursor" => ^cursor} =
               inbox(ctx.ws, ctx.key, cursor)

      assert asker == ctx.member.id
      assert [[%NaiveDateTime{}]] = heard_at.()

      # Once: the same cursor asked again is answered nothing (a waiting read would not spin on it) ...
      assert %{"messages" => [], "cursor" => ^cursor} = inbox(ctx.ws, ctx.key, cursor)
      waited = agent_get(ctx.ws, ctx.key, "/inbox?after=#{cursor}&wait=1") |> ok!()
      assert %{"messages" => [], "cursor" => ^cursor} = waited
      # ... while a reader that starts over from an earlier cursor meets it at its place, as it would a message.
      assert %{"messages" => [%{"id" => ^drawn}, %{"id" => ^message}], "cursor" => ^cursor} =
               inbox(ctx.ws, ctx.key, start)

      # It is the pending request all along, and the next sync answers it.
      assert %{"pending" => %{"by" => %{"id" => ^asker}}, "asked" => false} = ask(ctx.ws, ctx.owner) |> ok!()
      assert %{"sync" => %{"requested" => %{"by" => %{"id" => ^asker}}}} = sync(ctx.ws, ctx.key, []) |> ok!()
      assert %{"messages" => []} = inbox(ctx.ws, ctx.key, cursor)
    end

    test "a passed request and newer messages come in one read, the request first; a waiting read gets it", ctx do
      thread = person_thread(ctx.ws, ctx.owner, "T")
      [[drawn]] = Repo.query!("SELECT nextval('messages_id_seq')").rows
      person_post(ctx.ws, ctx.owner, "/threads/#{thread}/messages", %{"text" => "one"}) |> ok!()
      %{"cursor" => cursor} = inbox(ctx.ws, ctx.key)
      assert cursor > drawn

      waiting = Task.async(fn -> agent_get(ctx.ws, ctx.key, "/inbox?after=#{cursor}&wait=20") |> ok!() end)
      # The reader is waiting (it found nothing) before the request lands.
      Process.sleep(200)

      Repo.query!(
        "INSERT INTO skill_sync_requests (id, workspace_id, user_id, role, inserted_at) " <>
          "VALUES ($1, $2::text::uuid, $3::text::uuid, 'owner', $4)",
        [drawn, ctx.ws.id, ctx.owner.id, DateTime.utc_now()]
      )

      Broadcasts.announce(ctx.ws.scope, :inbox)

      assert %{"messages" => [%{"kind" => "skills_sync", "id" => ^drawn}], "cursor" => ^cursor} =
               Task.await(waiting, 10_000)

      # A request made anew is unheard again, and comes with what is newer, in the order of the ids.
      Repo.query!("UPDATE skill_sync_requests SET heard_at = NULL WHERE workspace_id = $1::text::uuid", [ctx.ws.id])
      person_post(ctx.ws, ctx.owner, "/threads/#{thread}/messages", %{"text" => "two"}) |> ok!()

      assert %{
               "messages" => [%{"id" => ^drawn, "kind" => "skills_sync"}, %{"id" => newer, "text" => "two"}],
               "cursor" => after_two
             } =
               inbox(ctx.ws, ctx.key, cursor)

      assert newer > cursor and after_two == newer
      assert %{"messages" => []} = inbox(ctx.ws, ctx.key, newer)
    end

    test "a waiting deployer is answered at once with the line", ctx do
      %{"cursor" => cursor} = inbox(ctx.ws, ctx.key)

      task =
        Task.async(fn -> agent_get(ctx.ws, ctx.key, "/inbox?after=#{cursor}&wait=20") |> ok!() end)

      ask(ctx.ws, ctx.member) |> ok!()
      assert %{"messages" => [%{"kind" => "skills_sync"}]} = Task.await(task, 10_000)
    end

    test "idempotent while one is pending: the same request, one line, nobody told twice", ctx do
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.ws.id <> ":lobby")
      assert %{"pending" => first, "asked" => true} = ask(ctx.ws, ctx.member) |> ok!()

      assert_receive %Phoenix.Socket.Broadcast{
        event: "activity",
        payload: %{"kind" => "skills", "event" => "requested"}
      }

      assert %{"pending" => ^first, "asked" => false} = ask(ctx.ws, ctx.member) |> ok!()
      # Another member asking joins the same request: it still names who asked first.
      assert %{"pending" => ^first, "asked" => false} = ask(ctx.ws, ctx.owner) |> ok!()
      # A repeated ask tells no page.
      refute_receive %Phoenix.Socket.Broadcast{}, 50

      assert %{"messages" => [%{"kind" => "skills_sync", "author_id" => id}]} = inbox(ctx.ws, ctx.key)
      assert id == ctx.member.id
      assert rows(ctx.ws, "skill_sync_requests") == 1
    end

    test "the next sync clears it and records whom it answered; then one may ask again", ctx do
      %{"pending" => asked} = ask(ctx.ws, ctx.member) |> ok!()
      %{"cursor" => heard} = inbox(ctx.ws, ctx.key)

      assert %{"sync" => %{"requested" => ^asked, "added" => 0, "unchanged" => 0}} = sync(ctx.ws, ctx.key, []) |> ok!()
      assert %{"pending" => nil, "last_sync" => %{"requested" => ^asked}} = list(ctx.ws, ctx.member)
      assert rows(ctx.ws, "skill_sync_requests") == 0
      # A deployer that had not read its inbox yet is not told of a request already answered.
      assert %{"messages" => []} = inbox(ctx.ws, ctx.key)

      # A sync nobody asked for answers nobody.
      assert %{"sync" => %{"requested" => nil}} = sync(ctx.ws, ctx.key, []) |> ok!()

      assert %{"asked" => true, "pending" => %{"by" => %{"id" => id}}} = ask(ctx.ws, ctx.owner) |> ok!()
      assert id == ctx.owner.id
      assert %{"messages" => [%{"kind" => "skills_sync", "id" => again}]} = inbox(ctx.ws, ctx.key, heard)
      assert again > heard
    end

    test "a request ten minutes old is made anew when someone asks: the deployer hears it again", ctx do
      now = DateTime.utc_now()
      early = DateTime.add(now, -601, :second)
      member = %Aveline.Chat.Member{user_id: ctx.member.id, role: :member}
      owner = %Aveline.Chat.Member{user_id: ctx.owner.id, role: :owner}

      assert {:ok, _} = Aveline.Skills.ask_json(ctx.ws.scope, member, early)
      assert %{"messages" => [%{"id" => first, "author_id" => asker}], "cursor" => cursor} = inbox(ctx.ws, ctx.key)
      assert asker == ctx.member.id

      # Nine minutes on, it is the same request.
      assert {:ok, %Request{id: ^first}, false} =
               Store.ask(ctx.ws.scope, ctx.owner.id, DateTime.add(early, 540, :second))

      assert %{"messages" => []} = inbox(ctx.ws, ctx.key, cursor)

      assert {:ok, json} = Aveline.Skills.ask_json(ctx.ws.scope, owner, now)
      assert %{"asked" => true, "pending" => %{"role" => "owner", "by" => %{"id" => by}}} = Jason.decode!(json)
      assert by == ctx.owner.id

      assert %{"messages" => [%{"id" => second, "kind" => "skills_sync", "role" => "owner"}]} =
               inbox(ctx.ws, ctx.key, cursor)

      assert second > first
      assert rows(ctx.ws, "skill_sync_requests") == 1
    end

    test "ten asks a minute an account: past it, told to slow down", ctx do
      for _ <- 1..10, do: ask(ctx.ws, ctx.member) |> ok!()
      conn = ask(ctx.ws, ctx.member)

      assert {429, body} = bytes(conn)

      assert %{"error" => %{"code" => "rate_limited", "message" => "That's a lot at once. Try again in a minute."}} =
               Jason.decode!(body)

      # Another account's minute is its own.
      ask(ctx.ws, ctx.owner) |> ok!()
    end

    test "whoever holds no role at the write asks nothing, whatever the door saw", ctx do
      stale = %Aveline.Chat.Member{user_id: ctx.member.id, role: :member}
      unmember!(ctx.ws, ctx.member)

      assert Aveline.Skills.ask_json(ctx.ws.scope, stale, DateTime.utc_now()) == {:error, :not_found}
      assert Aveline.Skills.Refusal.render(:not_found) == {:not_found, "Not found"}

      for who <- [ctx.outsider, ctx.other_owner] do
        assert Store.ask(ctx.ws.scope, who.id, DateTime.utc_now()) == {:error, :not_found}
      end

      assert state(ctx.ws).requests == []
      assert %{"messages" => []} = inbox(ctx.ws, ctx.key)
    end
  end

  describe "what a page is told" do
    test "a sync and a request are the lobby's activity, kind skills; another workspace hears nothing", ctx do
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.ws.id <> ":lobby")
      AvelineWeb.Endpoint.subscribe("w:" <> ctx.other.id <> ":lobby")
      topic = "w:" <> ctx.ws.id <> ":lobby"

      ask(ctx.ws, ctx.member) |> ok!()

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "activity", payload: requested}
      assert requested == %{"kind" => "skills", "event" => "requested"}

      sync(ctx.ws, ctx.key, [full("pdf", @pdf)]) |> ok!()

      assert_receive %Phoenix.Socket.Broadcast{topic: ^topic, event: "activity", payload: synced}
      # No skill's words travel on the socket: the page reads the list again.
      assert synced == %{"kind" => "skills", "event" => "synced"}

      # B's lobby hears nothing of A's.
      refute_receive %Phoenix.Socket.Broadcast{}, 50
    end
  end

  describe "tenancy" do
    test "the same name in two workspaces is two skills; neither sees, changes or removes the other's", ctx do
      sync(ctx.ws, ctx.key, [full("pdf", "A's words"), full("only-a", "a")]) |> ok!()
      sync(ctx.other, ctx.other_key, [full("pdf", "B's words"), full("only-b", "b")], @commit2) |> ok!()

      both = member!(ctx.other, account("both"), "member")
      member!(ctx.ws, both, "member")

      assert %{"skill" => %{"text" => "A's words"}} = person_get(ctx.ws, both, "/skills/pdf") |> ok!()
      assert %{"skill" => %{"text" => "B's words"}} = person_get(ctx.other, both, "/skills/pdf") |> ok!()

      assert Enum.map(list(ctx.ws, ctx.owner)["skills"], & &1["name"]) == ["only-a", "pdf"]
      assert Enum.map(list(ctx.other, ctx.other_owner)["skills"], & &1["name"]) == ["only-b", "pdf"]
      assert %{"last_sync" => %{"commit" => @commit}} = list(ctx.ws, ctx.owner)
      assert %{"last_sync" => %{"commit" => @commit2}} = list(ctx.other, ctx.other_owner)

      # A's skill by its name through B, to B's owner and to someone in both: nothing there.
      assert person_get(ctx.other, ctx.other_owner, "/skills/only-a") |> unknown?()
      assert person_get(ctx.other, both, "/skills/only-a") |> unknown?()
      assert person_get(ctx.ws, ctx.owner, "/skills/only-b") |> unknown?()

      # A's deployer reads A's alone, and cannot name B's skill by its hash.
      assert %{"skills" => held} = agent_get(ctx.ws, ctx.key, "/skills") |> ok!()
      assert Enum.map(held, &{&1["name"], &1["sha256"]}) == [{"only-a", digest("a")}, {"pdf", digest("A's words")}]

      assert {409, stale} = sync(ctx.ws, ctx.key, [named("pdf", "B's words"), named("only-b", "b")]) |> bytes()
      assert Jason.decode!(stale)["error"]["skills"] == ["only-b", "pdf"]

      # A removing every skill of its own leaves B's whole; a request in A is not pending in B.
      ask(ctx.ws, ctx.owner) |> ok!()
      sync(ctx.ws, ctx.key, []) |> ok!()
      ask(ctx.ws, ctx.owner) |> ok!()
      assert Enum.map(list(ctx.other, ctx.other_owner)["skills"], & &1["name"]) == ["only-b", "pdf"]
      assert %{"pending" => nil, "last_sync" => %{"requested" => nil}} = list(ctx.other, ctx.other_owner)
      assert %{"skill" => %{"text" => "B's words"}} = person_get(ctx.other, ctx.other_owner, "/skills/pdf") |> ok!()
    end

    test "the store reads and counts by its scope alone", ctx do
      sync(ctx.ws, ctx.key, [full("a", "1")]) |> ok!()
      assert Store.count(ctx.ws.scope) == 1
      assert Store.count(ctx.other.scope) == 0
      assert Store.held(ctx.other.scope) == %{}
      assert Store.get(ctx.other.scope, "a") == nil
      assert Store.last_sync(ctx.other.scope) == nil
      assert Store.list(ctx.other.scope) == []
    end
  end

  describe "two syncs at once" do
    test "they take turns: both are recorded, and the skills are what the later one named", ctx do
      sync(ctx.ws, ctx.key, [full("base", "0")]) |> ok!()

      answers =
        Aveline.Concurrently.run([
          fn -> sync(ctx.ws, ctx.key, [named("base", "0"), full("one", "1")]) |> ok!() end,
          fn -> sync(ctx.ws, ctx.key, [named("base", "0"), full("two", "2")], @commit2) |> ok!() end
        ])

      ids = Enum.map(answers, & &1["sync"]["id"])
      assert length(Enum.uniq(ids)) == 2
      last = Enum.max_by(answers, & &1["sync"]["id"])
      first = Enum.min_by(answers, & &1["sync"]["id"])

      # The earlier added its skill to the base; the later, judged against that, removed it and added its own.
      assert {first["added"], first["removed"]} in [{["one"], []}, {["two"], []}]
      assert last["removed"] == first["added"]

      %{"skills" => skills, "last_sync" => %{"id" => newest}} = list(ctx.ws, ctx.owner)
      assert newest == last["sync"]["id"]
      assert Enum.map(skills, & &1["name"]) == Enum.sort(["base" | last["added"]])
      assert rows(ctx.ws, "skill_syncs") == 3
    end

    test "a sync naming by hash what another sync just changed is refused whole", ctx do
      sync(ctx.ws, ctx.key, [full("doc", "v1")]) |> ok!()

      answers =
        Aveline.Concurrently.run([
          fn -> sync(ctx.ws, ctx.key, [full("doc", "v2")]) end,
          fn -> sync(ctx.ws, ctx.key, [named("doc", "v1"), full("more", "m")]) end
        ])

      # Whichever went first: never a mix. Either the hash still held (then the change came after it),
      # or the change landed first and the other wrote nothing.
      assert [200, status] = Enum.map(answers, & &1.status)
      assert status in [200, 409]

      assert Enum.map(list(ctx.ws, ctx.owner)["skills"], &{&1["name"], &1["sha256"]}) == [{"doc", digest("v2")}]
      assert rows(ctx.ws, "skill_syncs") == if(status == 200, do: 3, else: 2)
    end
  end

  describe "the schema" do
    defp insert_sync(ws, agent_id, commit \\ @commit) do
      Repo.query(
        "INSERT INTO skill_syncs (workspace_id, agent_id, commit_sha, added, changed, removed, unchanged, inserted_at) " <>
          "VALUES ($1::text::uuid, $2, $3, 0, 0, 0, 0, now()) RETURNING id",
        [ws.id, agent_id, commit]
      )
    end

    defp insert_skill(ws, sync_id, name, body \\ "x") do
      Repo.query(
        "INSERT INTO skills (workspace_id, name, body, sha256, files, sync_id, inserted_at, updated_at) " <>
          "VALUES ($1::text::uuid, $2, $3, $4, '[]', $5, now(), now())",
        [ws.id, name, body, digest(body), sync_id]
      )
    end

    test "names, hashes, commits and sizes are checked by the database too", ctx do
      {:ok, %{rows: [[sync_id]]}} = insert_sync(ctx.ws, ctx.key_id)
      assert {:ok, _} = insert_skill(ctx.ws, sync_id, "fine")

      for name <- ["Bad", "-a", "a/b", "", String.duplicate("a", 65)] do
        assert {:error, %Postgrex.Error{postgres: %{constraint: "skills_name"}}} = insert_skill(ctx.ws, sync_id, name)
      end

      assert {:error, %Postgrex.Error{postgres: %{constraint: "skills_body"}}} =
               insert_skill(ctx.ws, sync_id, "big", String.duplicate("a", 262_145))

      assert {:error, %Postgrex.Error{postgres: %{constraint: "skills_workspace_id_name_index"}}} =
               insert_skill(ctx.ws, sync_id, "fine")

      for commit <- ["abc", String.duplicate("A", 40), String.duplicate("a", 41)] do
        assert {:error, %Postgrex.Error{postgres: %{constraint: "skill_syncs_commit_sha"}}} =
                 insert_sync(ctx.ws, ctx.key_id, commit)
      end
    end

    test "a row cannot name another workspace's sync or another workspace's agent", ctx do
      [[other_agent]] = Repo.query!("SELECT id FROM agents WHERE workspace_id = $1::text::uuid", [ctx.other.id]).rows
      {:ok, %{rows: [[others_sync]]}} = insert_sync(ctx.other, other_agent)

      assert {:error, %Postgrex.Error{postgres: %{constraint: "skills_sync_id_fkey"}}} =
               insert_skill(ctx.ws, others_sync, "crossed")

      assert {:error, %Postgrex.Error{postgres: %{constraint: "skill_syncs_agent_id_fkey"}}} =
               insert_sync(ctx.ws, other_agent)
    end

    test "one pending request a workspace; its id is drawn from the messages' ids", ctx do
      ask(ctx.ws, ctx.member) |> ok!()

      assert {:error, %Postgrex.Error{postgres: %{constraint: "skill_sync_requests_workspace_id_index"}}} =
               Repo.query(
                 "INSERT INTO skill_sync_requests (workspace_id, user_id, role, inserted_at) " <>
                   "VALUES ($1::text::uuid, $2::text::uuid, 'owner', now())",
                 [ctx.ws.id, ctx.owner.id]
               )

      [[request_id]] =
        Repo.query!("SELECT id FROM skill_sync_requests WHERE workspace_id = $1::text::uuid", [ctx.ws.id]).rows

      thread = person_thread(ctx.ws, ctx.owner, "After the request")
      [[message_id]] = Repo.query!("SELECT min(id) FROM messages WHERE thread_id = $1", [thread]).rows
      assert message_id > request_id
    end

    test "the account gone, the records stay with nobody's name; the workspace gone, its skills go", ctx do
      ask(ctx.ws, ctx.member) |> ok!()
      sync(ctx.ws, ctx.key, [full("pdf", @pdf)]) |> ok!()
      ask(ctx.ws, ctx.member) |> ok!()

      Repo.query!("DELETE FROM agents WHERE workspace_id = $1::text::uuid AND user_id = $2::text::uuid", [
        ctx.ws.id,
        ctx.member.id
      ])

      Repo.query!("DELETE FROM memberships WHERE user_id = $1::text::uuid", [ctx.member.id])
      Repo.query!("DELETE FROM users WHERE id = $1::text::uuid", [ctx.member.id])

      assert %{"pending" => %{"by" => nil, "role" => "member"}, "last_sync" => %{"requested" => asked}} =
               list(ctx.ws, ctx.owner)

      assert %{"by" => nil, "role" => "member"} = asked

      assert %{"messages" => [%{"kind" => "skills_sync", "author_id" => nil, "name" => nil, "role" => "member"}]} =
               inbox(ctx.ws, ctx.key)

      Repo.query!("DELETE FROM workspaces WHERE id = $1::text::uuid", [ctx.ws.id])
      for table <- ~w(skills skill_syncs skill_sync_requests), do: assert(rows(ctx.ws, table) == 0)
    end
  end
end
