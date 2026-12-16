defmodule AvelineWeb.MembersTest do
  @moduledoc """
  Members, invites and owners through the doors (docs/api.md, "Members";
  docs/identity.md, "Invites"): an owner's invite link (shown once, one
  active, revocable, 14 days, many people), joining as a member with a
  POST, removing, leaving and promoting and demoting with the last-owner
  rule held under concurrency, every change recorded for owners, and a
  removed or demoted person's access ending at once.
  """
  use AvelineWeb.ChatCase, async: false

  import Ecto.Query, only: [from: 2]

  alias Aveline.Repo

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "team")
    member!(ws, member, "member")
    %{owner: owner, member: member, ws: ws}
  end

  defp invite!(ws, owner) do
    %{"token" => token, "link" => link, "invite" => invite} = person_post(ws, owner, "/invites") |> ok!()
    assert link =~ "/invite/" <> token
    {token, invite}
  end

  defp answer(conn), do: {conn.status, conn.resp_body, Plug.Conn.get_resp_header(conn, "content-type")}

  defp unknown_json, do: guest() |> get("/papi/nothing-here") |> answer()
  defp unknown_page(conn), do: conn |> get("/nothing-here") |> answer()

  defp role_in(ws, user) do
    Repo.one(
      from(m in Aveline.Workspaces.Membership,
        where: m.workspace_id == ^ws.id and m.user_id == ^user.id,
        select: m.role
      )
    )
  end

  describe "the invite link" do
    test "an owner makes it; its token is shown once and stored only as a hash", %{ws: ws, owner: owner} do
      {token, invite} = invite!(ws, owner)
      assert invite["created_by"]["id"] == owner.id
      assert invite["expires_at_ms"] - invite["created_at_ms"] == 14 * 86_400 * 1000

      %{"invite" => facts} = person_get(ws, owner, "/invites") |> ok!()
      assert facts["id"] == invite["id"]
      refute Jason.encode!(facts) =~ token

      [[hash]] = Repo.query!("SELECT token_hash FROM invites", []).rows
      assert hash == :crypto.hash(:sha256, token)
    end

    test "one link at a time: a new one stops the old", %{ws: ws, owner: owner} do
      {old, _} = invite!(ws, owner)
      {new, _} = invite!(ws, owner)
      assert unknown?(guest() |> get("/papi/invites/#{old}"))
      assert %{"invite" => %{"workspace" => %{"name" => _}}} = guest() |> get("/papi/invites/#{new}") |> ok!()
    end

    test "a member cannot make, read or revoke it: the unknown answer", %{ws: ws, member: member} do
      assert unknown?(person_post(ws, member, "/invites"))
      assert unknown?(person_get(ws, member, "/invites"))
      assert unknown?(signed_in(member) |> delete(papi(ws) <> "/invites"))
    end

    test "a valid link shows only the workspace's name; anything else is the unknown answer, byte for byte",
         %{ws: ws, owner: owner} do
      {token, _} = invite!(ws, owner)
      assert %{"invite" => info} = guest() |> get("/papi/invites/#{token}") |> ok!()
      assert info == %{"workspace" => %{"name" => ws.slug}, "role" => nil}

      page = guest() |> get("/invite/#{token}")
      assert page.status == 200
      assert page.resp_body =~ ~s(name="invite")
      refute page.resp_body =~ ws.id

      unknown = unknown_json()
      assert answer(guest() |> get("/papi/invites/inv_not-a-token")) == unknown
      assert answer(guest() |> post("/papi/invites/inv_not-a-token/accept", %{})) == unknown
      assert answer(guest() |> get("/invite/inv_not-a-token")) == unknown_page(guest())

      # revoked: the same
      assert %{"revoked" => true} = signed_in(owner) |> delete(papi(ws) <> "/invites") |> ok!()
      assert answer(guest() |> get("/papi/invites/#{token}")) == unknown
      assert answer(guest() |> get("/invite/#{token}")) == unknown_page(guest())
    end

    test "an expired link is the unknown answer", %{ws: ws, owner: owner} do
      {token, _} = invite!(ws, owner)
      Repo.query!("UPDATE invites SET expires_at = now() - interval '1 second'", [])
      assert answer(guest() |> get("/papi/invites/#{token}")) == unknown_json()
    end

    test "joining is a POST, makes a member (never an owner), and records who invited", ctx do
      {token, _} = invite!(ctx.ws, ctx.owner)
      newcomer = account("new")
      second = account("two")

      # a GET never joins
      signed_in(newcomer) |> get("/invite/#{token}")
      signed_in(newcomer) |> get("/papi/invites/#{token}")
      assert role_in(ctx.ws, newcomer) == nil

      assert %{"workspace" => %{"slug" => slug, "role" => "member"}} =
               signed_in(newcomer) |> post("/papi/invites/#{token}/accept", %{}) |> ok!()

      assert slug == ctx.ws.slug
      # many people, one link
      signed_in(second) |> post("/papi/invites/#{token}/accept", %{}) |> ok!()

      %{"members" => members} = person_get(ctx.ws, ctx.member, "/members") |> ok!()
      joined = Enum.find(members, &(&1["id"] == newcomer.id))
      assert joined["role"] == "member"
      assert joined["invited_by"] == %{"id" => ctx.owner.id, "name" => ctx.owner.name}
      assert is_integer(joined["joined_at_ms"])

      # an owner who opens the link stays an owner
      assert %{"workspace" => %{"role" => "owner"}} =
               signed_in(ctx.owner) |> post("/papi/invites/#{token}/accept", %{}) |> ok!()

      %{"events" => events} = person_get(ctx.ws, ctx.owner, "/members/events") |> ok!()
      assert Enum.count(events, &(&1["kind"] == "joined")) == 2
    end

    test "a signed-out person is told to sign in first", %{ws: ws, owner: owner} do
      {token, _} = invite!(ws, owner)
      assert {401, "signed_out"} = refused(guest() |> post("/papi/invites/#{token}/accept", %{}))
    end

    test "with forgery protection on, a stranger at a wrong link meets the unknown answer, never a 403" do
      conn = Plug.Conn.put_private(guest(), :plug_skip_csrf_protection, false)
      assert answer(conn |> post("/papi/invites/inv_nothing/accept", %{})) == unknown_json()
    end
  end

  describe "removing and leaving" do
    test "an owner removes a member: at once they meet the unknown answer everywhere here", ctx do
      thread = person_thread(ctx.ws, ctx.owner)
      assert %{"removed" => id} = signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{ctx.member.id}") |> ok!()
      assert id == ctx.member.id
      assert role_in(ctx.ws, ctx.member) == nil

      for path <- ["/", "/threads/#{thread}", "/members", "/releases"],
          do: assert(unknown?(person_get(ctx.ws, ctx.member, path)), path)

      assert signed_in(ctx.member) |> get("/w/#{ctx.ws.slug}") |> Map.get(:status) == 404

      %{"events" => [event | _]} = person_get(ctx.ws, ctx.owner, "/members/events") |> ok!()
      assert event["kind"] == "removed" and event["user"]["id"] == ctx.member.id and event["by"]["id"] == ctx.owner.id
      assert event["from_role"] == "member" and event["to_role"] == nil
    end

    test "removal revokes that person's builder keys here", ctx do
      key = Aveline.Agents.new_key()

      Repo.query!(
        "INSERT INTO agents (workspace_id, kind, user_id, token_hash, suffix, inserted_at) " <>
          "VALUES ($1::text::uuid, 'builder', $2::text::uuid, $3, $4, now())",
        [ctx.ws.id, ctx.member.id, Aveline.Agents.hash(key), Aveline.Agents.Rules.suffix(key)]
      )

      signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{ctx.member.id}") |> ok!()
      [[revoked_at]] = Repo.query!("SELECT revoked_at FROM agents WHERE kind = 'builder'", []).rows
      assert revoked_at
      assert unknown?(agent_get(ctx.ws, key, "/whoami"))
    end

    test "a member cannot remove anyone; an id that names nobody here is unknown", ctx do
      assert unknown?(signed_in(ctx.member) |> delete(papi(ctx.ws) <> "/members/#{ctx.owner.id}"))
      stranger = account("str")
      assert unknown?(signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{stranger.id}"))
      assert unknown?(signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/not-a-uuid"))
    end

    test "anyone may leave; the last owner may not", ctx do
      assert %{"left" => true} = person_post(ctx.ws, ctx.member, "/leave") |> ok!()
      assert role_in(ctx.ws, ctx.member) == nil
      assert {409, "last_owner"} = refused(person_post(ctx.ws, ctx.owner, "/leave"))
      assert role_in(ctx.ws, ctx.owner) == "owner"
      assert {409, "last_owner"} = refused(signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{ctx.owner.id}"))
    end
  end

  describe "owners" do
    test "an owner promotes a member and demotes an owner; never the last", ctx do
      assert %{"member" => %{"role" => "owner"}, "changed" => true} =
               person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "owner"}) |> ok!()

      assert %{"changed" => false} =
               person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "owner"}) |> ok!()

      # now two owners: the first may step down
      assert %{"member" => %{"role" => "member"}} =
               person_post(ctx.ws, ctx.member, "/members/#{ctx.owner.id}/role", %{"role" => "member"}) |> ok!()

      # and the one left may not
      assert {409, "last_owner"} =
               refused(person_post(ctx.ws, ctx.member, "/members/#{ctx.member.id}/role", %{"role" => "member"}))

      assert {422, "validation_failed"} =
               refused(person_post(ctx.ws, ctx.member, "/members/#{ctx.owner.id}/role", %{"role" => "admin"}))

      %{"events" => events} = person_get(ctx.ws, ctx.member, "/members/events") |> ok!()

      assert Enum.map(events, &{&1["kind"], &1["from_role"], &1["to_role"]}) |> Enum.sort() ==
               Enum.sort([{"promoted", "member", "owner"}, {"demoted", "owner", "member"}])
    end

    test "a member at the role door is the unknown answer", ctx do
      assert unknown?(person_post(ctx.ws, ctx.member, "/members/#{ctx.member.id}/role", %{"role" => "owner"}))
      assert role_in(ctx.ws, ctx.member) == "member"
    end

    test "two owners demoting each other at once: exactly one lands, an owner remains", ctx do
      for _ <- 1..5 do
        member!(ctx.ws, ctx.owner, "owner")
        member!(ctx.ws, ctx.member, "owner")

        answers =
          [{ctx.owner, ctx.member}, {ctx.member, ctx.owner}]
          |> Enum.map(fn {actor, target} ->
            Task.async(fn ->
              person_post(ctx.ws, actor, "/members/#{target.id}/role", %{"role" => "member"}).status
            end)
          end)
          |> Enum.map(&Task.await/1)

        # The loser either hits the last-owner rule (409) or, already
        # demoted, is no owner any more (the unknown answer).
        assert Enum.count(answers, &(&1 == 200)) == 1
        assert Enum.count([role_in(ctx.ws, ctx.owner), role_in(ctx.ws, ctx.member)], &(&1 == "owner")) == 1
      end
    end

    test "a demoted owner's tap on a card is refused, though the card was loaded before", ctx do
      member!(ctx.ws, ctx.member, "owner")
      key = deployer(ctx.ws)

      card =
        card(ctx.ws, key, thread(ctx.ws, key), "deploy-" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower))

      # the soon-demoted owner's page has the card and its buttons...
      person_get(ctx.ws, ctx.member, "/") |> ok!()

      person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "member"}) |> ok!()

      # ...and the tap after the demotion is an owner's door no more
      assert unknown?(person_post(ctx.ws, ctx.member, "/messages/#{card}/answer", %{"answer" => "approve"}))
      %{"approval" => facts} = agent_get(ctx.ws, key, "/approvals/#{card}") |> ok!()
      assert facts["state"] == "pending"

      # and the card rules read the role at the tap, not at the door
      refute Aveline.Chat.Store.Cards.answer(ctx.ws.scope, card, "approved", ctx.member.id)
    end
  end

  describe "an owner of another workspace" do
    test "cannot invite into, remove from, or promote in this one", ctx do
      other = account("oth")
      _theirs = workspace(other, "theirs")
      unknown = unknown_json()

      for conn <- [
            person_post(ctx.ws, other, "/invites"),
            person_get(ctx.ws, other, "/invites"),
            signed_in(other) |> delete(papi(ctx.ws) <> "/members/#{ctx.member.id}"),
            person_post(ctx.ws, other, "/members/#{ctx.member.id}/role", %{"role" => "owner"}),
            person_post(ctx.ws, other, "/leave"),
            person_get(ctx.ws, other, "/members/events")
          ] do
        assert answer(conn) == unknown
      end

      assert role_in(ctx.ws, ctx.member) == "member"
    end
  end

  describe "who is here, live" do
    test "every open page is told of a join, a role, a removal and a leave, and not of what changed nothing", ctx do
      topic = "w:" <> ctx.ws.id <> ":lobby"

      told = %Phoenix.Socket.Broadcast{
        topic: topic,
        event: "activity",
        payload: %{"kind" => "members", "thread_id" => 0}
      }

      AvelineWeb.Endpoint.subscribe(topic)
      {token, _} = invite!(ctx.ws, ctx.owner)
      new = account("new")

      signed_in(new) |> post("/papi/invites/#{token}/accept", %{}) |> ok!()
      assert_received ^told
      signed_in(new) |> post("/papi/invites/#{token}/accept", %{}) |> ok!()
      refute_received %{payload: %{"kind" => "members"}}

      person_post(ctx.ws, ctx.owner, "/members/#{new.id}/role", %{"role" => "owner"}) |> ok!()
      assert_received ^told
      person_post(ctx.ws, ctx.owner, "/members/#{new.id}/role", %{"role" => "owner"}) |> ok!()
      refute_received %{payload: %{"kind" => "members"}}

      signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{new.id}") |> ok!()
      assert_received ^told

      person_post(ctx.ws, ctx.member, "/leave") |> ok!()
      assert_received ^told
      assert unknown?(person_post(ctx.ws, ctx.member, "/leave"))
      refute_received %{payload: %{"kind" => "members"}}
    end

    test "a rename is told wherever they are, and nowhere else; the same name, and a refused one, to nobody", ctx do
      second = workspace(ctx.member, "second")
      apart = workspace(ctx.owner, "apart")
      [here, there, elsewhere] = for ws <- [ctx.ws, second, apart], do: "w:" <> ws.id <> ":lobby"
      for topic <- [here, there, elsewhere], do: AvelineWeb.Endpoint.subscribe(topic)
      rename = fn name -> signed_in(ctx.member) |> post("/papi/me/username", %{"username" => name}) end

      rename.("wren_renamed") |> ok!()
      assert_received %{topic: ^here, payload: %{"kind" => "members", "thread_id" => 0}}
      assert_received %{topic: ^there, payload: %{"kind" => "members"}}
      refute_received %{event: "activity"}
      %{"people" => people} = person_get(ctx.ws, ctx.owner, "/") |> ok!()
      assert Enum.find(people, &(&1["id"] == ctx.member.id))["name"] == "wren_renamed"

      rename.("wren_renamed") |> ok!()
      assert rename.("ab").status == 422
      refute_received %{event: "activity"}

      # Ten a minute are told; a name past that is taken all the same.
      for n <- 1..10, do: rename.("wren_#{n}") |> ok!()
      for _ <- 1..9, do: assert_received(%{topic: ^here, event: "activity"})
      refute_received %{topic: ^here, event: "activity"}
    end
  end
end
