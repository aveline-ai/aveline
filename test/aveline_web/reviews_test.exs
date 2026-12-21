defmodule AvelineWeb.ReviewsTest do
  @moduledoc """
  A person's review of a mock grid, through the routes (docs/api.md, "A
  review of a grid"): every caller at the door with the exact bytes each
  is answered; what a review may name (never another message's, another
  thread's or another workspace's); that a refused review writes nothing;
  the line the agent's inbox carries, and that every other line is the
  bytes it was; what the thread shows once the grid or its files are gone.
  The rules' own table is `test/aveline/reviews_rules_test.exs`.
  """
  use AvelineWeb.ChatCase, async: false

  @grid %{
    "variants" => ["Calm", "Bold"],
    "pages" => ["Home", "Settings"],
    "cells" => [
      %{"variant" => "Calm", "page" => "Home", "image" => 0},
      %{"variant" => "Bold", "page" => "Home", "image" => 1},
      %{"variant" => "Calm", "page" => "Settings", "image" => 2},
      %{"variant" => "Bold", "page" => "Settings", "image" => 3}
    ]
  }

  # A workspace with an owner, a member, its deployer's key, a thread and
  # a 2 by 2 grid in it: `cell.({variant, page})` is that cell's file.
  defp side(name) do
    owner = account("#{name}own")
    member = member!(workspace_of(owner, name), account("#{name}mem"), "member")
    ws = Process.get({:ws, name})
    key = deployer(ws)
    thread = thread(ws, key, "Mocks")
    {grid, cell} = grid!(ws, key, thread)
    %{ws: ws, owner: owner, member: member, key: key, thread: thread, grid: grid, cell: cell}
  end

  defp workspace_of(owner, name) do
    ws = workspace(owner, name)
    Process.put({:ws, name}, ws)
    ws
  end

  defp grid!(ws, key, thread, grid \\ @grid) do
    %{"message" => %{"id" => id}} =
      agent_post(ws, key, "/messages", %{
        "thread_id" => to_string(thread),
        "text" => "Two looks, two pages.",
        "images" => for(_ <- grid["cells"], do: png_upload()),
        "grid" => Jason.encode!(grid)
      })
      |> ok!()

    [[cells]] =
      Repo.query!("SELECT cells FROM grids WHERE workspace_id = $1::text::uuid AND message_id = $2", [ws.id, id]).rows

    files = Map.new(cells, fn c -> {{c["variant"], c["page"]}, c["file_id"]} end)
    {id, &Map.fetch!(files, &1)}
  end

  defp door(s, thread \\ nil, grid \\ nil),
    do: papi(s.ws) <> "/threads/#{thread || s.thread}/grids/#{grid || s.grid}/review"

  defp review(s, who, body), do: post(signed_in(who), door(s), body)

  defp counts do
    for table <- ~w(messages grid_reviews grid_review_items),
        do: Repo.query!("SELECT count(*) FROM #{table}", []).rows |> hd() |> hd()
  end

  defp invalid(sentence),
    do: {422, ~s({"ok":false,"error":{"code":"validation_failed","message":"#{sentence}"}})}

  defp answer(conn), do: {conn.status, conn.resp_body}

  setup do
    %{a: side("a")}
  end

  describe "a review sent" do
    test "is one message by that person in the grid's thread, carrying the review as structure", %{a: a} do
      body = %{
        "items" => [
          %{"image_id" => a.cell.({0, 0}), "picked" => true},
          %{"image_id" => a.cell.({1, 1}), "picked" => false, "note" => "Too loud for a settings page"},
          %{"image_id" => a.cell.({0, 1}), "picked" => true, "note" => "This one"}
        ],
        "comment" => "Calm, overall."
      }

      before = counts()
      %{"message" => said} = review(a, a.member, body) |> ok!()
      assert counts() == Enum.zip_with(before, [1, 1, 3], &(&1 + &2))

      assert said["thread_id"] == a.thread
      assert said["kind"] == "text"
      assert said["author"] == %{"kind" => "user", "id" => a.member.id, "name" => a.member.name, "role" => "member"}
      assert said["aside"] == false
      assert said["images"] == []

      assert said["body"] ==
               "Review of the mocks in message #{a.grid}\n" <>
                 "1. picked | variant: \"Calm\" | all 2 pages\n" <>
                 "2. not picked | cell: \"Bold\" / \"Settings\" | note: \"Too loud for a settings page\"\n" <>
                 "3. picked | cell: \"Calm\" / \"Settings\" | note: \"This one\"\n" <>
                 "Comment (the reviewer's words, 1 line):\n" <>
                 "> Calm, overall."

      assert %{"grid_message_id" => grid, "comment" => "Calm, overall.", "items" => [one, two, three]} = said["review"]
      assert grid == a.grid

      assert one == %{
               "variant" => 0,
               "page" => 0,
               "variant_name" => "Calm",
               "page_name" => "Home",
               "image" => %{
                 "id" => a.cell.({0, 0}),
                 "url" => papi(a.ws) <> "/files/#{a.cell.({0, 0})}",
                 "type" => "image/png",
                 "size" => byte_size(png()),
                 "width" => 1,
                 "height" => 1
               },
               "picked" => true,
               "note" => nil
             }

      assert %{"variant" => 1, "page" => 1, "picked" => false, "note" => "Too loud for a settings page"} = two

      assert %{"variant" => 0, "page" => 1, "variant_name" => "Calm", "page_name" => "Settings", "picked" => true} =
               three

      # The owner reads the same message in the thread; every other message's `review` is null.
      %{"messages" => messages} = person_get(a.ws, a.owner, "/threads/#{a.thread}") |> ok!()
      assert List.last(messages) == Map.put(said, "client_ref", nil)
      assert Enum.map(messages, &(&1["review"] != nil)) == [false, false, true]
    end

    test "the role recorded is the writer's at that moment: an owner's review says owner", %{a: a} do
      %{"message" => said} = review(a, a.owner, %{"comment" => "Neither yet."}) |> ok!()
      assert said["author"]["role"] == "owner"

      assert said["review"] == %{
               "grid_message_id" => a.grid,
               "comment" => "Neither yet.",
               "items" => [],
               "ask" => "pick"
             }

      assert said["body"] ==
               "Review of the mocks in message #{a.grid}\nComment (the reviewer's words, 1 line):\n> Neither yet."
    end

    test "a person may review a grid again: each review is a message of its own", %{a: a} do
      pick = %{"items" => [%{"image_id" => a.cell.({0, 0}), "picked" => true}]}
      %{"message" => first} = review(a, a.member, pick) |> ok!()
      %{"message" => second} = review(a, a.member, pick) |> ok!()
      assert second["id"] > first["id"]
    end

    test "it behaves as a person's message: unread for the others, read by its writer, the bell as it was", %{a: a} do
      Enum.each([a.owner, a.member], fn who ->
        %{"messages" => messages} = person_get(a.ws, who, "/threads/#{a.thread}") |> ok!()
        post(signed_in(who), papi(a.ws) <> "/threads/#{a.thread}/read", %{"message_id" => List.last(messages)["id"]})
      end)

      unread = fn who ->
        %{"threads" => threads} = person_get(a.ws, who, "/") |> ok!()
        Enum.find(threads, &(&1["id"] == a.thread))["unread"]
      end

      assert {unread.(a.owner), unread.(a.member)} == {0, 0}

      # A person's message rings no bell (the agent's do): neither does a review.
      person_post(a.ws, a.member, "/threads/#{a.thread}/messages", %{"text" => "Looking now."}) |> ok!()
      bell = person_get(a.ws, a.owner, "/bell") |> ok!()
      assert {unread.(a.owner), unread.(a.member)} == {1, 0}

      review(a, a.member, %{"items" => [%{"image_id" => a.cell.({0, 0}), "picked" => true}]}) |> ok!()
      assert {unread.(a.owner), unread.(a.member)} == {2, 0}
      assert person_get(a.ws, a.owner, "/bell") |> ok!() == bell

      # The list's preview is the message's first words, as any message's.
      %{"threads" => threads} = person_get(a.ws, a.owner, "/") |> ok!()
      preview = Enum.find(threads, &(&1["id"] == a.thread))["preview"]
      assert preview["author_id"] == a.member.id
      assert preview["text"] =~ "Review of the mocks in message #{a.grid}"
    end

    test "a note that names a member is no aside: the review is the agent's to read", %{a: a} do
      body = %{"items" => [%{"image_id" => a.cell.({0, 0}), "note" => "@#{a.owner.name} look at this one"}]}
      %{"message" => said} = review(a, a.member, body) |> ok!()
      assert said["aside"] == false
      assert said["tags"] == []

      %{"messages" => lines} = agent_get(a.ws, a.key, "/inbox?after=0") |> ok!()
      assert Enum.any?(lines, &(&1["id"] == said["id"]))
    end
  end

  describe "a grid that asks only for a look" do
    setup %{a: a} do
      {grid, cell} = grid!(a.ws, a.key, a.thread, Map.put(@grid, "ask", "look"))
      %{look: %{a | grid: grid, cell: cell}}
    end

    test "takes notes and a comment: one message whose words say nothing of picking, every item unpicked", %{look: s} do
      before = counts()

      %{"message" => said} =
        review(s, s.member, %{
          "items" => [%{"image_id" => s.cell.({1, 1}), "note" => "The x is hard to hit"}],
          "comment" => "Good to go."
        })
        |> ok!()

      assert counts() == Enum.zip_with(before, [1, 1, 1], &(&1 + &2))

      assert said["body"] ==
               "Notes on the pictures in message #{s.grid}\n" <>
                 "1. cell: \"Bold\" / \"Settings\" | note: \"The x is hard to hit\"\n" <>
                 "Comment (the reviewer's words, 1 line):\n> Good to go."

      refute said["body"] =~ "picked"
      assert %{"ask" => "look", "items" => [%{"picked" => false, "note" => "The x is hard to hit"}]} = said["review"]

      # The agent's line: the same `review` shape as any, nothing picked.
      %{"messages" => read} = agent_get(s.ws, s.key, "/threads/#{s.thread}") |> ok!()
      line = Enum.find(read, &(&1["id"] == said["id"]))
      assert Map.keys(line["review"]) |> Enum.sort() == ["comment", "grid_message_id", "items"]
      assert Enum.map(line["review"]["items"], & &1["picked"]) == [false]
      assert line["text"] == said["body"]
    end

    test "a pick is refused in words, whoever sends it and however, and nothing is written", %{look: s} do
      one = s.cell.({0, 0})
      before = counts()

      rows = [
        {%{"items" => [%{"image_id" => one, "picked" => true}]}, "Item 1: this grid asks for no pick. Send a note."},
        {%{"items" => [%{"image_id" => one, "picked" => true, "note" => "And a note"}]},
         "Item 1: this grid asks for no pick. Send a note."},
        {%{
           "items" => [%{"image_id" => one, "note" => "n"}, %{"image_id" => s.cell.({0, 1}), "picked" => true}],
           "comment" => "c"
         }, "Item 2: this grid asks for no pick. Send a note."},
        {%{"items" => [%{"image_id" => one}]}, "Item 1: write a note."},
        {%{}, "Write a note or a comment first."}
      ]

      for {body, sentence} <- rows, who <- [s.member, s.owner] do
        assert review(s, who, body) |> answer() == invalid(sentence), inspect(body)
      end

      assert counts() == before
    end

    test "the pick grid beside it in the same thread takes picks as before", %{a: a, look: s} do
      assert %{"message" => %{"review" => %{"ask" => "pick", "items" => [%{"picked" => true}]}}} =
               review(a, a.member, %{"items" => [%{"image_id" => a.cell.({0, 0}), "picked" => true}]}) |> ok!()

      # A pick grid's cell is no cell of the look grid, and the other way.
      assert review(s, s.member, %{"items" => [%{"image_id" => a.cell.({0, 0}), "note" => "n"}]}) |> answer() ==
               invalid("Item 1: that image is not a cell of this grid.")
    end
  end

  describe "every caller at the door" do
    test "an owner and a member are let in; everyone else gets the unknown answer, byte for byte", %{a: a} do
      b = side("b")
      outsider = account("out")
      body = %{"items" => [%{"image_id" => a.cell.({0, 0}), "picked" => true}]}
      csrf_on = &Plug.Conn.put_private(&1, :plug_skip_csrf_protection, false)

      assert %{"message" => %{"author" => %{"role" => "owner"}}} = review(a, a.owner, body) |> ok!()
      assert %{"message" => %{"author" => %{"role" => "member"}}} = review(a, a.member, body) |> ok!()

      before = counts()

      strangers = [
        {"signed out", guest()},
        {"signed out, forgery protection on", csrf_on.(guest())},
        {"an account of no workspace", signed_in(outsider)},
        {"an account of no workspace, forgery protection on", csrf_on.(signed_in(outsider))},
        {"another workspace's owner", signed_in(b.owner)},
        {"another workspace's member", csrf_on.(signed_in(b.member))},
        {"a person since removed", signed_in(unmember!(a.ws, account("gone")))},
        {"this workspace's deployer key", as_agent(a.key)},
        {"another workspace's deployer key", as_agent(b.key)}
      ]

      for {who, conn} <- strangers do
        assert answer(post(conn, door(a), body)) ==
                 {404, ~s({"error":{"code":"not_found","message":"Nothing is here."},"ok":false})},
               who

        assert answer(post(conn, door(a), body)) == unknown_body(), who
      end

      assert counts() == before
    end

    test "a member's request with no forgery token is refused as every write is, and writes nothing", %{a: a} do
      before = counts()

      forged =
        signed_in(a.member)
        |> Plug.Conn.put_private(:plug_skip_csrf_protection, false)
        |> post(door(a), %{"comment" => "x"})

      assert refused(forged) == {403, "csrf"}
      assert counts() == before
    end

    test "there is no agent door for it: a review is a person's", %{a: a} do
      conn =
        agent_post(a.ws, a.key, "/threads/#{a.thread}/grids/#{a.grid}/review", %{"comment" => "x"})

      assert unknown?(conn)
    end

    test "it is a post: it spends the account's minute of posts, and past it is told to wait", %{a: a} do
      for n <- 1..Aveline.Chat.People.per_minute() do
        person_post(a.ws, a.member, "/threads/#{a.thread}/messages", %{"text" => "post #{n}"}) |> ok!()
      end

      before = counts()
      refused = review(a, a.member, %{"comment" => "One too many."})

      assert %{"error" => %{"code" => "rate_limited", "message" => message, "retry_after_s" => s}} =
               json_response(refused, 429)

      assert message == "That's a lot at once. Try again in a minute."
      assert s in 1..60
      assert counts() == before

      # The other member's minute is their own.
      assert review(a, a.owner, %{"comment" => "Mine."}) |> ok!()
    end
  end

  describe "what a review may name" do
    test "only a grid's message of the thread in the path: anything else is the unknown answer", %{a: a} do
      b = side("b")
      other = thread(a.ws, a.key, "Elsewhere")
      {other_grid, _} = grid!(a.ws, a.key, other)

      %{"messages" => [first | _]} = person_get(a.ws, a.owner, "/threads/#{a.thread}") |> ok!()
      card = card(a.ws, a.key, a.thread, "ref-review")
      body = %{"comment" => "x"}
      before = counts()

      rows = [
        {"a text message of the thread", a.thread, first["id"]},
        {"a card of the thread", a.thread, card},
        {"a grid of another thread, by this thread's path", a.thread, other_grid},
        {"this thread's grid, by another thread's path", other, a.grid},
        {"another workspace's grid", a.thread, b.grid},
        {"another workspace's thread and grid", b.thread, b.grid},
        {"a message that names nothing", a.thread, 999_999_999},
        {"a thread that names nothing", 999_999_999, a.grid},
        {"no number", a.thread, "abc"},
        {"zero", a.thread, 0},
        {"a number past any id", a.thread, "99999999999999999999999"}
      ]

      for {what, thread, grid} <- rows do
        assert post(signed_in(a.owner), door(a, thread, grid), body) |> answer() == unknown_body(), what
      end

      assert counts() == before
    end

    test "every item is a cell of that grid: no other message's file, no other workspace's", %{a: a} do
      b = side("b")
      other = thread(a.ws, a.key, "Elsewhere")
      {_other_grid, other_cell} = grid!(a.ws, a.key, other)

      # A file of the same thread that is no cell: a person's image there.
      %{"message" => %{"images" => [%{"id" => loose}]}} =
        post(signed_in(a.owner), papi(a.ws) <> "/threads/#{a.thread}/messages", %{
          "text" => "a still",
          "images" => [png_upload()]
        })
        |> ok!()

      %{"logo" => logo} = person_post(a.ws, a.owner, "/logo", %{"logo" => png_upload()}) |> ok!()
      mine = a.cell.({0, 0})
      before = counts()

      rows = [
        {"another grid's cell, same workspace", other_cell.({0, 0})},
        {"an image of the same thread that is no cell", loose},
        {"the workspace's logo's file", logo},
        {"another workspace's cell", b.cell.({0, 0})},
        {"a file that names nothing", 999_999_999}
      ]

      for {what, file} <- rows do
        # Alone, and hidden behind a good item: refused by its place either way.
        assert review(a, a.member, %{"items" => [%{"image_id" => file, "picked" => true}]}) |> answer() ==
                 invalid("Item 1: that image is not a cell of this grid."),
               what

        assert review(a, a.member, %{
                 "items" => [%{"image_id" => mine, "picked" => true}, %{"image_id" => file, "note" => "this"}]
               })
               |> answer() == invalid("Item 2: that image is not a cell of this grid."),
               what
      end

      assert counts() == before

      # And nothing of B's moved or names A's.
      assert Repo.query!("SELECT count(*) FROM grid_reviews WHERE workspace_id = $1::text::uuid", [b.ws.id]).rows == [
               [0]
             ]
    end

    test "every refusal a request reaches, its exact bytes, and nothing written", %{a: a} do
      one = a.cell.({0, 0})
      two = a.cell.({1, 0})
      pick = %{"image_id" => one, "picked" => true}
      before = counts()

      rows = [
        {%{}, "Pick a mock, write a note or write a comment first."},
        {%{"items" => [], "comment" => "   "}, "Pick a mock, write a note or write a comment first."},
        {%{"items" => "all"}, "A review is {items: [{image_id, picked?, note?}], comment?}."},
        {%{"items" => List.duplicate(pick, 25)}, "A review marks 24 mocks at most."},
        {%{"items" => [%{"picked" => true}]}, "Item 1 is {image_id, picked?, note?}."},
        {%{"items" => [pick, %{"image_id" => to_string(two), "picked" => true}]},
         "Item 2 is {image_id, picked?, note?}."},
        {%{"items" => [pick, pick]}, "Item 2: that cell is already in the review."},
        {%{"items" => [pick, %{"image_id" => two}]}, "Item 2: pick it or write a note."},
        {%{"items" => [%{"image_id" => one, "note" => 7}]}, "Item 1's note is words."},
        {%{"items" => [%{"image_id" => one, "note" => "a\nb"}]}, "Item 1's note is one line."},
        {%{"items" => [%{"image_id" => one, "note" => "a\tb"}]},
         "Item 1's note is plain text on one line: no tabs or control characters."},
        {%{"items" => [%{"image_id" => one, "note" => String.duplicate("n", 501)}]},
         "Item 1's note is 500 characters at most."},
        {%{"items" => [pick], "comment" => 7}, "A comment is words."},
        {%{"items" => [pick], "comment" => String.duplicate("c", 2001)}, "A comment is 2,000 characters at most."},
        {%{"items" => [pick], "draft_id" => "short"}, "A draft id is 8 to 64 letters, digits, - or _."},
        {%{"items" => [pick], "draft_id" => 12_345_678}, "A draft id is 8 to 64 letters, digits, - or _."}
      ]

      for {body, sentence} <- rows do
        assert review(a, a.member, body) |> answer() == invalid(sentence), inspect(body)
      end

      assert counts() == before

      # At the caps: taken.
      assert review(a, a.member, %{
               "items" => [%{"image_id" => one, "note" => String.duplicate("n", 500)}],
               "comment" => String.duplicate("c", 2000)
             })
             |> ok!()
    end
  end

  describe "characters are what a person counts, and the database never refuses what the rules accept" do
    # e + a combining accent (2 code points, 3 bytes), a thumb with a
    # skin tone (2 code points, 8 bytes), a flag (2 code points, 8 bytes).
    @clusters ["e\u0301", "👍🏽", "🇨🇦"]

    test "a note of 500 such characters is taken and comes back whole; 501 is refused", %{a: a} do
      for one <- @clusters do
        Aveline.Chat.Limiter.reset()
        note = String.duplicate(one, 500)
        conn = review(a, a.member, %{"items" => [%{"image_id" => a.cell.({0, 0}), "note" => note}]})
        assert %{"message" => %{"review" => %{"items" => [%{"note" => ^note}]}}} = ok!(conn)

        assert review(a, a.member, %{"items" => [%{"image_id" => a.cell.({0, 0}), "note" => note <> one}]}) |> answer() ==
                 invalid("Item 1's note is 500 characters at most.")
      end
    end

    test "a comment of 2,000 such characters is taken and comes back whole; 2,001 is refused", %{a: a} do
      for one <- @clusters do
        Aveline.Chat.Limiter.reset()
        comment = String.duplicate(one, 2000)

        assert %{"message" => %{"review" => %{"comment" => ^comment}}} =
                 review(a, a.member, %{"comment" => comment}) |> ok!()

        assert review(a, a.member, %{"comment" => comment <> one}) |> answer() ==
                 invalid("A comment is 2,000 characters at most.")
      end
    end

    test "a grid whose names are 40 flags each (80 code points, 320 bytes) is reviewed like any other", %{a: a} do
      flags = String.duplicate("🇨🇦", 40)
      pages = String.duplicate("👍🏽", 40)

      grid = %{
        "variants" => [flags, "Bold"],
        "pages" => [pages],
        "cells" => [
          %{"variant" => flags, "page" => pages, "image" => 0},
          %{"variant" => "Bold", "page" => pages, "image" => 1}
        ]
      }

      {id, cell} = grid!(a.ws, a.key, a.thread, grid)

      %{"message" => said} =
        post(signed_in(a.owner), door(a, a.thread, id), %{
          "items" => [%{"image_id" => cell.({0, 0}), "picked" => true, "note" => String.duplicate("🇨🇦", 500)}]
        })
        |> ok!()

      assert [%{"variant_name" => ^flags, "page_name" => ^pages, "picked" => true}] = said["review"]["items"]
      assert said["body"] =~ ~s(1. picked | cell: "#{flags}" / "#{pages}" | note: ")
    end

    test "the most bytes the rules accept are stored: seven notes of 500 flags; one more note is told, not raised", %{
      a: a
    } do
      grid = %{
        "variants" => for(v <- 1..4, do: "V#{v}"),
        "pages" => ["P1", "P2"],
        "cells" =>
          for(v <- 1..4, p <- 1..2, do: %{"variant" => "V#{v}", "page" => "P#{p}", "image" => (v - 1) * 2 + p - 1})
      }

      {id, cell} = grid!(a.ws, a.key, a.thread, grid)
      note = String.duplicate("🇨🇦", 500)
      items = for v <- 0..3, p <- 0..1, do: %{"image_id" => cell.({v, p}), "note" => note}

      %{"message" => said} = post(signed_in(a.owner), door(a, a.thread, id), %{"items" => Enum.take(items, 7)}) |> ok!()
      assert byte_size(said["body"]) in 28_000..32_000
      assert length(said["review"]["items"]) == 7

      assert post(signed_in(a.owner), door(a, a.thread, id), %{"items" => items}) |> answer() ==
               invalid("A review is 8,000 characters (32,000 bytes) in all at most: shorten a note or the comment.")
    end
  end

  describe "a draft sent twice" do
    test "the same draft id posts one message: the repeat is answered with it and writes, announces and marks nothing",
         %{a: a} do
      body = %{"items" => [%{"image_id" => a.cell.({0, 0}), "picked" => true}], "draft_id" => "draft-aaaa-0001"}
      %{"message" => first} = review(a, a.member, body) |> ok!()
      before = counts()

      # What the thread's and the lobby's listeners are sent, the requests' own replies aside.
      for topic <- ["w:#{a.ws.id}:t:#{a.thread}", "w:#{a.ws.id}:lobby"],
          do: Phoenix.PubSub.subscribe(Aveline.PubSub, topic)

      announced = fn ->
        Stream.repeatedly(fn ->
          receive do
            {ref, {_status, _headers, _body}} when is_reference(ref) -> :reply
            {:plug_conn, :sent} -> :reply
            other -> other
          after
            50 -> nil
          end
        end)
        |> Enum.take_while(& &1)
        |> Enum.reject(&(&1 == :reply))
      end

      announced.()
      assert %{"message" => ^first} = review(a, a.member, body) |> ok!()
      # The same review as the client would send it again, key order and spacing aside.
      assert %{"message" => ^first} =
               review(a, a.member, %{
                 "draft_id" => "draft-aaaa-0001",
                 "comment" => "  ",
                 "items" => [%{"picked" => true, "image_id" => a.cell.({0, 0}), "note" => " "}]
               })
               |> ok!()

      assert counts() == before
      assert announced.() == []

      # (A new draft is announced: the listeners above do hear this door.)
      review(a, a.member, Map.put(body, "draft_id", "draft-aaaa-0002")) |> ok!()
      assert announced.() != []
    end

    test "the same id with anything else in it is refused, 409, and nothing is written or dropped in silence", %{a: a} do
      one = a.cell.({0, 0})

      sent = %{
        "items" => [%{"image_id" => one, "picked" => true, "note" => "First"}],
        "comment" => "Calm.",
        "draft_id" => "draft-aaaa-0001"
      }

      %{"message" => first} = review(a, a.member, sent) |> ok!()
      before = counts()

      refused =
        ~s({"ok":false,"error":{"code":"draft_sent","message":"That draft was already sent: send this as a new review."}})

      others = [
        # The lost answer, then an edit: a note added, a note changed, a pick flipped, the comment changed or gone.
        put_in(sent, ["items"], sent["items"] ++ [%{"image_id" => a.cell.({1, 0}), "note" => "Added"}]),
        put_in(sent, ["items"], [%{"image_id" => one, "picked" => true, "note" => "first"}]),
        put_in(sent, ["items"], [%{"image_id" => one, "picked" => true}]),
        put_in(sent, ["items"], [%{"image_id" => one, "picked" => false, "note" => "First"}]),
        put_in(sent, ["items"], [%{"image_id" => a.cell.({1, 0}), "picked" => true, "note" => "First"}]),
        Map.put(sent, "comment", "Calm!"),
        Map.delete(sent, "comment"),
        Map.put(sent, "items", [])
      ]

      for body <- others do
        conn = review(a, a.member, body)
        assert {conn.status, conn.resp_body} == {409, refused}, inspect(body)
      end

      assert counts() == before

      # Two items in another order are another review.
      two = %{
        "items" => [%{"image_id" => one, "picked" => true}, %{"image_id" => a.cell.({1, 0}), "picked" => true}],
        "draft_id" => "draft-aaaa-0002"
      }

      review(a, a.member, two) |> ok!()
      with_two = counts()
      assert review(a, a.member, Map.update!(two, "items", &Enum.reverse/1)).status == 409
      assert counts() == with_two
      assert review(a, a.member, sent) |> ok!() == %{"ok" => true, "message" => first}
    end

    test "the same id against another grid or another thread is refused: never another thread's message as this review",
         %{a: a} do
      body = fn cell ->
        %{
          "items" => [%{"image_id" => cell, "picked" => true}],
          "comment" => "Same words.",
          "draft_id" => "draft-aaaa-0001"
        }
      end

      %{"message" => first} = review(a, a.member, body.(a.cell.({0, 0}))) |> ok!()

      # Another grid in the same thread, its cell at the same place with the same names.
      {grid2, cell2} = grid!(a.ws, a.key, a.thread)
      there = post(signed_in(a.member), door(a, a.thread, grid2), body.(cell2.({0, 0})))
      assert there.status == 409
      assert there.resp_body =~ ~s("code":"draft_sent")

      # Another thread's grid.
      thread2 = thread(a.ws, a.key, "Other mocks")
      {grid3, cell3} = grid!(a.ws, a.key, thread2)
      elsewhere = post(signed_in(a.member), door(a, thread2, grid3), body.(cell3.({0, 0})))
      assert elsewhere.status == 409
      refute elsewhere.resp_body =~ ~s("id":#{first["id"]})

      # Only the first stands; a new id there is a review there.
      %{"message" => second} =
        post(
          signed_in(a.member),
          door(a, thread2, grid3),
          Map.put(body.(cell3.({0, 0})), "draft_id", "draft-aaaa-0002")
        )
        |> ok!()

      assert second["thread_id"] == thread2
      assert Repo.query!("SELECT count(*) FROM grid_reviews", []).rows == [[2]]
    end

    test "different ids are two reviews; no id is never a repeat; another member's same id is their own", %{a: a} do
      body = fn id -> %{"items" => [%{"image_id" => a.cell.({0, 0}), "picked" => true}], "draft_id" => id} end
      %{"message" => one} = review(a, a.member, body.("draft-aaaa-0001")) |> ok!()
      %{"message" => two} = review(a, a.member, body.("draft-aaaa-0002")) |> ok!()
      assert two["id"] > one["id"]

      %{"message" => theirs} = review(a, a.owner, body.("draft-aaaa-0001")) |> ok!()
      assert theirs["id"] > two["id"]
      assert theirs["author"]["id"] == a.owner.id

      plain = %{"comment" => "No id."}
      %{"message" => three} = review(a, a.member, plain) |> ok!()
      %{"message" => four} = review(a, a.member, plain) |> ok!()
      assert four["id"] > three["id"]

      # And in another workspace the same person's same id is another review.
      b = side("b")
      member!(b.ws, a.member, "member")

      %{"message" => elsewhere} =
        review(b, a.member, %{"comment" => "There.", "draft_id" => "draft-aaaa-0001"}) |> ok!()

      assert elsewhere["thread_id"] == b.thread
    end

    test "a repeat racing the first: the write itself posts nothing twice", %{a: a} do
      draft = fn body ->
        %{
          thread_id: a.thread,
          user_id: a.member.id,
          kind: "text",
          body: body,
          replies: [],
          card: nil,
          answer_of: nil,
          uploads: [],
          tags: []
        }
      end

      review = %Aveline.Chat.Reviews.Review{
        grid_message_id: a.grid,
        items: [],
        comment: "Once.",
        draft_id: "draft-race-0001",
        whole: [],
        ask: :pick
      }

      post = fn body -> fn -> {:ok, Aveline.Chat.Store.Messages.post(a.ws.scope, draft.(body))} end end

      {:ok, first} = Aveline.Chat.Reviews.Store.record(a.ws.scope, a.member.id, review, post.("first"))
      before = counts()
      assert Aveline.Chat.Reviews.Store.record(a.ws.scope, a.member.id, review, post.("second")) == {:error, :repeat}
      assert counts() == before

      # The loser of the race is answered by the same decision as any
      # repeat: the standing message is this review, or it is refused.
      standing = Aveline.Chat.Store.Messages.message(a.ws.scope, first.id)
      assert Aveline.Chat.Reviews.Rules.repeat(review, a.thread, standing) == :ok

      assert Aveline.Chat.Reviews.Rules.repeat(%{review | comment: "Twice."}, a.thread, standing) ==
               {:error, {:conflict, :draft_sent}}

      assert Aveline.Chat.Reviews.Store.sent(a.ws.scope, a.member.id, "draft-race-0001") == first.id
      assert Aveline.Chat.Reviews.Store.sent(a.ws.scope, a.owner.id, "draft-race-0001") == nil
      assert Aveline.Chat.Reviews.Store.sent(a.ws.scope, a.member.id, nil) == nil
    end
  end

  describe "an archived thread" do
    test "takes a review exactly as it takes a message: both are posted, and the thread stays archived", %{a: a} do
      post(signed_in(a.owner), papi(a.ws) <> "/threads/#{a.thread}/archive", %{}) |> ok!()

      plain = person_post(a.ws, a.member, "/threads/#{a.thread}/messages", %{"text" => "Late thought."})
      late = review(a, a.member, %{"comment" => "Late review."})
      assert {plain.status, late.status} == {200, 200}

      %{"thread" => thread, "messages" => messages} = person_get(a.ws, a.owner, "/threads/#{a.thread}") |> ok!()
      assert thread["archived"] == true
      assert Enum.map(Enum.take(messages, -2), & &1["id"]) == [ok!(plain)["message"]["id"], ok!(late)["message"]["id"]]
    end
  end

  describe "what the agent receives" do
    defp inbox(s) do
      conn = agent_get(s.ws, s.key, "/inbox?after=0")
      assert conn.status == 200
      %{"messages" => lines} = Jason.decode!(conn.resp_body, objects: :ordered_objects) |> Map.new()
      Map.new(lines, fn line -> {Map.new(line.values)["id"], Jason.encode!(line)} end)
    end

    test "a review's line: the person's, a plain text, and the structure as one more field", %{a: a} do
      %{"message" => said} =
        review(a, a.member, %{
          "items" => [
            %{"image_id" => a.cell.({1, 0}), "picked" => true, "note" => "This one"},
            %{"image_id" => a.cell.({0, 1}), "note" => "Header too tall"}
          ],
          "comment" => "Bold, with Calm's settings."
        })
        |> ok!()

      text =
        "Review of the mocks in message #{a.grid}\\n" <>
          ~S(1. picked | cell: \"Bold\" / \"Home\" | note: \"This one\"\n) <>
          ~S(2. not picked | cell: \"Calm\" / \"Settings\" | note: \"Header too tall\"\n) <>
          ~S|Comment (the reviewer's words, 1 line):\n> Bold, with Calm's settings.|

      assert Map.fetch!(inbox(a), said["id"]) ==
               ~s({"id":#{said["id"]},"thread_id":#{a.thread},"thread_title":"Mocks","kind":"text","author":"user",) <>
                 ~s("author_id":"#{a.member.id}","name":"#{a.member.name}","role":"member","text":"#{text}",) <>
                 ~s("replies":[],"file_ids":[],"approval":null,"at_ms":#{said["at_ms"]},"ref":null,"agent":null,) <>
                 ~s("review":{"grid_message_id":#{a.grid},"items":[) <>
                 ~s({"variant":1,"page":0,"variant_name":"Bold","page_name":"Home","file_id":#{a.cell.({1, 0})},) <>
                 ~s("picked":true,"note":"This one"},) <>
                 ~s({"variant":0,"page":1,"variant_name":"Calm","page_name":"Settings","file_id":#{a.cell.({0, 1})},) <>
                 ~s("picked":false,"note":"Header too tall"}],"comment":"Bold, with Calm's settings."}})

      # The agent's read of the thread carries the same line.
      %{"messages" => read} = agent_get(a.ws, a.key, "/threads/#{a.thread}") |> ok!()
      line = Enum.find(read, &(&1["id"] == said["id"]))
      assert line["review"]["grid_message_id"] == a.grid
      assert line["role"] == "member"

      # Each cell's file is the agent's to fetch, as any image of the thread.
      assert agent_get(a.ws, a.key, "/files/#{a.cell.({1, 0})}").status == 200
    end

    test "every other line is the bytes it was: no line but a review's has the field", %{a: a} do
      %{"message" => plain} =
        person_post(a.ws, a.member, "/threads/#{a.thread}/messages", %{"text" => "Which one do you like?"}) |> ok!()

      card = card(a.ws, a.key, a.thread, "ref-pin", "Ship it")
      post(signed_in(a.owner), papi(a.ws) <> "/messages/#{card}/answer", %{"answer" => "approve"}) |> ok!()
      review(a, a.owner, %{"comment" => "Neither."}) |> ok!()

      lines = inbox(a)

      assert Map.fetch!(lines, plain["id"]) ==
               ~s({"id":#{plain["id"]},"thread_id":#{a.thread},"thread_title":"Mocks","kind":"text","author":"user",) <>
                 ~s("author_id":"#{a.member.id}","name":"#{a.member.name}","role":"member",) <>
                 ~s("text":"Which one do you like?","replies":[],"file_ids":[],"approval":null,) <>
                 ~s("at_ms":#{plain["at_ms"]},"ref":null,"agent":null})

      with_review = for {_id, line} <- lines, line =~ ~s("review":), do: line
      assert length(with_review) == 1
      assert map_size(lines) == 3

      # The agent's own lines in the thread (its grid among them) have none either.
      conn = agent_get(a.ws, a.key, "/threads/#{a.thread}")
      assert conn.resp_body |> String.split(~s("review":)) |> length() == 2
    end

    test "a builder that owns the thread hears the review; the deployer does not", %{a: a} do
      key = Aveline.Agents.new_key()
      {:ok, _} = Aveline.Agents.Builders.insert(a.ws.scope, a.member.id, a.member.id, key, DateTime.utc_now())
      person_post(a.ws, a.member, "/agents/route", %{"route" => "mine"}) |> ok!()
      mine = person_thread(a.ws, a.member, "Mock me three looks")

      %{"message" => %{"id" => grid}} =
        agent_post(a.ws, key, "/messages", %{
          "thread_id" => to_string(mine),
          "text" => "Two looks.",
          "images" => for(_ <- 1..4, do: png_upload()),
          "grid" => Jason.encode!(@grid)
        })
        |> ok!()

      %{"message" => said} =
        post(signed_in(a.member), papi(a.ws) <> "/threads/#{mine}/grids/#{grid}/review", %{"comment" => "The first."})
        |> ok!()

      %{"messages" => builders} = agent_get(a.ws, key, "/inbox?after=0") |> ok!()
      assert %{"review" => %{"comment" => "The first."}} = Enum.find(builders, &(&1["id"] == said["id"]))

      %{"messages" => deployers} = agent_get(a.ws, a.key, "/inbox?after=0") |> ok!()
      refute Enum.any?(deployers, &(&1["id"] == said["id"]))
    end
  end

  describe "when what a review named is gone" do
    setup %{a: a} do
      %{"message" => said} =
        review(a, a.member, %{
          "items" => [
            %{"image_id" => a.cell.({0, 0}), "picked" => true, "note" => "This one"},
            %{"image_id" => a.cell.({1, 1}), "note" => "Too loud"}
          ],
          "comment" => "Calm."
        })
        |> ok!()

      %{said: said}
    end

    defp shown(a, id) do
      %{"messages" => messages} = person_get(a.ws, a.owner, "/threads/#{a.thread}") |> ok!()
      Enum.find(messages, &(&1["id"] == id))
    end

    test "a cell's file deleted: its row keeps its names and note and names no image", %{a: a, said: said} do
      Repo.query!("DELETE FROM files WHERE workspace_id = $1::text::uuid AND id = $2", [a.ws.id, a.cell.({0, 0})])

      assert %{"grid_message_id" => grid, "items" => [gone, kept]} = shown(a, said["id"])["review"]
      assert grid == a.grid

      assert gone == %{
               "variant" => 0,
               "page" => 0,
               "variant_name" => "Calm",
               "page_name" => "Home",
               "image" => nil,
               "picked" => true,
               "note" => "This one"
             }

      assert kept["image"]["id"] == a.cell.({1, 1})

      # The agent's line: the file's id is null, the words as they were.
      %{"messages" => lines} = agent_get(a.ws, a.key, "/inbox?after=0") |> ok!()
      line = Enum.find(lines, &(&1["id"] == said["id"]))

      assert [%{"file_id" => nil, "variant_name" => "Calm", "note" => "This one"}, %{"file_id" => file}] =
               line["review"]["items"]

      assert file == a.cell.({1, 1})
      assert line["text"] == said["body"]
    end

    test "the grid's message deleted: the review stays, names no grid and no image, and still reads", %{
      a: a,
      said: said
    } do
      Repo.query!("DELETE FROM messages WHERE workspace_id = $1::text::uuid AND id = $2", [a.ws.id, a.grid])

      message = shown(a, said["id"])
      assert message["body"] == said["body"]

      # What the grid asked went with it: a review reads as one of a pick grid.
      assert message["review"] == %{
               "grid_message_id" => nil,
               "ask" => "pick",
               "comment" => "Calm.",
               "items" => [
                 %{
                   "variant" => 0,
                   "page" => 0,
                   "variant_name" => "Calm",
                   "page_name" => "Home",
                   "image" => nil,
                   "picked" => true,
                   "note" => "This one"
                 },
                 %{
                   "variant" => 1,
                   "page" => 1,
                   "variant_name" => "Bold",
                   "page_name" => "Settings",
                   "image" => nil,
                   "picked" => false,
                   "note" => "Too loud"
                 }
               ]
             }

      %{"messages" => lines} = agent_get(a.ws, a.key, "/inbox?after=0") |> ok!()
      line = Enum.find(lines, &(&1["id"] == said["id"]))
      assert %{"grid_message_id" => nil, "items" => [%{"file_id" => nil}, %{"file_id" => nil}]} = line["review"]

      # Reviewing what is gone is the unknown answer.
      assert review(a, a.member, %{"comment" => "Again."}) |> unknown?()
    end

    test "the review's own message deleted: its rows go with it; the thread deleted: everything", %{a: a, said: said} do
      rows = fn ->
        for table <- ~w(grid_reviews grid_review_items),
            do:
              Repo.query!("SELECT count(*) FROM #{table} WHERE workspace_id = $1::text::uuid", [a.ws.id]).rows
              |> hd()
              |> hd()
      end

      assert rows.() == [1, 2]
      second = review(a, a.owner, %{"items" => [%{"image_id" => a.cell.({0, 1}), "picked" => true}]}) |> ok!()
      assert rows.() == [2, 3]

      Repo.query!("DELETE FROM messages WHERE workspace_id = $1::text::uuid AND id = $2", [a.ws.id, said["id"]])
      assert rows.() == [1, 1]
      assert shown(a, second["message"]["id"])["review"]["items"] |> length() == 1

      Repo.query!("DELETE FROM threads WHERE workspace_id = $1::text::uuid AND id = $2", [a.ws.id, a.thread])
      assert rows.() == [0, 0]
    end

    test "the write itself names only this workspace's grid and that grid's files", %{a: a} do
      b = side("b")
      # A review as no door would let it be: its grid and its file another workspace's.
      forged = %Aveline.Chat.Reviews.Review{
        grid_message_id: b.grid,
        comment: nil,
        draft_id: nil,
        whole: [],
        ask: :pick,
        items: [
          %Aveline.Chat.Reviews.Review.Item{
            variant: 0,
            page: 0,
            variant_name: "Calm",
            page_name: "Home",
            file_id: b.cell.({0, 0}),
            picked: true,
            note: nil
          }
        ]
      }

      draft = %{
        thread_id: a.thread,
        user_id: a.member.id,
        kind: "text",
        body: "forged",
        replies: [],
        card: nil,
        answer_of: nil,
        uploads: [],
        tags: []
      }

      {:ok, message} =
        Aveline.Chat.Reviews.Store.record(a.ws.scope, a.member.id, forged, fn ->
          {:ok, Aveline.Chat.Store.Messages.post(a.ws.scope, draft)}
        end)

      assert %{"grid_message_id" => nil, "items" => [%{"image" => nil, "variant_name" => "Calm"}]} =
               shown(a, message.id)["review"]

      # A raw row naming another workspace's file cannot exist.
      assert_raise Postgrex.Error, ~r/grid_review_items_file_id_fkey/, fn ->
        Repo.query!(
          "UPDATE grid_review_items SET file_id = $2 WHERE workspace_id = $1::text::uuid",
          [a.ws.id, b.cell.({0, 0})]
        )
      end
    end
  end
end
