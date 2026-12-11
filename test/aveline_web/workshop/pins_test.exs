defmodule AvelineWeb.Workshop.PinsTest do
  @moduledoc """
  Personal pins (docs/workshop.md, "Pins"): a role-holder pins a thread
  for themselves; their list leads with their pins (in the list's own
  order, a waiting card's thread first among them), then the other
  threads whose card waits for an owner, then the rest. A pin counts only
  inside the list's filter, survives archiving, pages correctly, is said
  only to the reader's own lobby, and is never anyone else's or the
  agent's.

  Ported from the Workshop's `Workshop.Web.PinsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  import Phoenix.ChannelTest, except: [push: 3]

  defp l_thread(user, text) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads", %{"text" => text})
    |> json_response(200)
    |> get_in(["thread", "id"])
  end

  # Thread `id`'s activity at `ms` milliseconds after 2026, so the order is
  # known.
  defp at(id, ms) do
    Repo.query!(
      "UPDATE threads SET last_message_at = timestamp '2026-06-01' + ($2 * interval '1 millisecond') WHERE id = $1",
      [id, ms]
    )
  end

  defp pin(user, id, on \\ true) do
    user
    |> signed_in()
    |> post("/papi/workshop/threads/#{id}/#{if on, do: "pin", else: "unpin"}", %{})
  end

  defp list(user, query \\ "") do
    user |> signed_in() |> get("/papi/workshop" <> query) |> json_response(200)
  end

  defp ids(user, query \\ ""), do: Enum.map(list(user, query)["threads"], & &1["id"])

  setup do
    Repo.query!("DELETE FROM threads", [])
    :ok
  end

  test "a pin is the reader's own: their list leads with it; nobody else's list changes" do
    owner = account("owner")
    member = account("member")
    a = l_thread(owner, "A")
    b = l_thread(owner, "B")
    c = l_thread(owner, "C")
    at(a, 1)
    at(b, 2)
    at(c, 3)

    assert ids(member) == [c, b, a]
    assert %{"thread_id" => ^a, "pinned" => true} = json_response(pin(owner, a), 200)

    assert ids(owner) == [a, c, b]
    assert Enum.map(list(owner)["threads"], & &1["pinned"]) == [true, false, false]
    assert ids(member) == [c, b, a]
    refute Enum.any?(list(member)["threads"], & &1["pinned"])

    shown = fn user ->
      user |> signed_in() |> get("/papi/workshop/threads/#{a}") |> json_response(200)
    end

    assert shown.(owner)["pinned"] == true
    assert shown.(member)["pinned"] == false

    # Twice is once; unpinned, back in its place.
    assert json_response(pin(owner, a), 200)["pinned"]
    assert ids(owner) == [a, c, b]
    assert json_response(pin(owner, a, false), 200)["pinned"] == false
    assert ids(owner) == [c, b, a]
  end

  test "pins among themselves in the list's order; a waiting card's leads, then the other waiting cards, then the rest" do
    owner = account("owner")
    [a, b, c, d, e] = for n <- 1..5, do: l_thread(owner, "T#{n}")
    for {id, ms} <- Enum.zip([a, b, c, d, e], 1..5), do: at(id, ms)

    pin(owner, a)
    pin(owner, c)
    pin(owner, b)
    assert ids(owner) == [c, b, a, e, d]

    # A card waiting in a pinned thread (a) and in an unpinned one (d).
    card(a, "pins-a")
    card(d, "pins-d")
    at(a, 1)
    at(d, 4)
    assert ids(owner) == [a, c, b, d, e]

    # A member has no waiting cards in front: only their own pins.
    member = account("member")
    pin(member, e)
    assert ids(member) == [e, d, c, b, a]
  end

  test "the filter wins: an archived pin is hidden from the open list and leads where archived threads show" do
    owner = account("owner")
    [a, b, c] = for n <- 1..3, do: l_thread(owner, "T#{n}")
    for {id, ms} <- Enum.zip([a, b, c], 1..3), do: at(id, ms)

    pin(owner, a)
    owner |> signed_in() |> post("/papi/workshop/threads/#{a}/archive", %{}) |> json_response(200)

    assert ids(owner) == [c, b]
    assert ids(owner, "?archived=all") == [a, c, b]
    assert ids(owner, "?archived=1") == [a]
    assert hd(list(owner, "?archived=all")["threads"])["pinned"]

    # The pin outlives the archive: unarchived, it leads again.
    owner
    |> signed_in()
    |> post("/papi/workshop/threads/#{a}/unarchive", %{})
    |> json_response(200)

    at(a, 1)
    assert ids(owner) == [a, c, b]
  end

  test "paging: every thread once, pins first; a pin moved between pages never repeats a page's thread" do
    owner = account("owner")
    # Made by the store: past a person's minute of posts.
    all = for n <- 1..65, do: WStore.create_thread("T#{n}", owner.id).id
    for {id, ms} <- Enum.zip(all, 1..65), do: at(id, ms)

    pinned = [Enum.at(all, 0), Enum.at(all, 10), Enum.at(all, 40)]
    for id <- pinned, do: pin(owner, id)

    walk = fn ->
      Stream.unfold({nil, true}, fn
        {_, false} ->
          nil

        {cursor, true} ->
          page = list(owner, if(cursor, do: "?before=#{cursor}", else: ""))
          {Enum.map(page["threads"], & &1["id"]), {page["more"], page["more"] != nil}}
      end)
      |> Enum.to_list()
    end

    pages = walk.()
    seen = List.flatten(pages)
    assert length(pages) == 3
    assert Enum.sort(seen) == Enum.sort(all)
    assert length(Enum.uniq(seen)) == length(seen)
    assert Enum.take(hd(pages), 3) == Enum.reverse(Enum.sort(pinned))
    assert hd(list(owner)["more"] |> String.split("_")) == "0"

    # Page one, then a thread it showed is pinned: page two does not show
    # it again (it is behind the cursor now).
    first = list(owner)
    shown = Enum.map(first["threads"], & &1["id"])
    moved = List.last(shown)
    pin(owner, moved)
    second = list(owner, "?before=#{first["more"]}")
    refute moved in Enum.map(second["threads"], & &1["id"])

    assert MapSet.disjoint?(
             MapSet.new(shown),
             MapSet.new(Enum.map(second["threads"], & &1["id"]))
           )

    # A two-part cursor (an older page) reads as past the pins.
    [_, us, id] = String.split(first["more"], "_")
    old = list(owner, "?before=#{us}_#{id}")
    assert old["threads"] == second["threads"]
  end

  test "the doors: a guest, an account with no role and a view are told nothing; any role-holder pins; nothing there is 404" do
    owner = account("owner")
    member = account("member")
    plain = account()
    a = l_thread(owner, "A")

    for path <- ["/papi/workshop/threads/#{a}/pin", "/papi/workshop/threads/#{a}/unpin"] do
      assert unknown_answer(fn -> guest() |> post(path, %{}) end) == {:unknown, 404}
      assert unknown_answer(fn -> plain |> signed_in() |> post(path, %{}) end) == {:unknown, 404}

      assert unknown_answer(fn -> owner |> signed_in(viewing: true) |> post(path, %{}) end) ==
               {:unknown, 404}
    end

    assert json_response(pin(member, a), 200)["pinned"]
    assert json_response(pin(owner, a), 200)["pinned"]
    assert pin(owner, 999_999).status == 404
    assert pin(owner, "nope").status == 404
  end

  test "the agent's list is the same, byte for byte, whatever anyone pins" do
    owner = account("owner")
    for n <- 1..4, do: l_thread(owner, "T#{n}")
    read = fn -> agent() |> get("/papi/workshop/agent/threads") |> response(200) end
    before = read.()
    [first | _] = Enum.map(Jason.decode!(before)["threads"], & &1["id"])
    last = List.last(Enum.map(Jason.decode!(before)["threads"], & &1["id"]))
    pin(owner, last)
    assert read.() == before
    refute before =~ "pinned"
    assert first != last
  end

  test "said only to the reader's own lobby: pinned, never an activity line or anyone else's" do
    owner = account("owner")
    member = account("member")
    a = l_thread(owner, "A")

    {:ok, _, _} =
      user_socket(owner.id)
      |> subscribe_and_join(AvelineWeb.WorkspaceChannel, lobby_topic())

    Phoenix.PubSub.subscribe(Aveline.PubSub, lobby_topic())
    bell = bell_unread(member.id)

    pin(owner, a)
    assert_push "pinned", %{"thread_id" => ^a, "pinned" => true}, 1000
    refute_receive %Phoenix.Socket.Broadcast{event: "activity"}, 200

    pin(member, a)
    refute_push "pinned", _, 200
    assert bell_unread(member.id) == bell
  end
end
