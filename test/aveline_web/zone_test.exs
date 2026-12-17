defmodule AvelineWeb.ZoneTest do
  @moduledoc """
  A person's time zone through its doors (docs/api.md, "A person's time
  zone"): their own browser says it, and it is kept on the account; who is
  told it (the people of a workspace they are in now) and who is not
  (anyone else, an agent, a page's HTML, the log); its shape and its hour;
  and that a change is told once, and no change is told at all.
  """
  use AvelineWeb.ChatCase, async: false

  import ExUnit.CaptureLog

  setup do
    Aveline.Chat.Limiter.reset()
    ann = account("ann")
    ben = account("ben")
    ws = workspace(ann, "lantern")
    member!(ws, ben, "member")
    %{ann: ann, ben: ben, ws: ws}
  end

  defp say(user, zone), do: signed_in(user) |> post("/papi/me/zone", %{"zone" => zone})
  defp me(user), do: (signed_in(user) |> get("/papi/me") |> ok!())["user"]

  defp seen(ws, reader, person) do
    %{"members" => members} = person_get(ws, reader, "/members") |> ok!()
    %{"people" => people} = person_get(ws, reader, "/") |> ok!()
    assert people == members
    Enum.find(members, &(&1["id"] == person.id))
  end

  test "said, it is kept on the account, and the people of their workspaces read it", ctx do
    assert me(ctx.ann)["zone"] == nil
    assert %{"zone" => nil} = seen(ctx.ws, ctx.ben, ctx.ann)

    assert say(ctx.ann, "Asia/Kolkata") |> ok!() == %{"ok" => true, "zone" => "Asia/Kolkata"}
    assert me(ctx.ann)["zone"] == "Asia/Kolkata"
    assert %{"zone" => "Asia/Kolkata"} = seen(ctx.ws, ctx.ben, ctx.ann)
    assert %{"zone" => nil} = seen(ctx.ws, ctx.ann, ctx.ben)

    # The last one said wins.
    say(ctx.ann, "Europe/Lisbon") |> ok!()
    assert %{"zone" => "Europe/Lisbon"} = seen(ctx.ws, ctx.ben, ctx.ann)

    # A rename's answer has it too.
    assert %{"user" => %{"zone" => "Europe/Lisbon"}} =
             signed_in(ctx.ann) |> post("/papi/me/username", %{"username" => ctx.ann.name <> "x"}) |> ok!()
  end

  test "an outsider, someone who left and an agent read nothing of it; the page's HTML does not carry it", ctx do
    key = deployer(ctx.ws)
    person_thread(ctx.ws, ctx.ann, "hello")
    before = for path <- ["/threads", "/inbox", "/members"], do: agent_get(ctx.ws, key, path).resp_body
    say(ctx.ann, "Asia/Kolkata") |> ok!()
    assert before == for(path <- ["/threads", "/inbox", "/members"], do: agent_get(ctx.ws, key, path).resp_body)
    refute Enum.join(before) =~ ~r/zone|Kolkata/

    out = account("out")
    assert unknown?(person_get(ctx.ws, out, "/members"))
    assert unknown?(person_get(ctx.ws, out, "/"))

    for who <- [ctx.ann, ctx.ben] do
      page = signed_in(who) |> get("/w/" <> ctx.ws.slug)
      assert page.status == 200
      refute page.resp_body =~ "Kolkata"
    end

    member!(ctx.ws, ctx.ben, "owner")
    person_post(ctx.ws, ctx.ann, "/leave") |> ok!()
    assert seen(ctx.ws, ctx.ben, ctx.ann) == nil
    refute person_get(ctx.ws, ctx.ben, "/members").resp_body =~ "Kolkata"
    refute person_get(ctx.ws, ctx.ben, "/").resp_body =~ "Kolkata"
  end

  test "signed out, or no name of a zone: refused, and the one kept stays", ctx do
    assert guest() |> post("/papi/me/zone", %{"zone" => "UTC"}) |> refused() == {401, "signed_out"}
    say(ctx.ann, "Europe/Lisbon") |> ok!()

    for bad <- ["", "Europe/Lisbon\n", "+05:30", String.duplicate("a", 65), 7, nil, %{"a" => "b"}, ["UTC"]],
        do: assert(say(ctx.ann, bad) |> refused() == {422, "validation_failed"})

    assert signed_in(ctx.ann) |> post("/papi/me/zone", %{}) |> refused() == {422, "validation_failed"}
    assert me(ctx.ann)["zone"] == "Europe/Lisbon"
  end

  test "a change is told once to every workspace they are in, and no other; the same again to none", ctx do
    second = workspace(ctx.ann, "second")
    apart = workspace(ctx.ben, "apart")
    [here, there, _] = for ws <- [ctx.ws, second, apart], do: "w:" <> ws.id <> ":lobby"
    for ws <- [ctx.ws, second, apart], do: AvelineWeb.Endpoint.subscribe("w:" <> ws.id <> ":lobby")

    say(ctx.ann, "Asia/Kolkata") |> ok!()
    assert_received %{topic: ^here, payload: %{"kind" => "members", "thread_id" => 0} = payload}
    assert_received %{topic: ^there, payload: %{"kind" => "members"}}
    refute inspect(payload) =~ "Kolkata"
    refute_received %{event: "activity"}

    say(ctx.ann, "Asia/Kolkata") |> ok!()
    assert say(ctx.ann, "no zone").status == 422
    refute_received %{event: "activity"}
  end

  test "ten an hour for an account; past it the one kept stays and nobody is told", ctx do
    for n <- 1..10, do: say(ctx.ann, "Etc/GMT-#{n}") |> ok!()
    AvelineWeb.Endpoint.subscribe("w:" <> ctx.ws.id <> ":lobby")
    assert say(ctx.ann, "Europe/Lisbon") |> refused() == {429, "rate_limited"}
    refute_received %{event: "activity"}
    assert me(ctx.ann)["zone"] == "Etc/GMT-10"
    say(ctx.ben, "Europe/Lisbon") |> ok!()
  end

  test "it is not in the log", ctx do
    level = Logger.level()
    on_exit(fn -> Logger.configure(level: level) end)
    Logger.configure(level: :info)
    said = capture_log(fn -> say(ctx.ann, "Asia/Kolkata") |> ok!() end)
    refute said =~ "Kolkata"
    assert Phoenix.Logger.filter_values(%{"zone" => "Asia/Kolkata"}) == %{"zone" => "[FILTERED]"}
  end

  test "the migration adds one column that may be null, and takes its lock for a moment only" do
    source = File.read!("priv/repo/migrations/20261223000000_user_zones.exs")
    assert source =~ "SET LOCAL lock_timeout TO '5s'"
    assert source =~ "add :zone, :text\n"
    refute source =~ ~r/null: false|default:|execute|drop |create /
  end
end
