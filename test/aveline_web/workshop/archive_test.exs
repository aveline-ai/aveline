defmodule AvelineWeb.Workshop.ArchiveTest do
  @moduledoc """
  Archived threads over HTTP (docs/workshop.md, "The list"): the open list
  leaves them out, `?archived=1` lists only them and `?archived=all` both
  together; whoever may archive a thread may un-archive it; a message into
  an archived thread leaves it archived; a card waiting in one still pins
  on the owner's open list; for anyone without a role both doors are the
  unknown answer.

  Ported from the Workshop's `Workshop.Web.ArchiveTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  defp ids(conn, path) do
    conn
    |> recycle()
    |> get(path)
    |> json_response(200)
    |> Map.get("threads")
    |> Enum.map(& &1["id"])
  end

  test "archived threads leave the open list and are the archived list; un-archiving brings one back" do
    owner_user = account("owner")
    maker_user = account("member")
    owner = signed_in(owner_user)
    maker = signed_in(maker_user)
    other = signed_in(account("member"))
    open = WStore.create_thread("Open", owner_user.id)
    old = WStore.create_thread("Old", maker_user.id)

    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
    assert maker |> post("/papi/workshop/threads/#{old.id}/archive") |> response(200)
    assert_receive %Phoenix.Socket.Broadcast{event: "activity", payload: %{"kind" => "archived"}}
    assert ids(owner, "/papi/workshop") == [open.id]
    archived = owner |> recycle() |> get("/papi/workshop?archived=1") |> json_response(200)
    assert archived["archived"] == true
    assert Enum.map(archived["threads"], &{&1["id"], &1["archived"]}) == [{old.id, true}]

    page = owner |> recycle() |> get("/papi/workshop/threads/#{old.id}") |> json_response(200)
    assert page["thread"]["archived"] == true

    assert owner
           |> recycle()
           |> post("/papi/workshop/threads/#{old.id}/messages", %{"text" => "Still here."})
           |> response(200)

    assert ids(owner, "/papi/workshop?archived=1") == [old.id]
    refute old.id in ids(owner, "/papi/workshop")

    assert other |> post("/papi/workshop/threads/#{old.id}/unarchive") |> response(404)
    assert ids(owner, "/papi/workshop?archived=1") == [old.id]

    back =
      maker
      |> recycle()
      |> post("/papi/workshop/threads/#{old.id}/unarchive")
      |> json_response(200)

    assert back["thread"]["archived"] == false

    assert_receive %Phoenix.Socket.Broadcast{
      payload: %{"kind" => "unarchived", "thread_id" => id}
    }

    assert id == old.id
    assert old.id in ids(owner, "/papi/workshop")
    assert ids(owner, "/papi/workshop?archived=1") == []

    assert other |> recycle() |> post("/papi/workshop/threads/#{old.id}/archive") |> response(404)
    assert maker |> recycle() |> post("/papi/workshop/threads/#{old.id}/archive") |> response(200)

    assert owner
           |> recycle()
           |> post("/papi/workshop/threads/#{old.id}/unarchive")
           |> response(200)
  end

  test "a card waiting in an archived thread still pins on the owner's open list" do
    owner_user = account("owner")
    thread = WStore.create_thread("Ship it", owner_user.id)
    card(thread.id, "deploy-archived")
    :ok = WStore.archive_thread(thread.id)
    listed = owner_user |> signed_in() |> get("/papi/workshop") |> json_response(200)

    assert [%{"needs_you" => true, "archived" => true}] =
             Enum.filter(listed["threads"], &(&1["id"] == thread.id))
  end

  defp at(thread, seconds_ago) do
    Repo.query!(
      "UPDATE threads SET last_message_at = (now() AT TIME ZONE 'UTC') - make_interval(secs => $2::int) WHERE id = $1",
      [thread.id, seconds_ago]
    )
  end

  test "?archived=all: the open and the archived threads in one list by activity, pins first, paged" do
    owner_user = account("owner")
    owner = signed_in(owner_user)
    member = signed_in(account("member"))

    threads =
      for n <- 1..34 do
        thread = WStore.create_thread("T#{n}", owner_user.id)
        at(thread, 1000 - n)
        if rem(n, 3) == 0, do: :ok = WStore.archive_thread(thread.id)
        thread
      end

    newest_first = threads |> Enum.reverse() |> Enum.map(& &1.id)

    page = member |> get("/papi/workshop?archived=all") |> json_response(200)
    assert page["archived"] == "all"
    assert Enum.map(page["threads"], & &1["id"]) == Enum.take(newest_first, 30)
    kinds = page["threads"] |> Enum.map(& &1["archived"]) |> Enum.uniq() |> Enum.sort()
    assert kinds == [false, true]
    assert is_binary(page["more"])

    rest =
      member
      |> recycle()
      |> get("/papi/workshop?archived=all&before=#{page["more"]}")
      |> json_response(200)

    assert Enum.map(rest["threads"], & &1["id"]) == Enum.drop(newest_first, 30)
    assert rest["more"] == nil

    {archived, open} =
      threads |> Enum.with_index(1) |> Enum.split_with(fn {_, n} -> rem(n, 3) == 0 end)

    assert Enum.sort(ids(member, "/papi/workshop")) ==
             open |> Enum.map(fn {t, _} -> t.id end) |> Enum.sort()

    assert Enum.sort(ids(member, "/papi/workshop?archived=1")) ==
             archived |> Enum.map(fn {t, _} -> t.id end) |> Enum.sort()

    [{oldest_archived, 3} | _] = archived
    card(oldest_archived.id, "deploy-all")
    at(oldest_archived, 5000)

    first = owner |> get("/papi/workshop?archived=all") |> json_response(200)
    [pin | others] = first["threads"]
    assert {pin["id"], pin["needs_you"], pin["archived"]} == {oldest_archived.id, true, true}
    refute oldest_archived.id in Enum.map(others, & &1["id"])

    later =
      owner
      |> recycle()
      |> get("/papi/workshop?archived=all&before=#{first["more"]}")
      |> json_response(200)

    refute oldest_archived.id in Enum.map(later["threads"], & &1["id"])
    all_ids = Enum.map(first["threads"] ++ later["threads"], & &1["id"])
    assert Enum.sort(all_ids) == Enum.sort(Enum.map(threads, & &1.id))
  end

  test "for anyone without a role, both doors are the unknown answer" do
    owner_user = account("owner")
    thread = WStore.create_thread("Old", owner_user.id)
    :ok = WStore.archive_thread(thread.id)

    for conn <- [guest(), signed_in(account(nil))] do
      for {m, p} <- [
            {:get, "/papi/workshop?archived=1"},
            {:get, "/papi/workshop?archived=all"},
            {:post, "/papi/workshop/threads/#{thread.id}/unarchive"}
          ] do
        assert {:unknown, 404} ==
                 unknown_answer(fn ->
                   if m == :get,
                     do: conn |> recycle() |> get(p),
                     else: conn |> recycle() |> post(p)
                 end)
      end
    end

    [[archived?]] =
      Repo.query!("SELECT archived_at IS NOT NULL FROM threads WHERE id = $1", [
        thread.id
      ]).rows

    assert archived?
  end
end
