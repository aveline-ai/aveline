defmodule AvelineWeb.MyAgentTest do
  @moduledoc """
  Builder agents and "My agent" through the doors (docs/agents.md,
  "Builder agents"; the Workshop's agents_test and my_agent_test, ported to
  workspaces): an owner adds their own, a member asks and an owner
  approves, the key shown once; a builder owns, hears and writes only its
  threads, hands over to the deployer, and is refused the deployer's
  doors; threads route and move; revoking by the person, an owner, a
  removal and "Revoke my agent keys" (never Log out everywhere); a
  demotion keeps it; every lines says whose agent wrote it; owners' bells
  ring.
  """
  use AvelineWeb.ChatCase, async: false

  alias Aveline.Repo

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "my")
    member!(ws, member, "member")
    %{owner: owner, member: member, ws: ws, deployer: deployer(ws)}
  end

  defp own_builder(ws, owner) do
    %{"key" => key, "agent" => agent} = person_post(ws, owner, "/agents/mine") |> ok!()
    {key, agent}
  end

  defp member_builder(ws, owner, member) do
    %{"request" => %{"id" => id}} = person_post(ws, member, "/agents/requests") |> ok!()
    person_post(ws, owner, "/agents/requests/#{id}/approve") |> ok!()
    %{"key" => key, "agent" => agent} = person_post(ws, member, "/agents/reveal") |> ok!()
    {key, agent}
  end

  defp route_mine(ws, user), do: person_post(ws, user, "/agents/route", %{"route" => "mine"}) |> ok!()

  describe "adding" do
    test "an owner adds their own builder: its key once, a builder at the door", ctx do
      {key, agent} = own_builder(ctx.ws, ctx.owner)
      assert agent["name"] == "#{ctx.owner.name}'s agent"
      assert agent["suffix"] == String.slice(key, -4, 4)

      %{"agent" => %{"kind" => "builder"}, "works_for" => works_for} = agent_get(ctx.ws, key, "/whoami") |> ok!()
      assert works_for == ctx.owner.name

      [[hash]] = Repo.query!("SELECT token_hash FROM agents WHERE kind = 'builder'", []).rows
      assert hash == :crypto.hash(:sha256, key)
      panel = person_get(ctx.ws, ctx.owner, "/agents") |> ok!()
      refute Jason.encode!(panel) =~ key
      assert panel["me"]["agent"]["id"] == agent["id"]

      assert {409, "has_agent"} = refused(person_post(ctx.ws, ctx.owner, "/agents/mine"))
    end

    test "a member asks; an owner approves; the member reveals the key, minted then", ctx do
      assert {409, "ask_instead"} = refused(person_post(ctx.ws, ctx.member, "/agents/mine"))
      assert {409, "owner_adds"} = refused(person_post(ctx.ws, ctx.owner, "/agents/requests"))

      %{"request" => %{"id" => id, "state" => "pending"}} = person_post(ctx.ws, ctx.member, "/agents/requests") |> ok!()
      assert {409, "request_open"} = refused(person_post(ctx.ws, ctx.member, "/agents/requests"))

      # the owners' bell rings with the request
      %{"unread" => unread, "items" => items} = person_get(ctx.ws, ctx.owner, "/bell") |> ok!()
      assert unread >= 1
      assert Enum.any?(items, &(&1["kind"] == "agent" and &1["line"] =~ "asked for an agent"))

      # a member cannot answer it; an owner can, once
      assert unknown?(person_post(ctx.ws, ctx.member, "/agents/requests/#{id}/approve"))

      assert %{"request" => %{"state" => "approved"}} =
               person_post(ctx.ws, ctx.owner, "/agents/requests/#{id}/approve") |> ok!()

      assert {409, "answered"} = refused(person_post(ctx.ws, ctx.owner, "/agents/requests/#{id}/decline"))
      assert Repo.query!("SELECT count(*) FROM agents WHERE kind = 'builder'", []).rows == [[0]]

      %{"key" => key} = person_post(ctx.ws, ctx.member, "/agents/reveal") |> ok!()
      assert %{"works_for" => _} = agent_get(ctx.ws, key, "/whoami") |> ok!()
      assert {409, "not_approved"} = refused(person_post(ctx.ws, ctx.member, "/agents/reveal"))
    end

    test "a declined request mints nothing; an approver no longer an owner voids the approval", ctx do
      %{"request" => %{"id" => id}} = person_post(ctx.ws, ctx.member, "/agents/requests") |> ok!()
      person_post(ctx.ws, ctx.owner, "/agents/requests/#{id}/decline") |> ok!()
      assert {409, "not_approved"} = refused(person_post(ctx.ws, ctx.member, "/agents/reveal"))

      other = member!(ctx.ws, account("two"), "owner")
      %{"request" => %{"id" => id2}} = person_post(ctx.ws, ctx.member, "/agents/requests") |> ok!()
      person_post(ctx.ws, other, "/agents/requests/#{id2}/approve") |> ok!()
      person_post(ctx.ws, ctx.owner, "/members/#{other.id}/role", %{"role" => "member"}) |> ok!()
      assert {409, "approver_gone"} = refused(person_post(ctx.ws, ctx.member, "/agents/reveal"))
    end

    test "three adds a day", ctx do
      for _ <- 1..3 do
        {_key, _} = own_builder(ctx.ws, ctx.owner)
        person_post(ctx.ws, ctx.owner, "/agents/mine/revoke") |> ok!()
      end

      assert {429, "agent_budget"} = refused(person_post(ctx.ws, ctx.owner, "/agents/mine"))
    end
  end

  describe "a builder at work" do
    test "it owns the threads its person routes to it, hears and writes only there, hands over", ctx do
      {key, agent} = own_builder(ctx.ws, ctx.owner)
      route_mine(ctx.ws, ctx.owner)
      mine = person_thread(ctx.ws, ctx.owner, "for my agent")
      route_main = person_post(ctx.ws, ctx.member, "/threads", %{"text" => "for the main agent"}) |> ok!()
      theirs = route_main["thread"]["id"]

      %{"messages" => heard} = agent_get(ctx.ws, key, "/inbox?after=0") |> ok!()
      assert Enum.map(heard, & &1["thread_id"]) |> Enum.uniq() == [mine]

      %{"messages" => main_heard} = agent_get(ctx.ws, ctx.deployer, "/inbox?after=0") |> ok!()
      refute mine in Enum.map(main_heard, & &1["thread_id"])

      # it writes in its own; a line names which agent and whose it is
      %{"message" => line} = agent_post(ctx.ws, key, "/messages", %{"thread_id" => mine, "text" => "On it."}) |> ok!()
      assert line["agent"]["id"] == agent["id"]
      %{"thread" => _, "messages" => msgs} = person_get(ctx.ws, ctx.owner, "/threads/#{mine}") |> ok!()
      written = Enum.find(msgs, &(&1["body"] == "On it."))
      assert written["author"]["for"] == %{"id" => ctx.owner.id, "name" => ctx.owner.name}
      assert written["author"]["agent_kind"] == "builder"
      assert written["author"]["agent_id"] == agent["id"]

      # never in a thread that is not its own
      assert {403, _} = refused(agent_post(ctx.ws, key, "/messages", %{"thread_id" => theirs, "text" => "Mine now?"}))

      # the deployer's doors are refused by name (exit 8)
      thread_for_card = mine
      ref = "deploy-" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)

      assert {403, "deployer_only"} =
               refused(
                 agent_post(ctx.ws, key, "/approvals", %{
                   "thread_id" => thread_for_card,
                   "title" => "T",
                   "body" => "b",
                   "ref" => ref
                 })
               )

      card = card(ctx.ws, ctx.deployer, theirs, ref)

      for {verb, path} <- [
            {:get, "/approvals/#{card}"},
            {:post, "/approvals/#{card}/spend"},
            {:post, "/approvals/#{card}/withdraw"},
            {:post, "/releases"}
          ] do
        conn =
          if verb == :get, do: agent_get(ctx.ws, key, path), else: agent_post(ctx.ws, key, path, %{})

        assert {403, "deployer_only"} = refused(conn), path
      end

      # it hands its work to the deployer
      assert %{"message" => %{"kind" => "handover"}} =
               agent_post(ctx.ws, key, "/handover", %{"thread_id" => mine, "ref" => "pr-7", "text" => "Ready."})
               |> ok!()

      %{"messages" => after_handover} = agent_get(ctx.ws, ctx.deployer, "/inbox?after=0") |> ok!()
      assert Enum.any?(after_handover, &(&1["kind"] == "handover" and &1["thread_id"] == mine))
    end

    test "a thread moves between its starter's builder and the main agent; never by a stranger to it", ctx do
      {key, _agent} = member_builder(ctx.ws, ctx.owner, ctx.member)
      thread = person_post(ctx.ws, ctx.member, "/threads", %{"text" => "routed to main"}) |> ok!()
      id = thread["thread"]["id"]

      # auto with an offline builder: the main agent's; the starter moves it to theirs
      assert %{"thread" => %{"agent" => %{"name" => _}}, "message" => %{"kind" => "move"}} =
               person_post(ctx.ws, ctx.member, "/threads/#{id}/agent", %{"to" => "mine"}) |> ok!()

      assert {409, "already"} = refused(person_post(ctx.ws, ctx.member, "/threads/#{id}/agent", %{"to" => "mine"}))
      %{"messages" => heard} = agent_get(ctx.ws, key, "/inbox?after=0") |> ok!()
      assert Enum.any?(heard, &(&1["thread_id"] == id))

      # another member is told it is not there; an owner may move it back
      third = member!(ctx.ws, account("thr"), "member")
      assert unknown?(person_post(ctx.ws, third, "/threads/#{id}/agent", %{"to" => "main"}))

      assert %{"message" => %{"kind" => "move"}} =
               person_post(ctx.ws, ctx.owner, "/threads/#{id}/agent", %{"to" => "main"}) |> ok!()

      assert {403, _} = refused(agent_post(ctx.ws, key, "/messages", %{"thread_id" => id, "text" => "still mine?"}))
    end
  end

  describe "revoking" do
    test "by its person; by any owner; a member cannot revoke another's", ctx do
      {owner_key, owner_agent} = own_builder(ctx.ws, ctx.owner)
      {member_key, member_agent} = member_builder(ctx.ws, ctx.owner, ctx.member)

      assert unknown?(person_post(ctx.ws, ctx.member, "/agents/#{owner_agent["id"]}/revoke"))
      assert %{"revoked" => _} = person_post(ctx.ws, ctx.owner, "/agents/#{member_agent["id"]}/revoke") |> ok!()
      assert unknown?(agent_get(ctx.ws, member_key, "/whoami"))

      assert %{"revoked" => _} = person_post(ctx.ws, ctx.owner, "/agents/mine/revoke") |> ok!()
      assert unknown?(agent_get(ctx.ws, owner_key, "/whoami"))
      assert {409, "no_agent"} = refused(person_post(ctx.ws, ctx.owner, "/agents/mine/revoke"))
    end

    test "a removal revokes the person's builder (an event says who); a demotion keeps it", ctx do
      {member_key, _} = member_builder(ctx.ws, ctx.owner, ctx.member)
      promoted = member!(ctx.ws, account("pro"), "owner")
      {promoted_key, _} = own_builder(ctx.ws, promoted)

      person_post(ctx.ws, ctx.owner, "/members/#{promoted.id}/role", %{"role" => "member"}) |> ok!()
      assert %{"works_for" => _} = agent_get(ctx.ws, promoted_key, "/whoami") |> ok!()

      signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{ctx.member.id}") |> ok!()
      assert unknown?(agent_get(ctx.ws, member_key, "/whoami"))

      [[actor, subject]] =
        Repo.query!(
          "SELECT actor_id::text, subject_id::text FROM agent_events WHERE kind = 'removed'",
          []
        ).rows

      assert {actor, subject} == {ctx.owner.id, ctx.member.id}
    end

    test "Revoke my agent keys: every builder of mine, every workspace; Log out everywhere revokes none", ctx do
      other_ws = workspace(ctx.owner, "other")
      {here, _} = own_builder(ctx.ws, ctx.owner)
      {there, _} = own_builder(other_ws, ctx.owner)
      {members, _} = member_builder(ctx.ws, ctx.owner, ctx.member)

      # Log out everywhere ends sessions, never keys
      Phoenix.ConnTest.dispatch(signed_in(ctx.owner), AvelineWeb.Endpoint, :post, "/papi/auth/logout-everywhere", %{})
      assert %{"works_for" => _} = agent_get(ctx.ws, here, "/whoami") |> ok!()

      assert %{"revoked" => 2} = post(signed_in(ctx.owner), "/papi/me/agents/revoke", %{}) |> ok!()
      assert unknown?(agent_get(ctx.ws, here, "/whoami"))
      assert unknown?(agent_get(other_ws, there, "/whoami"))
      # someone else's builder is untouched
      assert %{"works_for" => _} = agent_get(ctx.ws, members, "/whoami") |> ok!()

      assert {401, "signed_out"} = refused(post(guest(), "/papi/me/agents/revoke", %{}))
    end
  end

  describe "across workspaces" do
    test "a builder of one workspace is nobody in another", ctx do
      theirs_owner = account("tho")
      theirs = workspace(theirs_owner, "theirs")
      {their_key, _} = own_builder(theirs, theirs_owner)
      {_my_key, _} = own_builder(ctx.ws, ctx.owner)

      for path <- ["/whoami", "/inbox?after=0", "/threads"] do
        assert unknown?(agent_get(ctx.ws, their_key, path)), path
      end

      # and an owner of the other workspace cannot answer this one's requests or revoke its builders
      %{"request" => %{"id" => id}} = person_post(ctx.ws, ctx.member, "/agents/requests") |> ok!()
      assert unknown?(person_post(ctx.ws, theirs_owner, "/agents/requests/#{id}/approve"))
      assert unknown?(person_get(ctx.ws, theirs_owner, "/agents"))
    end
  end

  describe "the bell" do
    defp bell(ws, who), do: person_get(ws, who, "/bell") |> ok!()
    defp agent_items(bell), do: Enum.filter(bell["items"], &(&1["kind"] == "agent"))
    defp agent_lines(ws, who), do: bell(ws, who) |> agent_items() |> Enum.map(& &1["line"])

    defp read_all(ws, who) do
      items = for i <- bell(ws, who)["items"], do: %{"subject" => i["subject"], "at_ms" => i["latest_ms"]}
      person_post(ws, who, "/bell/read", %{"items" => items}) |> ok!()
    end

    # What `Workspace.Bell.itemDecoder` needs to draw an entry.
    defp drawable!(item) do
      for field <- ~w(kind subject line sub path excerpt),
          do: assert(is_binary(item[field]), "#{field} of #{inspect(item)}")

      for field <- ~w(line sub path), do: assert(item[field] != "", "#{field} of #{inspect(item)}")
      for field <- ~w(unread card note), do: assert(is_boolean(item[field]), "#{field} of #{inspect(item)}")
      assert is_integer(item["latest_ms"])
    end

    test "every kind is a line to owners, and to the member it is about; read once, all are", ctx do
      %{ws: ws, owner: ann, member: bob} = ctx
      two = member!(ws, account("two"), "owner")
      cat = member!(ws, account("cat"), "member")

      ask = fn -> (person_post(ws, bob, "/agents/requests") |> ok!())["request"]["id"] end
      %{"agent" => %{"id" => twos}} = person_post(ws, two, "/agents/mine") |> ok!()
      person_post(ws, two, "/agents/#{twos}/revoke") |> ok!()
      person_post(ws, ann, "/agents/requests/#{ask.()}/decline") |> ok!()
      person_post(ws, ann, "/agents/requests/#{ask.()}/approve") |> ok!()
      %{"agent" => %{"id" => bobs}} = person_post(ws, bob, "/agents/reveal") |> ok!()
      person_post(ws, ann, "/agents/#{bobs}/revoke") |> ok!()

      by_ann = ["#{ann.name} removed #{bob.name}'s agent", "#{ann.name} approved #{bob.name}'s agent"]
      declined = "#{ann.name} declined #{bob.name}'s agent"
      asked = "#{bob.name} asked for an agent"

      assert Enum.filter(agent_lines(ws, two), &(&1 in [asked, declined | by_ann])) ==
               by_ann ++ [asked, declined, asked]

      assert Enum.filter(agent_lines(ws, bob), &(&1 in [asked, declined | by_ann])) == by_ann ++ [declined]
      assert ["#{two.name} removed their agent", "#{two.name} added their agent"] -- agent_lines(ws, ann) == []
      assert agent_lines(ws, cat) == []

      for who <- [ann, two, bob] do
        %{"unread" => unread, "items" => items} = bell(ws, who)
        assert unread > 0
        Enum.each(items, &drawable!/1)
        agents = Enum.filter(items, &(&1["kind"] == "agent"))
        assert Enum.all?(agents, &(&1["path"] == "/w/#{ws.slug}/agent" and &1["unread"]))

        assert %{"unread" => 0} = read_all(ws, who)
        assert %{"unread" => 0, "items" => again} = bell(ws, who)
        refute Enum.any?(again, & &1["unread"])
      end
    end

    test "an unread event under a page of newer threads is on the first page, so opening the bell clears it", ctx do
      person_post(ctx.ws, ctx.member, "/agents/requests") |> ok!()

      for n <- 1..21 do
        agent_post(ctx.ws, ctx.deployer, "/messages", %{"title" => "T#{n}", "text" => "Number #{n}"}) |> ok!()
      end

      # A test is one transaction, so one moment: the threads a second
      # apart, the event an hour before.
      Repo.query!(
        "UPDATE messages SET inserted_at = inserted_at - make_interval(secs => (SELECT max(id) FROM messages) - id)",
        []
      )

      Repo.query!("UPDATE agent_events SET inserted_at = inserted_at - interval '1 hour'", [])

      %{"items" => items, "more" => true} = bell(ctx.ws, ctx.owner)
      assert [%{"unread" => true}] = agent_items(%{"items" => items})
      assert List.last(items)["kind"] != "agent"
      assert %{"unread" => 1} = read_all(ctx.ws, ctx.owner)
      assert agent_items(bell(ctx.ws, ctx.owner)) == []

      before = List.last(items)["latest_ms"]
      %{"items" => older, "more" => false} = person_get(ctx.ws, ctx.owner, "/bell?before=#{before}") |> ok!()
      assert [%{"unread" => false}] = agent_items(%{"items" => older})
    end
  end
end
