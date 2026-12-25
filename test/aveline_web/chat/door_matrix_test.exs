defmodule AvelineWeb.Chat.DoorMatrixTest do
  @moduledoc """
  The tenancy proof's door matrix (the v2 brief, "Tenancy and its proof";
  docs/testing.md, "Tenancy"). Every people's door under
  `/papi/workspaces/:slug` and every agent's door under
  `/api/workspaces/:slug/agent` has a row here, and the rows must equal the
  router's routes: a new door without a row fails `the matrix is the
  router`.

  Two workspaces, A and B, each with an owner, a member, a deployer key,
  a thread, a message with an image, a card and a form. Every door is
  tried by:

    (and each workspace a logo and a skill)

    * a signed-out browser, an outsider (signed in, no role anywhere), an
      owner of B, a revoked key of A, no key, and B's deployer: all get the
      unknown answer, byte for byte, as an address that names nothing;
    * A's member at an owner's door: the unknown answer;
    * a builder of A at a deployer's door: 403 `deployer_only` (it is no
      stranger), and A's deployer at the builder's door: 403;
    * A's owner and A's deployer passing B's ids (thread, message, card,
      file, form): the same answer as an id that names nothing, which for
      an id in the path is the unknown answer.
  """
  use AvelineWeb.ChatCase, async: false

  # {verb, path under the slug, who: :people | :agent, guard, body}.
  # guard: :member (any member), :owner (an owner only), :both (either
  # kind of agent), :deployer, :builder. Ids in a path are written
  # :thread, :message, :card, :file, :form, :acard (an archive card), :grid,
  # :asearch (an agent's search recorded against a thread), and filled in
  # per caller.
  @people [
    {"GET", "/", :member, nil},
    {"POST", "/threads", :member, %{"text" => "hi"}},
    {"GET", "/threads?q=image", :member, nil},
    {"GET", "/threads/:thread", :member, nil},
    # The one search, a thread opened at a message, and its matches.
    {"GET", "/search?q=image", :member, nil},
    {"GET", "/threads/:thread?around=:message", :member, nil},
    {"GET", "/threads/:thread/matches?q=image", :member, nil},
    {"POST", "/threads/:thread/messages", :member, %{"text" => "hi"}},
    {"POST", "/threads/:thread/title", :member, %{"title" => "New"}},
    {"POST", "/threads/:thread/archive", :member, %{}},
    {"POST", "/threads/:thread/unarchive", :member, %{}},
    # An agent's search, as its thread shows it (`:asearch` in a path).
    {"GET", "/agent-searches/:asearch", :member, nil},
    {"POST", "/threads/:thread/read", :member, %{"message_id" => 1}},
    {"POST", "/threads/:thread/forms/:form/answer", :member, %{"answers" => [%{"choices" => ["Yes"]}]}},
    {"POST", "/threads/:thread/grids/:grid/review", :member, %{"comment" => "The first one."}},
    # The archive card: its answer and the record before the ask (the
    # thread's one live card is the side's; a second ask is a 409).
    {"POST", "/threads/:thread/archive-cards/:acard/answer", :member, %{"answer" => "keep", "at" => 0}},
    {"POST", "/threads/:thread/record", :member, %{"summary" => "s", "questions" => [], "at" => nil}},
    {"POST", "/threads/:thread/archive-card", :member, %{}},
    {"POST", "/threads/:thread/pin", :member, %{}},
    {"POST", "/threads/:thread/unpin", :member, %{}},
    {"POST", "/messages/:card/answer", :owner, %{"answer" => "approve"}},
    {"POST", "/messages/:message/react", :member, %{"reaction" => "up"}},
    {"GET", "/files/:file", :member, nil},
    # The logo: read first (the set after it changes the version, the
    # remove after that leaves none).
    {"GET", "/logo", :member, nil},
    {"GET", "/logo/:logo", :member, nil},
    {"POST", "/logo", :owner, %{"logo" => :png}},
    {"DELETE", "/logo", :owner, nil},
    # A person's photo: of someone in this workspace alone.
    {"GET", "/people/:member/photo/:photo", :member, nil},
    {"GET", "/releases", :member, nil},
    {"GET", "/skills", :member, nil},
    {"GET", "/skills/:skill", :member, nil},
    {"POST", "/skills/sync-request", :member, %{}},
    {"GET", "/bell", :member, nil},
    {"POST", "/bell/read", :member, %{"items" => []}},
    {"GET", "/members", :member, nil},
    {"GET", "/agents", :member, nil},
    {"POST", "/agents/mine", :member, %{}},
    {"POST", "/agents/mine/revoke", :member, %{}},
    {"POST", "/agents/requests", :member, %{}},
    {"POST", "/agents/requests/:request/approve", :owner, %{}},
    {"POST", "/agents/requests/:request/decline", :owner, %{}},
    {"POST", "/agents/reveal", :member, %{}},
    {"POST", "/agents/route", :member, %{"route" => "main"}},
    {"POST", "/agents/:agent/revoke", :member, %{}},
    {"POST", "/threads/:thread/agent", :owner, %{"to" => "main"}},
    {"GET", "/members/events", :owner, nil},
    {"GET", "/invites", :owner, nil},
    {"POST", "/invites", :owner, %{}},
    {"DELETE", "/invites", :owner, nil},
    {"POST", "/members/:member/role", :owner, %{"role" => "owner"}},
    {"DELETE", "/members/:member", :owner, nil},
    {"POST", "/leave", :member, %{}},
    {"POST", "/agents/deployer", :owner, %{}},
    {"GET", "/docs", :member, nil},
    {"POST", "/docs", :member, %{"title" => "New one", "body" => "b", "why" => "w"}},
    {"GET", "/docs/:doc", :member, nil},
    {"GET", "/docs/:doc/history", :member, nil},
    {"POST", "/docs/:doc", :member, %{"base" => 1, "body" => "b2", "why" => "w"}},
    {"POST", "/docs/:doc/edit", :member,
     %{"base" => 1, "why" => "w", "edits" => [%{"replace" => "body", "with" => "text"}]}},
    {"POST", "/docs/:doc/restore", :member, %{"version" => 1, "why" => "w"}},
    {"POST", "/docs/:doc/questions", :member, %{"add" => "Why?", "why" => "w"}},
    {"POST", "/docs/:doc/move", :member, %{"to" => "area:other"}},
    {"POST", "/docs/:doc/delete", :member, %{"why" => "w"}},
    {"POST", "/docs/:doc/undelete", :member, %{"why" => "w"}},
    {"POST", "/docs/:doc/pin", :member, %{}},
    {"POST", "/docs/:doc/unpin", :member, %{}},
    {"GET", "/doc-questions", :member, nil},
    {"GET", "/doc-links", :member, nil},
    {"GET", "/doc-tags", :member, nil},
    {"POST", "/doc-tags", :member, %{"slug" => "kind:new", "description" => "d"}},
    {"POST", "/doc-tags/:tag", :member, %{"description" => "changed"}},
    {"POST", "/doc-tags/:tag/delete", :member, %{}},
    {"GET", "/docs-board?view=:view", :member, nil},
    {"GET", "/doc-views", :member, nil},
    {"POST", "/doc-views", :member, %{"name" => "Another"}},
    {"POST", "/doc-views/:view", :member, %{"name" => "Renamed"}},
    {"POST", "/doc-views/:view/pin", :member, %{}},
    {"POST", "/doc-views/:view/unpin", :member, %{}},
    {"POST", "/doc-views/:view/delete", :member, %{}},
    {"GET", "/connections", :member, nil},
    {"POST", "/connections", :owner,
     %{
       "name" => "another",
       "description" => "d",
       "url" => "postgres://u:<password>@db.example.com/x",
       "password" => "p"
     }},
    {"POST", "/connections/:conn", :owner, %{"description" => "changed"}},
    {"POST", "/connections/:conn/password", :owner, %{"password" => "new"}},
    {"POST", "/connections/:conn/delete", :owner, %{}},
    {"POST", "/connections/:conn/test", :owner, %{}},
    {"GET", "/queries", :member, nil},
    {"POST", "/queries", :member,
     %{"name" => "fresh-one", "description" => "d", "connection" => :conn, "sql" => "SELECT 1", "why" => "w"}},
    {"GET", "/queries/:query", :member, nil},
    {"GET", "/queries/:query/history", :member, nil},
    {"GET", "/queries/:query/docs", :member, nil},
    {"POST", "/queries/:query", :member, %{"base" => 1, "sql" => "SELECT 2", "why" => "w"}},
    {"POST", "/queries/:query/restore", :member, %{"version" => 1, "why" => "w"}},
    {"POST", "/queries/:query/delete", :member, %{"why" => "w"}},
    {"POST", "/queries/:query/undelete", :member, %{"why" => "w"}},
    {"POST", "/queries/:query/run", :member, %{}}
  ]

  @agents [
    {"GET", "/whoami", :both, nil},
    {"GET", "/inbox", :both, nil},
    {"POST", "/messages", :both, %{"thread_id" => :thread, "text" => "hi"}},
    {"POST", "/approvals", :deployer, %{"thread_id" => :thread, "title" => "T", "body" => "b", "ref" => "r-x"}},
    {"PUT", "/status", :both, %{"thread_id" => :thread, "state" => "thinking", "text" => "x"}},
    {"GET", "/threads", :both, nil},
    {"GET", "/threads/:thread", :both, nil},
    {"POST", "/threads/:thread/title", :both, %{"title" => "Agent's"}},
    {"GET", "/files/:file", :both, nil},
    {"POST", "/handover", :builder, %{"thread_id" => :thread, "ref" => "pr-1", "text" => "done"}},
    {"GET", "/approvals/:card", :deployer, nil},
    {"POST", "/approvals/:card/spend", :deployer, %{}},
    {"POST", "/approvals/:card/withdraw", :deployer, %{}},
    {"POST", "/forms", :both,
     %{
       "thread_id" => :thread,
       "questions" => [%{"header" => "Q", "question" => "Ok?", "options" => [%{"label" => "Yes"}, %{"label" => "No"}]}]
     }},
    {"POST", "/forms/:form/withdraw", :both, %{}},
    {"POST", "/archive-cards", :both, %{"thread_id" => :thread, "not_ready" => true, "open" => ["A card waits."]}},
    {"POST", "/archive-cards/withdraw", :both, %{"thread_id" => :thread}},
    {"GET", "/releases", :both, nil},
    {"POST", "/releases", :deployer,
     %{"version" => "v9", "sha" => String.duplicate("a", 40), "text" => "x", "thread_ids" => [:thread]}},
    {"GET", "/orientation", :both, nil},
    {"GET", "/docs", :both, nil},
    {"POST", "/docs", :both, %{"title" => "Agent's", "body" => "b", "why" => "w", "thread" => :thread}},
    {"GET", "/docs/:doc", :both, nil},
    {"GET", "/docs/:doc/history", :both, nil},
    {"POST", "/docs/:doc", :both, %{"base" => 1, "body" => "b2", "why" => "w"}},
    {"POST", "/docs/:doc/edit", :both,
     %{"base" => 1, "why" => "w", "edits" => [%{"replace" => "body", "with" => "text"}]}},
    {"POST", "/docs/:doc/restore", :both, %{"version" => 1, "why" => "w"}},
    {"POST", "/docs/:doc/questions", :both, %{"add" => "Why?", "why" => "w"}},
    {"POST", "/docs/:doc/delete", :both, %{"why" => "w"}},
    {"POST", "/docs/:doc/undelete", :both, %{"why" => "w"}},
    {"GET", "/doc-questions", :both, nil},
    {"GET", "/doc-links", :both, nil},
    {"GET", "/doc-tags", :both, nil},
    {"POST", "/doc-tags", :both, %{"slug" => "kind:agent", "description" => "d"}},
    {"POST", "/doc-tags/:tag", :both, %{"description" => "changed"}},
    {"POST", "/doc-tags/:tag/delete", :both, %{}},
    {"GET", "/docs-board?view=:view", :both, nil},
    {"GET", "/doc-views", :both, nil},
    {"POST", "/doc-views", :both, %{"name" => "Agent view"}},
    {"POST", "/doc-views/:view", :both, %{"name" => "Renamed"}},
    {"POST", "/doc-views/:view/delete", :both, %{}},
    # The skills: read first (the sync after it names none, which removes them).
    {"GET", "/skills", :deployer, nil},
    # Searched and read by both kinds (the same door with `q`, and one skill).
    {"GET", "/skills?q=skill", :both, nil},
    {"GET", "/skills/:skill", :both, nil},
    {"POST", "/skills/sync", :deployer, %{"commit" => String.duplicate("c", 40), "skills" => []}},
    {"GET", "/connections", :both, nil},
    {"GET", "/queries", :both, nil},
    {"POST", "/queries", :both,
     %{"name" => "agent-one", "description" => "d", "connection" => :conn, "sql" => "SELECT 1", "why" => "w"}},
    {"GET", "/queries/:query", :both, nil},
    {"GET", "/queries/:query/history", :both, nil},
    {"GET", "/queries/:query/docs", :both, nil},
    {"POST", "/queries/:query", :both, %{"base" => 1, "sql" => "SELECT 2", "why" => "w"}},
    {"POST", "/queries/:query/restore", :both, %{"version" => 1, "why" => "w"}},
    {"POST", "/queries/:query/delete", :both, %{"why" => "w"}},
    {"POST", "/queries/:query/undelete", :both, %{"why" => "w"}},
    {"POST", "/queries/:query/run", :both, %{}}
  ]

  test "the matrix is the router: every workspace door has a row, every row a door" do
    routes =
      for %{verb: verb, path: path} <- AvelineWeb.Router.__routes__(),
          kind = door_kind(path),
          kind != nil,
          into: MapSet.new(),
          do: {kind, verb |> Atom.to_string() |> String.upcase(), normalize(path)}

    rows =
      MapSet.new(
        for({verb, path, _, _} <- @people, do: {:people, verb, normalize(path)}) ++
          for({verb, path, _, _} <- @agents, do: {:agent, verb, normalize(path)})
      )

    assert MapSet.difference(routes, rows) == MapSet.new(),
           "doors without a row: #{inspect(MapSet.difference(routes, rows))}"

    assert MapSet.difference(rows, routes) == MapSet.new(),
           "rows without a door: #{inspect(MapSet.difference(rows, routes))}"
  end

  defp door_kind("/papi/workspaces/:slug" <> _), do: :people
  defp door_kind("/api/workspaces/:slug/agent" <> _), do: :agent
  defp door_kind(_), do: nil

  defp normalize(path) do
    path
    |> String.replace(~r{^/papi/workspaces/:slug}, "")
    |> String.replace(~r{^/api/workspaces/:slug/agent}, "")
    |> String.replace(~r{\?.*$}, "")
    |> String.replace(~r{:[a-z_]+}, ":x")
    |> then(&if(&1 == "", do: "/", else: &1))
  end

  defp side(name) do
    owner = account("#{name}own")
    member = account("#{name}mem")
    ws = workspace(owner, name)
    member!(ws, member, "member")
    key = deployer(ws)

    %{"thread" => %{"id" => thread}, "message" => %{"id" => message, "images" => [%{"id" => file}]}} =
      post(signed_in(owner), papi(ws) <> "/threads", %{"text" => "with an image", "images" => [png_upload()]}) |> ok!()

    card = card(ws, key, thread, "ref-#{name}")

    %{"form_id" => form} =
      agent_post(ws, key, "/forms", %{
        "thread_id" => thread,
        "questions" => [%{"header" => "Q", "question" => "Ok?", "options" => [%{"label" => "Yes"}, %{"label" => "No"}]}]
      })
      |> ok!()

    # An archive card, checking (`:acard` in a path).
    %{"message" => %{"archive" => %{"id" => acard}}} =
      person_post(ws, owner, "/threads/#{thread}/archive-card", %{}) |> ok!()

    tag = "status:#{name}open"
    person_post(ws, owner, "/doc-tags", %{"slug" => tag, "description" => "Open in #{name}"}) |> ok!()

    %{"doc" => %{"slug" => doc}} =
      person_post(ws, owner, "/docs", %{
        "title" => "Secret plan #{name}",
        "body" => "## Plan\n\nThe body of #{name}'s xyzzy#{name} plan.",
        "tags" => [tag],
        "questions" => ["What is the xyzzy#{name} plan?"],
        "why" => "Kept for #{name}."
      })
      |> ok!()

    %{"view" => %{"slug" => view}} =
      person_post(ws, owner, "/doc-views", %{"name" => "Board #{name}", "group_by" => "status", "layout" => "board"})
      |> ok!()

    agent_post(ws, key, "/messages", %{"thread_id" => thread, "text" => "See #doc:#{doc}."}) |> ok!()

    # A mock grid of one cell (`:grid` in a path: its message).
    %{"message" => %{"id" => grid}} =
      agent_post(ws, key, "/messages", %{
        "thread_id" => to_string(thread),
        "text" => "One look.",
        "images" => [png_upload()],
        "grid" =>
          Jason.encode!(%{
            "variants" => ["Calm"],
            "pages" => ["Home"],
            "cells" => [%{"variant" => "Calm", "page" => "Home", "image" => 0}]
          })
      })
      |> ok!()

    # A search the deployer ran for the thread (`:asearch` in a path).
    agent_get(ws, key, "/docs?q=xyzzy#{name}&thread_id=#{thread}") |> ok!()
    %{"search_events" => [%{"id" => asearch}]} = person_get(ws, owner, "/threads/#{thread}") |> ok!()

    conn = "db-#{name}"

    person_post(ws, owner, "/connections", %{
      "name" => conn,
      "description" => "#{name}'s database",
      "url" => Aveline.QueryDB.url(),
      "password" => Aveline.QueryDB.role()
    })
    |> ok!()

    query = "q-#{name}"

    person_post(ws, owner, "/queries", %{
      "name" => query,
      "description" => "#{name}'s query",
      "connection" => conn,
      "sql" => "SELECT 1 AS one",
      "why" => "w"
    })
    |> ok!()

    %{"logo" => logo} = person_post(ws, owner, "/logo", %{"logo" => png_upload()}) |> ok!()

    # The member's photo (`:photo` in a path), which is of no workspace.
    %{"photo" => photo} =
      signed_in(member)
      |> Plug.Conn.put_req_header("content-type", "image/jpeg")
      |> Phoenix.ConnTest.dispatch(@endpoint, :post, "/papi/me/photo", Aveline.Jpegs.photo())
      |> ok!()

    # A skill the deployer synced, named for its workspace (`:skill` in a path).
    skill = "skill-#{name}"
    words = "---\ndescription: #{name}'s xyzzy#{name} skill\n---\nOnly #{name} reads this.\n"

    agent_post(ws, key, "/skills/sync", %{
      "commit" => String.duplicate("a", 40),
      "skills" => [
        %{"name" => skill, "sha256" => Base.encode16(:crypto.hash(:sha256, words), case: :lower), "body" => words}
      ]
    })
    |> ok!()

    # A builder working for the member, and another member's open request
    # for one (`:agent`, `:request` in a path).
    {builder_key, builder_id} = builder!(ws, member)
    requester = member!(ws, account("#{name}req"), "member")
    {:ok, %{id: request}} = Aveline.Agents.Builders.insert_request(ws.scope, requester.id, DateTime.utc_now())

    %{
      ws: ws,
      owner: owner,
      member: member,
      key: key,
      ids: %{
        thread: thread,
        message: message,
        card: card,
        file: file,
        logo: logo,
        photo: photo,
        form: form,
        acard: acard,
        asearch: asearch,
        grid: grid,
        doc: doc,
        tag: tag,
        view: view,
        conn: conn,
        query: query,
        skill: skill,
        member: member.id,
        request: request,
        agent: builder_id
      },
      builder: builder_key
    }
  end

  defp builder!(ws, person) do
    key = Aveline.Agents.new_key()
    {:ok, %{id: id}} = Aveline.Agents.Builders.insert(ws.scope, person.id, person.id, key, DateTime.utc_now())
    {key, id}
  end

  setup do
    a = side("a")
    b = side("b")
    revoked = a.key
    a = %{a | key: deployer(a.ws)}
    outsider = account("out")
    %{a: a, b: b, revoked: revoked, outsider: outsider, builder: a.builder}
  end

  defp fill(path, ids),
    do: Regex.replace(~r/:([a-z]+)/, path, fn _, name -> to_string(Map.fetch!(ids, String.to_existing_atom(name))) end)

  defp fill_body(nil, _ids), do: nil

  defp fill_body(body, ids) do
    Map.new(body, fn
      {k, :thread} -> {k, ids.thread}
      {k, [:thread]} -> {k, [ids.thread]}
      {k, :conn} -> {k, ids.conn}
      {k, :png} -> {k, png_upload()}
      pair -> pair
    end)
  end

  defp request(conn, "GET", path, _body), do: Phoenix.ConnTest.dispatch(conn, AvelineWeb.Endpoint, :get, path, nil)
  defp request(conn, "POST", path, body), do: post(conn, path, body || %{})
  defp request(conn, "PUT", path, body), do: put(conn, path, body || %{})

  defp request(conn, "DELETE", path, _body),
    do: Phoenix.ConnTest.dispatch(conn, AvelineWeb.Endpoint, :delete, path, nil)

  defp answer(conn),
    do: {conn.status, conn.resp_body, get_resp_header(conn, "content-type"), get_resp_header(conn, "cache-control")}

  defp expected_unknown do
    Phoenix.ConnTest.build_conn()
    |> Phoenix.ConnTest.dispatch(AvelineWeb.Endpoint, :get, "/papi/nothing-here", nil)
    |> answer()
  end

  defp people(%{a: a}, conn, {verb, path, _, body}, ids \\ nil) do
    ids = ids || a.ids
    conn |> request(verb, papi(a.ws) <> fill(path, ids), fill_body(body, ids))
  end

  defp agents(%{a: a}, key, {verb, path, _, body}, ids \\ nil) do
    ids = ids || a.ids
    conn = if key, do: as_agent(key), else: Phoenix.ConnTest.build_conn()
    conn |> request(verb, api(a.ws) <> fill(path, ids), fill_body(body, ids))
  end

  # Forgery protection on, no token: a stranger must still meet the door
  # first (never a 403 saying a route is there).
  defp csrf_on(conn), do: Plug.Conn.put_private(conn, :plug_skip_csrf_protection, false)

  test "strangers at every people's door get the unknown answer", ctx do
    unknown = expected_unknown()

    for row <- @people,
        {who, conn} <- [
          {"signed out", csrf_on(guest())},
          {"an outsider", csrf_on(signed_in(ctx.outsider))},
          {"B's owner", csrf_on(signed_in(ctx.b.owner))},
          {"B's member", signed_in(ctx.b.member)}
        ] do
      assert answer(people(ctx, conn, row)) == unknown, "#{who} at #{elem(row, 0)} #{elem(row, 1)}"
    end
  end

  test "strangers at every agent's door get the unknown answer", ctx do
    unknown = expected_unknown()

    for row <- @agents,
        {who, key} <- [
          {"no key", nil},
          {"a revoked key", ctx.revoked},
          {"B's deployer", ctx.b.key},
          {"B's builder", ctx.b.builder},
          {"a key of a key's shape that names nothing", Aveline.Agents.new_key()},
          {"a person's session token", "not-a-key"}
        ] do
      assert answer(agents(ctx, key, row)) == unknown, "#{who} at #{elem(row, 0)} #{elem(row, 1)}"
    end
  end

  test "a signed-in browser is nobody at the agents' doors", ctx do
    unknown = expected_unknown()

    for row <- @agents do
      {verb, path, _, body} = row
      conn = signed_in(ctx.a.owner) |> request(verb, api(ctx.a.ws) <> fill(path, ctx.a.ids), fill_body(body, ctx.a.ids))
      assert answer(conn) == unknown, "#{verb} #{path}"
    end
  end

  test "a member at an owner's door gets the unknown answer", ctx do
    unknown = expected_unknown()

    for {_, _, :owner, _} = row <- @people do
      assert answer(people(ctx, signed_in(ctx.a.member), row)) == unknown, elem(row, 1)
    end
  end

  test "a builder at a deployer's door is refused by name; the deployer at the builder's door too", ctx do
    for {_, _, :deployer, _} = row <- @agents do
      assert refused(agents(ctx, ctx.builder, row)) == {403, "deployer_only"}, elem(row, 1)
    end

    for {_, _, :builder, _} = row <- @agents do
      assert refused(agents(ctx, ctx.a.key, row)) == {403, "builder_only"}, elem(row, 1)
    end
  end

  @nothing %{
    thread: 999_999_999,
    message: 999_999_999,
    card: 999_999_999,
    file: 999_999_999,
    logo: 999_999_999,
    photo: 999_999_999,
    form: 999_999_999,
    acard: 999_999_999,
    asearch: 999_999_999,
    grid: 999_999_999,
    doc: "no-such-doc",
    tag: "status:nothing",
    view: "no-such-view",
    conn: "no-such-conn",
    query: "no-such-query",
    skill: "no-such-skill",
    member: "00000000-0000-0000-0000-000000000000",
    request: 999_999_999,
    agent: 999_999_999
  }

  defp with_ids?(path, body),
    do: path =~ ":" or (is_map(body) and Enum.any?(Map.values(body), &(&1 in [:thread, [:thread], :conn])))

  test "A's owner passing B's ids reads as an id that names nothing", ctx do
    unknown = expected_unknown()

    for {verb, path, _, body} = row <- @people, with_ids?(path, body) do
      # Each try from a fresh minute: the matrix makes many requests.
      Aveline.Chat.Limiter.reset()
      crossed = people(ctx, signed_in(ctx.a.owner), row, ctx.b.ids) |> answer()
      missing = people(ctx, signed_in(ctx.a.owner), row, @nothing) |> answer()
      assert crossed == missing, "#{verb} #{path}"
      if path =~ ":", do: assert(crossed == unknown, "#{verb} #{path}")
    end
  end

  test "A's deployer passing B's ids reads as an id that names nothing", ctx do
    unknown = expected_unknown()

    for {verb, path, kinds, body} = row <- @agents, kinds != :builder, with_ids?(path, body) do
      Aveline.Chat.Limiter.reset()
      crossed = agents(ctx, ctx.a.key, row, ctx.b.ids) |> answer()
      missing = agents(ctx, ctx.a.key, row, @nothing) |> answer()
      assert crossed == missing, "#{verb} #{path}"
      if path =~ ":", do: assert(crossed == unknown, "#{verb} #{path}")
    end
  end

  test "nothing B holds moved while A's callers tried B's ids", ctx do
    for row <- @people, do: people(ctx, signed_in(ctx.a.owner), row, ctx.b.ids)
    for row <- @agents, do: agents(ctx, ctx.a.key, row, ctx.b.ids)

    %{"approval" => facts} = agent_get(ctx.b.ws, ctx.b.key, "/approvals/#{ctx.b.ids.card}") |> ok!()
    assert facts["state"] == "pending"

    %{"thread" => thread} = person_get(ctx.b.ws, ctx.b.owner, "/threads/#{ctx.b.ids.thread}") |> ok!()
    assert thread["title"] == "with an image"
    assert thread["archived"] == false

    # B's archive card is as it was: checking, on B's thread.
    %{"messages" => messages} = person_get(ctx.b.ws, ctx.b.owner, "/threads/#{ctx.b.ids.thread}") |> ok!()
    assert [%{"id" => id, "state" => "checking"}] = for(%{"archive" => %{} = a} <- messages, do: a)
    assert id == ctx.b.ids.acard
  end

  test "an agent's search is recorded in its own workspace's threads alone, and read there alone", ctx do
    b = ctx.b
    held = fn -> (person_get(b.ws, b.owner, "/threads/#{b.ids.thread}") |> ok!())["search_events"] end
    before = held.()

    # A's agents name B's thread: not there, and nothing is written.
    for key <- [ctx.a.key, ctx.a.builder],
        door <- ["/threads?q=image", "/docs?q=plan", "/doc-questions?q=plan", "/skills?q=plan"] do
      assert agent_get(ctx.a.ws, key, door <> "&thread_id=#{b.ids.thread}").status == 404, door
    end

    assert held.() == before

    # B's search is no line of A's, by its id or in A's thread.
    assert person_get(ctx.a.ws, ctx.a.owner, "/agent-searches/#{b.ids.asearch}").status == 404
    %{"search_events" => mine} = person_get(ctx.a.ws, ctx.a.owner, "/threads/#{ctx.a.ids.thread}") |> ok!()
    assert Enum.map(mine, & &1["id"]) == [ctx.a.ids.asearch]
    assert %{"search" => %{"q" => "xyzzyb"}} = person_get(b.ws, b.owner, "/agent-searches/#{b.ids.asearch}") |> ok!()
  end

  test "the members a workspace lists are its own", ctx do
    %{"members" => members} = person_get(ctx.a.ws, ctx.a.member, "/members") |> ok!()
    names = Enum.map(members, & &1["name"]) |> Enum.sort()
    assert Enum.sort([ctx.a.owner.name, ctx.a.member.name]) -- names == []
    refute Enum.any?(names, &(&1 in [ctx.b.owner.name, ctx.b.member.name]))
    assert Enum.find(members, &(&1["name"] == ctx.a.owner.name))["role"] == "owner"
  end

  test "the control: A's own callers pass every door they may use (so the matrix tests the doors, not a typo)", ctx do
    unknown = expected_unknown()
    deletes? = &String.ends_with?(&1, "/delete")

    # First every caller's rows that delete nothing; then the deployer's
    # deletes; last the owner's `POST /agents/deployer`, which rotates the
    # deployer's key. The owner stands for people (renaming and archiving
    # are the thread's maker's or an owner's).
    for {verb, path, kinds, _} = row <- @agents, kinds == :both, not deletes?.(path) do
      refute answer(agents(ctx, ctx.builder, row)) == unknown, "builder #{verb} #{path}"
    end

    for {verb, path, _guard, _} = row <- @people, not deletes?.(path), path != "/agents/deployer" do
      Aveline.Chat.Limiter.reset()
      refute answer(people(ctx, signed_in(ctx.a.owner), row)) == unknown, "#{verb} #{path}"
    end

    for {verb, path, kinds, _} = row <- @agents, kinds != :builder do
      Aveline.Chat.Limiter.reset()
      refute answer(agents(ctx, ctx.a.key, row)) == unknown, "#{verb} #{path}"
    end

    for {verb, path, _guard, _} = row <- @people, deletes?.(path) or path == "/agents/deployer" do
      Aveline.Chat.Limiter.reset()
      conn = people(ctx, signed_in(ctx.a.owner), row)
      # The deployer deleted the tag and the view: the owner's deletes then
      # find nothing, which is the answer of a slug that names nothing.
      if path in ["/doc-tags/:tag/delete", "/doc-views/:view/delete"],
        do: assert(answer(conn) == unknown, "#{verb} #{path}"),
        else: refute(answer(conn) == unknown, "#{verb} #{path}")
    end
  end

  test "skills never cross workspaces: A's callers list A's alone, and B's are as they were", ctx do
    %{"skills" => listed} = person_get(ctx.a.ws, ctx.a.member, "/skills") |> ok!()
    assert Enum.map(listed, & &1["name"]) == [ctx.a.ids.skill]
    refute inspect(listed) =~ "xyzzyb"

    %{"skills" => held} = agent_get(ctx.a.ws, ctx.a.key, "/skills") |> ok!()
    assert Enum.map(held, & &1["name"]) == [ctx.a.ids.skill]

    # A's deployer naming none removes A's skills, never B's.
    agent_post(ctx.a.ws, ctx.a.key, "/skills/sync", %{"commit" => String.duplicate("d", 40), "skills" => []}) |> ok!()
    assert %{"skills" => []} = person_get(ctx.a.ws, ctx.a.owner, "/skills") |> ok!()

    %{"skill" => skill} = person_get(ctx.b.ws, ctx.b.owner, "/skills/#{ctx.b.ids.skill}") |> ok!()
    assert skill["text"] =~ "Only b reads this."
    assert %{"skills" => [_], "pending" => nil} = person_get(ctx.b.ws, ctx.b.owner, "/skills") |> ok!()
  end

  test "a threads search never crosses workspaces: titles, summaries and questions of B's are not A's to find", ctx do
    # B's thread, named, archived with a record.
    b = ctx.b
    person_post(b.ws, b.owner, "/threads/#{b.ids.thread}/title", %{"title" => "xyzzyb-title"}) |> ok!()

    agent_post(b.ws, b.key, "/archive-cards", %{
      "thread_id" => b.ids.thread,
      "summary" => "The xyzzyb summary.",
      "questions" => ["What is the xyzzyb question?"]
    })
    |> ok!()

    %{"messages" => messages} = person_get(b.ws, b.owner, "/threads/#{b.ids.thread}") |> ok!()
    card = messages |> Enum.map(& &1["archive"]) |> Enum.reject(&is_nil/1) |> List.last()

    person_post(b.ws, b.owner, "/threads/#{b.ids.thread}/archive-cards/#{card["id"]}/answer", %{
      "answer" => "archive",
      "at" => card["at"]
    })
    |> ok!()

    # B finds it, by each of the three.
    for q <- ["xyzzyb", "title", "summary", "question"] do
      assert %{"threads" => [%{"id" => id}]} = person_get(b.ws, b.owner, "/threads?archived=all&q=#{q}") |> ok!()
      assert id == b.ids.thread
    end

    assert %{"questions" => [%{"kind" => "thread"}]} =
             agent_get(b.ws, b.key, "/doc-questions?q=xyzzyb+question") |> ok!()

    # A's callers find nothing of it, whatever they ask for.
    for {who, get} <- [
          {"A's owner", &person_get(ctx.a.ws, ctx.a.owner, &1)},
          {"A's member", &person_get(ctx.a.ws, ctx.a.member, &1)},
          {"A's deployer", &agent_get(ctx.a.ws, ctx.a.key, &1)}
        ],
        which <- ["", "&archived=1", "&archived=all"],
        q <- ["xyzzyb", "summary", "question"] do
      answer = get.("/threads?q=#{q}#{which}") |> ok!()
      # The agent's search reads messages too, and A's own may hold a common word: never B's thread.
      if q == "xyzzyb", do: assert(%{"threads" => [], "count" => 0} = answer, "#{who} #{q} #{which}")
      refute Enum.any?(answer["threads"], &(&1["id"] == b.ids.thread)), "#{who} #{q} #{which}"
      refute Jason.encode!(answer) =~ "xyzzyb", "#{who} #{q} #{which}"
    end

    # The one search, and a thread's matches: B finds its own, A's people nothing of it.
    assert %{"results" => [%{"id" => id, "kind" => "thread"}]} =
             person_get(b.ws, b.owner, "/search?q=xyzzyb&in=threads") |> ok!()

    assert id == b.ids.thread

    for who <- [ctx.a.owner, ctx.a.member], q <- ["xyzzyb", "summary", "question", "xyzzyc"] do
      answer = person_get(ctx.a.ws, who, "/search?q=#{q}") |> ok!()
      # (A mistyped word is read as the nearest one A's own texts hold, never B's.)
      refute Enum.any?(answer["results"], &(&1["id"] == b.ids.thread)), q
      refute Jason.encode!(answer) =~ "xyzzyb", q
      assert person_get(ctx.a.ws, who, "/threads/#{b.ids.thread}/matches?q=#{q}").status == 404
    end

    assert %{"questions" => []} = agent_get(ctx.a.ws, ctx.a.key, "/doc-questions?q=xyzzyb+question") |> ok!()

    for which <- ["?archived=1", "?archived=all"] do
      %{"threads" => listed} = agent_get(ctx.a.ws, ctx.a.key, "/threads" <> which) |> ok!()
      refute Enum.any?(listed, &(&1["id"] == b.ids.thread))
      %{"threads" => listed} = person_get(ctx.a.ws, ctx.a.owner, which) |> ok!()
      refute Enum.any?(listed, &(&1["id"] == b.ids.thread))
    end
  end

  describe "docs never cross workspaces" do
    test "A's callers search, list and link: nothing of B's comes back", ctx do
      for {who, get} <- [
            {"A's owner", &person_get(ctx.a.ws, ctx.a.owner, &1)},
            {"A's deployer", &agent_get(ctx.a.ws, ctx.a.key, &1)}
          ] do
        %{"docs" => found} = get.("/docs?q=xyzzyb") |> ok!()
        assert found == [], who

        %{"questions" => qs} = get.("/doc-questions?q=xyzzyb") |> ok!()
        assert qs == [], who

        %{"docs" => listed} = get.("/doc-questions") |> ok!()
        refute Enum.any?(listed, &(&1["slug"] == ctx.b.ids.doc)), who

        %{"docs" => all} = get.("/docs") |> ok!()
        refute Enum.any?(all, &(&1["slug"] == ctx.b.ids.doc)), who

        %{"docs" => links, "views" => views} = get.("/doc-links") |> ok!()
        refute Enum.any?(links, &(&1["slug"] == ctx.b.ids.doc)), who
        refute Enum.any?(views, &(&1["slug"] == ctx.b.ids.view)), who

        %{"queries" => qs_linked} = get.("/doc-links") |> ok!()
        refute Enum.any?(qs_linked, &(&1["name"] == ctx.b.ids.query)), who

        %{"queries" => queries} = get.("/queries") |> ok!()
        assert Enum.map(queries, & &1["name"]) == [ctx.a.ids.query], who

        %{"connections" => conns} = get.("/connections") |> ok!()
        assert Enum.map(conns, & &1["name"]) == [ctx.a.ids.conn], who

        %{"tags" => tags} = get.("/doc-tags") |> ok!()
        refute Enum.any?(tags, &(&1["slug"] == ctx.b.ids.tag)), who

        %{"views" => vs} = get.("/doc-views") |> ok!()
        refute Enum.any?(vs, &(&1["slug"] == ctx.b.ids.view)), who

        # A view or a board named by B's slug: as one that names nothing.
        assert get.("/docs-board?view=#{ctx.b.ids.view}") |> unknown?(), who
        assert get.("/docs?view=#{ctx.b.ids.view}") |> unknown?(), who
      end
    end

    test "A's own search finds A's doc with its snippet", ctx do
      %{"docs" => [found]} = person_get(ctx.a.ws, ctx.a.owner, "/docs?q=xyzzya") |> ok!()
      assert found["slug"] == ctx.a.ids.doc
      assert [%{"heading" => "Plan", "text" => text}] = found["snippets"]
      assert text =~ "xyzzya"
    end

    test "a reference to B's doc in A's chat is words, never a link, and no mention", ctx do
      %{"message" => said} =
        agent_post(ctx.a.ws, ctx.a.key, "/messages", %{
          "thread_id" => ctx.a.ids.thread,
          "text" => "See #doc:#{ctx.b.ids.doc}."
        })
        |> ok!()

      %{"messages" => messages} = person_get(ctx.a.ws, ctx.a.owner, "/threads/#{ctx.a.ids.thread}") |> ok!()
      assert Enum.find(messages, &(&1["id"] == said["id"]))["links"] == []

      %{"doc" => b_doc} = person_get(ctx.b.ws, ctx.b.owner, "/docs/#{ctx.b.ids.doc}") |> ok!()
      # B's doc is mentioned in B's own thread alone, titled from B.
      assert [%{"kind" => "thread", "id" => id, "title" => "with an image"}] = b_doc["mentions"]
      assert id == ctx.b.ids.thread
    end

    test "a doc written in A records its quiet line only in A's thread", ctx do
      agent_post(ctx.a.ws, ctx.a.key, "/docs", %{
        "title" => "Noted",
        "body" => "x",
        "why" => "w",
        "thread" => ctx.b.ids.thread
      })
      |> unknown?()
      |> assert()
    end
  end
end
