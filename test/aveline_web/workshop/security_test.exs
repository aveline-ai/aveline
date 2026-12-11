defmodule AvelineWeb.Workshop.SecurityTest do
  @moduledoc """
  The Workshop's security model over HTTP and the socket (docs/workshop.md,
  "The security model"):

  - the owner's answer to a card needs the page's CSRF token: without it
    the write is refused and the card stays pending;
  - a signed-out session of an account that holds a role (v2 has no
    read-only view; a session the instance names no reader for is the
    nearest: revoked) sees no workspace anywhere: every door the unknown
    answer, and the socket does not connect;
  - no key, a key of the wrong shape, or a key that names nothing: the
    agent API is the unknown answer.

  Ported from the Workshop's `Workshop.Web.SecurityTest`; dropped: the
  `WORKSHOP_AGENT_TOKEN` and dev-token tests (v2 has no configured token:
  every agent key is minted, docs/agents.md).
  """
  use AvelineWeb.WorkshopCase, async: false

  require Phoenix.ChannelTest

  defp refused?(fun), do: match?({:unknown, 404}, unknown_answer(fun))

  defp state(card_id) do
    [[state]] =
      Repo.query!("SELECT approval_state FROM messages WHERE id = $1", [card_id]).rows

    state
  end

  test "without the CSRF token the answer is refused and the card stays pending; with it, answered" do
    owner = account("owner")
    thread = WStore.create_thread("Ship", owner.id)
    c = card(thread.id, "deploy-csrf#{System.unique_integer([:positive])}")

    {conn, _token} = page(owner)
    refused = conn |> post("/papi/workshop/messages/#{c.id}/answer", %{"answer" => "approve"})
    assert json_response(refused, 403)["error"]["code"] == "csrf"
    assert state(c.id) == "pending"

    # A token that is not this session's is no better.
    {other, _} = page(owner)

    assert other
           |> put_req_header("x-csrf-token", "not-the-token")
           |> post("/papi/workshop/messages/#{c.id}/answer", %{"answer" => "approve"})
           |> json_response(403)

    assert state(c.id) == "pending"

    {conn, token} = page(owner)

    answered =
      conn
      |> put_req_header("x-csrf-token", token)
      |> post("/papi/workshop/messages/#{c.id}/answer", %{"answer" => "approve"})
      |> json_response(200)

    assert answered["card"]["card"]["state"] == "approved"
    assert state(c.id) == "approved"
  end

  test "a stranger is the unknown answer before forgery protection, never a 403" do
    {conn, _} = page(account(nil))

    assert refused?(fn ->
             conn |> post("/papi/workshop/messages/1/answer", %{"answer" => "approve"})
           end)

    assert refused?(fn ->
             guest()
             |> put_private(:plug_skip_csrf_protection, false)
             |> post("/papi/workshop/threads", %{"text" => "x"})
           end)
  end

  describe "a signed-out session of a role-holder" do
    setup do
      target = account("owner")
      thread = WStore.create_thread("Private", target.id)
      c = card(thread.id, "deploy-view#{System.unique_integer([:positive])}")
      viewing = signed_in(target)
      sign_out(viewing)
      %{viewing: viewing, thread: thread, card: c, target: target}
    end

    test "every Workshop door answers the unknown answer", ctx do
      %{viewing: viewing, thread: thread, card: c} = ctx

      doors = [
        {:get, "/papi/workshop"},
        {:get, "/papi/workshop?before=1_1"},
        {:get, "/papi/workshop?archived=all"},
        {:get, "/papi/workshop/threads/#{thread.id}"},
        {:post, "/papi/workshop/threads"},
        {:post, "/papi/workshop/threads/#{thread.id}/messages"},
        {:post, "/papi/workshop/threads/#{thread.id}/title"},
        {:post, "/papi/workshop/threads/#{thread.id}/archive"},
        {:post, "/papi/workshop/threads/#{thread.id}/unarchive"},
        {:post, "/papi/workshop/threads/#{thread.id}/read"},
        {:post, "/papi/workshop/threads/#{thread.id}/pin"},
        {:post, "/papi/workshop/threads/#{thread.id}/unpin"},
        {:post, "/papi/workshop/messages/#{c.id}/answer"},
        {:get, "/papi/workshop/files/1"},
        {:get, "/papi/workshop/releases"},
        {:get, "/papi/workshop/agents"},
        {:post, "/papi/workshop/agents/mine"},
        {:post, "/papi/workshop/agents/requests"},
        {:post, "/papi/workshop/agents/reveal"},
        {:post, "/papi/workshop/agents/route"},
        {:post, "/papi/workshop/threads/#{thread.id}/agent"}
      ]

      for {method, path} <- doors do
        conn = recycle(viewing)

        assert refused?(fn ->
                 case method do
                   :get ->
                     get(conn, path)

                   :post ->
                     post(conn, path, %{"text" => "x", "answer" => "approve", "title" => "x"})
                 end
               end),
               "#{method} #{path}"
      end

      assert refused?(fn -> get(recycle(viewing), "/workshop") end)
      assert refused?(fn -> get(recycle(viewing), "#{page_base()}/t/#{thread.id}") end)
      assert state(c.id) == "pending"
    end

    test "the socket does not connect", ctx do
      viewing = ctx.viewing
      session = viewing.private[:plug_session]

      assert Phoenix.ChannelTest.connect(AvelineWeb.UserSocket, %{}, connect_info: %{session: session}) ==
               :error
    end
  end

  describe "the agent API" do
    test "no key, a key of another shape, a key that names nothing: the unknown answer" do
      for t <- ["dev-only-fake-token-not-a-secret", String.duplicate("a", 64), "", Aveline.Agents.new_key()] do
        assert refused?(fn -> agent(guest(), t) |> get("/papi/workshop/agent/threads") end)
      end

      assert refused?(fn -> guest() |> get("/papi/workshop/agent/inbox?after=0") end)
      assert agent(guest(), token()) |> get("/papi/workshop/agent/threads") |> json_response(200)
    end

    test "the config names no agent key" do
      for file <- Path.wildcard("config/*.exs") do
        refute File.read!(file) =~ "wsa_", file
      end
    end
  end
end
