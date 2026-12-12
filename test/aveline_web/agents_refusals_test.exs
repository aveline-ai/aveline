defmodule AvelineWeb.AgentsRefusalsTest do
  @moduledoc """
  Every refusal of the builder agents' doors, "My agent"
  (`Aveline.Agents.MyAgentDoors`), its status and body byte for byte: the
  wire the doors spoke before their refusals became data (docs/agents.md,
  "Builder agents"). `@rendered` names each by the reason it is now
  (`Aveline.Agents.Refusal`); the doors are driven to every one a request
  reaches (the unknown answer is `AvelineWeb.Unknown`'s, pinned by the door
  matrix), and the renderer says every one (some only a race reaches). A
  new reason gets a row here; `PRINT_REFUSALS=1` prints what the doors say
  now, as rows.
  """
  use AvelineWeb.ChatCase, async: false

  @rendered [
    {:ask_instead, 409,
     "{\"ok\":false,\"error\":{\"code\":\"ask_instead\",\"message\":\"A member asks for an agent: an owner approves it.\"}}"},
    {:owner_adds, 409,
     "{\"ok\":false,\"error\":{\"code\":\"owner_adds\",\"message\":\"An owner adds their own agent: no request needed.\"}}"},
    {:has_agent, 409,
     "{\"ok\":false,\"error\":{\"code\":\"has_agent\",\"message\":\"You have an agent: remove it first.\"}}"},
    {:request_open, 409,
     "{\"ok\":false,\"error\":{\"code\":\"request_open\",\"message\":\"You have asked already: an owner will answer.\"}}"},
    {:answered, 409,
     "{\"ok\":false,\"error\":{\"code\":\"answered\",\"message\":\"That request was answered already.\"}}"},
    {:not_approved, 409,
     "{\"ok\":false,\"error\":{\"code\":\"not_approved\",\"message\":\"No approved request to reveal.\"}}"},
    {:approver_gone, 409,
     "{\"ok\":false,\"error\":{\"code\":\"approver_gone\",\"message\":\"The owner who approved it is no longer one: ask again.\"}}"},
    {:no_agent, 409, "{\"ok\":false,\"error\":{\"code\":\"no_agent\",\"message\":\"You have no agent here.\"}}"},
    {:over_budget, 429,
     "{\"ok\":false,\"error\":{\"code\":\"agent_budget\",\"message\":\"That's enough agents for one day. Try again tomorrow.\",\"retry_after_s\":3600}}"},
    {:no_builder, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Only a thread whose starter has an agent of their own moves to that agent.\"}}"},
    {:already, 409,
     "{\"ok\":false,\"error\":{\"code\":\"already\",\"message\":\"That agent has this thread already.\"}}"},
    {:not_a_request, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a request.\"}}"},
    {:not_for_an_agent, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Nothing here is for an agent yet.\"}}"},
    {:agent_gone, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That agent is no longer there.\"}}"},
    {:not_found, 404, "{\"ok\":false,\"error\":{\"code\":\"not_found\",\"message\":\"Not found\"}}"},
    {{:rate_limited, 7}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"rate_limited\",\"message\":\"That's a lot at once. Try again in a minute.\",\"retry_after_s\":7}}"}
  ]

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    ws = workspace(owner, "ag")
    _ = deployer(ws)
    %{owner: owner, ws: ws}
  end

  test "every reason renders exactly as the doors said it; a stranger's is the unknown answer" do
    for {reason, status, body} <- @rendered do
      assert Aveline.Chat.Json.error(Aveline.Agents.Refusal.render(reason)) == {status, body}, inspect(reason)
    end

    for reason <- [:owners_only, :no_role] do
      assert Aveline.Agents.Refusal.render(reason) == Aveline.Agents.Refusal.render(:not_found)
    end
  end

  test "the area's lib holds no refusal sentence but its renderer's" do
    for file <- ~w(lib/aveline/agents/my_agent_doors.ex lib/aveline/agents/builder_rules.ex
                   lib/aveline/agents/builders.ex lib/aveline/agents/rules.ex
                   lib/aveline_web/controllers/api/my_agent_controller.ex) do
      text = File.read!(file)
      refute text =~ ~r/\{:(conflict|limited|invalid|not_found|forbidden), "/, file
      refute text =~ ~r/\{:error, "[A-Z]/, file
      refute text =~ ~r/invalid\("/, file
    end
  end

  defp bytes(conn), do: {conn.status, conn.resp_body}

  defp member(ws), do: member!(ws, account("mem"), "member")

  defp ask!(ws, member) do
    %{"request" => %{"id" => id}} = person_post(ws, member, "/agents/requests") |> ok!()
    id
  end

  test "the doors say every refusal a request reaches, byte for byte", %{ws: ws, owner: owner} do
    driven = [
      {:ask_instead, fn -> person_post(ws, member(ws), "/agents/mine") end},
      {:owner_adds, fn -> person_post(ws, owner, "/agents/requests") end},
      {:has_agent,
       fn ->
         o = member!(ws, account("o"), "owner")
         person_post(ws, o, "/agents/mine") |> ok!()
         person_post(ws, o, "/agents/mine")
       end},
      {:request_open,
       fn ->
         m = member(ws)
         _ = ask!(ws, m)
         person_post(ws, m, "/agents/requests")
       end},
      {:answered,
       fn ->
         id = ask!(ws, member(ws))
         person_post(ws, owner, "/agents/requests/#{id}/approve") |> ok!()
         person_post(ws, owner, "/agents/requests/#{id}/decline")
       end},
      {:not_approved, fn -> person_post(ws, member(ws), "/agents/reveal") end},
      {:approver_gone,
       fn ->
         m = member(ws)
         other = member!(ws, account("two"), "owner")
         id = ask!(ws, m)
         person_post(ws, other, "/agents/requests/#{id}/approve") |> ok!()
         person_post(ws, owner, "/members/#{other.id}/role", %{"role" => "member"}) |> ok!()
         person_post(ws, m, "/agents/reveal")
       end},
      {:no_agent, fn -> person_post(ws, member(ws), "/agents/mine/revoke") end},
      {:over_budget,
       fn ->
         o = member!(ws, account("b"), "owner")

         for _ <- 1..3 do
           Aveline.Chat.Limiter.reset()
           person_post(ws, o, "/agents/mine") |> ok!()
           person_post(ws, o, "/agents/mine/revoke") |> ok!()
         end

         person_post(ws, o, "/agents/mine")
       end},
      {:no_builder,
       fn ->
         m = member(ws)
         %{"thread" => %{"id" => id}} = person_post(ws, m, "/threads", %{"text" => "for main"}) |> ok!()
         person_post(ws, m, "/threads/#{id}/agent", %{"to" => "mine"})
       end},
      {:already,
       fn ->
         m = member(ws)
         %{"thread" => %{"id" => id}} = person_post(ws, m, "/threads", %{"text" => "for main"}) |> ok!()
         person_post(ws, m, "/threads/#{id}/agent", %{"to" => "main"})
       end},
      {:not_a_request, fn -> person_post(ws, owner, "/agents/route", %{"route" => "elsewhere"}) end}
    ]

    rendered = Map.new(@rendered, fn {reason, status, body} -> {reason, {status, body}} end)

    for {reason, request} <- driven do
      Aveline.Chat.Limiter.reset()
      said = bytes(request.())

      if System.get_env("PRINT_REFUSALS") == "1" do
        {status, body} = said
        IO.puts("    {#{inspect(reason)}, #{status},\n     #{inspect(body, printable_limit: :infinity)}},")
      else
        assert Map.fetch(rendered, reason) == {:ok, said}, inspect(reason)
      end
    end
  end
end
