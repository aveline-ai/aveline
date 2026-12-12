defmodule AvelineWeb.Chat.AgentDoorHardeningTest do
  @moduledoc """
  The tenancy review's list (docs/agents.md, docs/api.md):

    * N1: the agent door looks a key up before it spends anything; only a
      failed lookup spends its address's minute, so a flood of wrong keys
      from one address (every request, behind a proxy with no
      CLIENT_IP_HEADER) never shuts out a valid key; a valid key over its
      own minute is told 429 with `retry-after`;
    * N4: the doors do the same database work for a slug that names
      nothing as for one that exists, so time does not say which exist;
    * N5: of two spends (or answers, or withdrawals) of one card at once,
      exactly one lands.
  """
  use AvelineWeb.ChatCase, async: false

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("ann")
    ws = workspace(owner)
    %{owner: owner, ws: ws, key: deployer(ws)}
  end

  defp fresh_ref, do: "deploy-" <> Base.encode16(:crypto.strong_rand_bytes(20), case: :lower)

  # A key of the minted shape that no agent has (so it is looked up).
  defp wrong_key, do: "wsa_" <> Base.url_encode64(:crypto.strong_rand_bytes(32), padding: false)

  describe "N1: the agent door's budgets" do
    @tag :slow
    test "500 wrong keys from one address, then a valid key gets in", %{ws: ws, key: key} do
      for _ <- 1..500, do: assert(unknown?(agent_get(ws, wrong_key(), "/inbox?after=0")))
      assert %{"messages" => _} = agent_get(ws, key, "/inbox?after=0") |> ok!()
    end

    test "a wrong key past its address's minute is still the byte-equal unknown answer", %{ws: ws} do
      for _ <- 1..241, do: agent_get(ws, wrong_key(), "/inbox?after=0")
      assert unknown?(agent_get(ws, wrong_key(), "/inbox?after=0"))
      assert unknown?(agent_get(%{ws | slug: "no-such-workspace"}, wrong_key(), "/inbox?after=0"))
    end

    @tag :slow
    test "a valid key over its own minute is told to slow down: 429 with retry-after", %{ws: ws, key: key} do
      for _ <- 1..240, do: ok!(agent_get(ws, key, "/inbox?after=0"))
      over = agent_get(ws, key, "/inbox?after=0")
      assert {429, "rate_limited"} = refused(over)
      assert [retry] = Plug.Conn.get_resp_header(over, "retry-after")
      assert String.to_integer(retry) >= 1
      assert Jason.decode!(over.resp_body)["error"]["message"] =~ "Slow down"
    end

    @tag :slow
    test "the docs doors share the key's minute: over it, 429 with retry-after", %{ws: ws, key: key} do
      for _ <- 1..240, do: ok!(agent_get(ws, key, "/docs"))
      over = agent_get(ws, key, "/doc-tags")
      assert {429, "rate_limited"} = refused(over)
      assert [_] = Plug.Conn.get_resp_header(over, "retry-after")
    end
  end

  describe "N4: the same database work whether a slug names something or not" do
    defp queries(fun) do
      parent = self()
      id = {__MODULE__, make_ref()}

      :telemetry.attach(
        id,
        [:aveline, :repo, :query],
        fn _, _, _, _ -> if self() == parent, do: send(parent, :query) end,
        nil
      )

      try do
        fun.()
        count(0)
      after
        :telemetry.detach(id)
      end
    end

    defp count(n) do
      receive do
        :query -> count(n + 1)
      after
        0 -> n
      end
    end

    test "the agent door: a missing slug, a wrong key, no key", %{ws: ws} do
      missing = queries(fn -> agent_get(%{ws | slug: "no-such-workspace"}, wrong_key(), "/inbox?after=0") end)
      wrong = queries(fn -> agent_get(ws, wrong_key(), "/inbox?after=0") end)

      none =
        queries(fn ->
          Phoenix.ConnTest.dispatch(guest(), AvelineWeb.Endpoint, :get, api(ws) <> "/inbox?after=0", nil)
        end)

      # A well-shaped key: one indexed read, slug or no slug. No key: none.
      assert missing == 1
      assert wrong == 1
      assert none == 0
      malformed = queries(fn -> agent_get(ws, "wsa_short", "/inbox?after=0") end)
      assert malformed == 0
    end

    test "the docs doors are the same agent door: every docs path does the same work for a stranger", %{ws: ws} do
      for path <- ["/docs", "/docs/orientation", "/doc-tags", "/doc-views", "/doc-questions?q=x", "/orientation"] do
        missing = queries(fn -> agent_get(%{ws | slug: "no-such-workspace"}, wrong_key(), path) end)
        wrong = queries(fn -> agent_get(ws, wrong_key(), path) end)
        none = queries(fn -> Phoenix.ConnTest.dispatch(guest(), AvelineWeb.Endpoint, :get, api(ws) <> path, nil) end)
        assert missing == 1 and wrong == 1 and none == 0, path
      end
    end

    test "the docs doors for people: a missing slug and a non-member do the same work", %{ws: ws} do
      outsider = account("out")

      for path <- ["/docs", "/docs/orientation", "/doc-tags", "/docs-board?view=x"] do
        hidden = queries(fn -> Phoenix.ConnTest.get(signed_in(outsider), papi(ws) <> path) end)

        missing =
          queries(fn -> Phoenix.ConnTest.get(signed_in(outsider), "/papi/workspaces/no-such-workspace" <> path) end)

        assert hidden == missing, path
      end
    end

    test "the workspace door: a missing slug and a non-member, for JSON and pages", %{ws: ws} do
      outsider = account("out")

      for path <- [papi(ws), "/w/" <> ws.slug] do
        missing_path = String.replace(path, ws.slug, "no-such-workspace")
        hidden = queries(fn -> Phoenix.ConnTest.get(signed_in(outsider), path) end)
        missing = queries(fn -> Phoenix.ConnTest.get(signed_in(outsider), missing_path) end)
        assert hidden == missing, path

        stranger = queries(fn -> Phoenix.ConnTest.get(guest(), path) end)
        stranger_missing = queries(fn -> Phoenix.ConnTest.get(guest(), missing_path) end)
        assert stranger == stranger_missing, path
      end
    end
  end

  describe "N5: one card, one write, however many at once" do
    defp approved_card(ws, owner, key) do
      card_id = card(ws, key, thread(ws, key), fresh_ref())
      person_post(ws, owner, "/messages/#{card_id}/answer", %{"answer" => "approve"}) |> ok!()
      card_id
    end

    defp at_once(n, fun), do: Aveline.Concurrently.run(List.duplicate(fun, n))

    test "two spends of one approved card at once: exactly one succeeds, the other is spent", %{
      ws: ws,
      owner: owner,
      key: key
    } do
      for _ <- 1..5 do
        card_id = approved_card(ws, owner, key)
        answers = at_once(2, fn -> agent_post(ws, key, "/approvals/#{card_id}/spend", %{}).status end)
        assert Enum.sort(answers) == [200, 409]
      end
    end

    test "a second spend later is spent too, and the card keeps its first time", %{ws: ws, owner: owner, key: key} do
      card_id = approved_card(ws, owner, key)
      %{"approval" => %{"spent_at_ms" => at}} = agent_post(ws, key, "/approvals/#{card_id}/spend", %{}) |> ok!()
      assert {409, "spent"} = refused(agent_post(ws, key, "/approvals/#{card_id}/spend", %{}))
      assert %{"approval" => %{"spent_at_ms" => ^at}} = agent_get(ws, key, "/approvals/#{card_id}") |> ok!()
    end

    test "two owners' taps at once: exactly one answers the card", %{ws: ws, owner: owner, key: key} do
      other = member!(ws, account("bob"), "owner")

      for _ <- 1..5 do
        card_id = card(ws, key, thread(ws, key), fresh_ref())

        answers =
          [owner, other]
          |> Enum.map(fn who ->
            fn -> person_post(ws, who, "/messages/#{card_id}/answer", %{"answer" => "approve"}).status end
          end)
          |> Aveline.Concurrently.run()

        assert Enum.sort(answers) == [200, 409]
      end
    end

    test "two withdrawals at once: the card is withdrawn by exactly one write", %{ws: ws, key: key} do
      for _ <- 1..5 do
        card_id = card(ws, key, thread(ws, key), fresh_ref())
        wrote = at_once(2, fn -> Aveline.Chat.Store.Cards.withdraw(ws.scope, card_id) end)
        assert Enum.sort(wrote) == [false, true]
      end
    end

    test "a withdrawal and a tap at once: exactly one lands", %{ws: ws, owner: owner, key: key} do
      for _ <- 1..5 do
        card_id = card(ws, key, thread(ws, key), fresh_ref())

        wrote =
          Aveline.Concurrently.run([
            fn -> Aveline.Chat.Store.Cards.answer(ws.scope, card_id, "approved", owner.id) end,
            fn -> Aveline.Chat.Store.Cards.withdraw(ws.scope, card_id) end
          ])

        assert Enum.sort(wrote) == [false, true]
      end
    end
  end
end
