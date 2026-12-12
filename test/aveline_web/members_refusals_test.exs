defmodule AvelineWeb.MembersRefusalsTest do
  @moduledoc """
  Every refusal of the members' and invites' doors
  (`Aveline.Workspaces.MemberDoors`: members, roles, leaving, the invite
  link), its status and body byte for byte: the wire the doors spoke
  before their refusals became data (docs/api.md, "Members"). `@rendered`
  names each by the reason it is now (`Aveline.Workspaces.Refusal`); the
  doors are driven to every one that is not the unknown answer (that one
  is `AvelineWeb.Unknown`'s, pinned by the door matrix). A new reason gets
  a row here; `PRINT_REFUSALS=1` prints what the doors say now, as rows.
  """
  use AvelineWeb.ChatCase, async: false

  alias Aveline.Workspaces.MemberRefusal

  @rendered [
    {:not_found, 404, "{\"ok\":false,\"error\":{\"code\":\"not_found\",\"message\":\"Not found\"}}"},
    {{:invalid, :role}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A role is owner or member.\"}}"},
    {{:conflict, :last_owner}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"last_owner\",\"message\":\"A workspace keeps at least one owner: make someone else an owner first.\"}}"}
  ]

  setup do
    Aveline.Chat.Limiter.reset()
    owner = account("own")
    member = account("mem")
    ws = workspace(owner, "team")
    member!(ws, member, "member")
    %{owner: owner, member: member, ws: ws}
  end

  test "every reason renders exactly as the doors said it; a stranger's is the unknown answer" do
    for {reason, status, body} <- @rendered do
      assert Aveline.Chat.Json.error(MemberRefusal.render(reason)) == {status, body}, inspect(reason)
    end

    for reason <- [:not_a_member, :owners_only, :no_such_member] do
      assert MemberRefusal.render(reason) == MemberRefusal.render(:not_found)
    end

    assert MemberRefusal.render(:last_owner) == MemberRefusal.render({:conflict, :last_owner})
  end

  test "the area's lib holds no refusal sentence but its renderer's" do
    for file <- ~w(lib/aveline/workspaces/member_doors.ex lib/aveline/workspaces/member_rules.ex
                   lib/aveline/workspaces/members.ex lib/aveline_web/controllers/api/members_controller.ex
                   lib/aveline_web/controllers/api/invite_controller.ex) do
      text = File.read!(file)
      refute text =~ ~r/\{:(conflict|limited|invalid|not_found|forbidden), "/, file
      refute text =~ ~r/\{:error, "[A-Z]/, file
      refute text =~ ~r/invalid\("/, file
    end
  end

  defp bytes(conn), do: {conn.status, conn.resp_body}

  test "the doors say every refusal a request reaches, byte for byte", ctx do
    driven = [
      {{:invalid, :role},
       fn -> person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{"role" => "boss"}) end},
      {{:invalid, :role}, fn -> person_post(ctx.ws, ctx.owner, "/members/#{ctx.member.id}/role", %{}) end},
      {{:conflict, :last_owner}, fn -> person_post(ctx.ws, ctx.owner, "/leave") end},
      {{:conflict, :last_owner},
       fn -> person_post(ctx.ws, ctx.owner, "/members/#{ctx.owner.id}/role", %{"role" => "member"}) end},
      {{:conflict, :last_owner}, fn -> signed_in(ctx.owner) |> delete(papi(ctx.ws) <> "/members/#{ctx.owner.id}") end}
    ]

    rendered = Map.new(@rendered, fn {reason, status, body} -> {reason, {status, body}} end)

    for {reason, request} <- driven do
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
