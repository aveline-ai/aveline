defmodule AvelineWeb.Workshop.SearchQualityTest do
  @moduledoc """
  Ten searches a person really makes, on a small workspace like a real
  one (threads about pictures, a logo, a slow search; two docs; two
  people and the agent), each with the answer a person expects: a
  remembered phrase, a name and a word, a version, a file name, a
  mistyped word, a hyphenated title, a code word, a question as it was
  asked, a number with its unit, and one common word that is in many
  places. When one of these changes, the search has got worse or
  better: look before changing the expectation.
  """
  use AvelineWeb.WorkshopCase, async: false

  defp found(user, q), do: person_get(user, "/search?q=" <> URI.encode_www_form(q)) |> ok!()

  defp marked(parts) do
    parts
    |> Enum.with_index()
    |> Enum.map_join(fn {p, i} -> if rem(i, 2) == 1, do: "[" <> p <> "]", else: p end)
  end

  defp titles(answer), do: Enum.map(answer["results"], & &1["title"])
  defp top(answer), do: hd(answer["results"])
  defp quotes(row), do: Enum.map(row["found_messages"], &{&1["author"]["name"], marked(&1["parts"])})

  defp thread_of(title, lines) do
    t = thread(token(), title)
    for {who, words} <- lines, do: text(t, who && who.id, words)
    t
  end

  defp archive(owner, t, summary, questions) do
    person_post(owner, "/threads/#{t}/archive-card", %{}) |> ok!()
    agent_post("/archive-cards", %{"thread_id" => t, "summary" => summary, "questions" => questions}) |> ok!()

    card =
      (person_get(owner, "/threads/#{t}") |> ok!())["messages"]
      |> Enum.map(& &1["archive"])
      |> Enum.reject(&is_nil/1)
      |> List.last()

    person_post(owner, "/threads/#{t}/archive-cards/#{card["id"]}/answer", %{"answer" => "archive", "at" => card["at"]})
    |> ok!()
  end

  defp release(version, threads) do
    agent_post("/releases", %{
      "version" => version,
      "sha" => String.duplicate("a", 40),
      "text" => "Shipped.",
      "thread_ids" => threads
    })
    |> ok!()
  end

  setup do
    mara = named("owner", "mara")
    bodhi = named("member", "bodhi")

    logo =
      thread_of("workspace-logo-upload-and-crop-on-phones", [
        {nil, "The workspace's logo can be uploaded from Settings now. It is cropped to a square before it is saved."},
        {mara, "On my phone the picture just gets squashed. Can I choose which part is kept?"},
        {nil,
         "Yes: there is a crop step now. Drag the crop box with one finger and pinch to zoom; what is inside the box is what is saved."},
        {mara, "Better. The corners of the crop box are too small to grab with a thumb though."},
        {nil, "Made the handles 44px. The crop also keeps its place when the phone turns, which it did not before."},
        {mara, "Good. Ship the crop."},
        {nil, "Live in v20. Nothing is left open here."}
      ])

    archive(mara, logo, "Upload a logo for the workspace and crop it, on a phone too.", [
      "How do I change the workspace's logo?"
    ])

    pins =
      thread_of("doc-pins", [
        {nil, "Pin a doc or a saved view to the top of the Docs list, six at most."},
        {mara, "Six is plenty."}
      ])

    race =
      thread_of("board-delete-race", [
        {nil, "A deleted card could come back on a board for a moment."},
        {mara, "I saw it twice today."}
      ])

    profile =
      thread_of("profile-pictures", [
        {nil, "Profile pictures are in: upload a photo in Settings and it shows beside your name."},
        {mara, "Can I crop mine? The upload takes the middle and cuts my head off."},
        {nil, "It uses the same crop as the workspace logo now: drag and zoom, then Save."},
        {mara, "And the green dot?"},
        {nil, "It marks who is online. Hover or tap a name for their card."}
      ])

    archive(mara, profile, "Profile pictures, a person's card and the online dot.", [
      "How do I change my profile picture?",
      "Why is there a green dot on someone's photo?"
    ])

    grid =
      thread_of("mock-grid-crop-marks", [
        {nil, "The stills in a grid are cut at the fold: should a grid crop a tall still or shrink it to fit?"},
        {mara, "Shrink it. Never crop a still, I need to see the whole page."},
        {nil, "Done on a branch: a tall still is shrunk to fit its tile and opens at full size."},
        {bodhi, "@mara the crop marks for print are a different thing, I will keep them out of this."}
      ])

    hover =
      thread_of("hover-card-on-phones", [
        {nil, "On a phone the person's card opens under the thumb and covers the name."},
        {mara, "Open it above the name when there is no room below."}
      ])

    agent_post("/approvals", %{
      "thread_id" => hover,
      "title" => "Ship v28: the card opens where there is room",
      "body" => "Above the name when there is no room below. The gate is green.",
      "ref" => "v28"
    })
    |> ok!()

    slow =
      thread_of("search-slow-on-first-key", [
        {nil,
         "The first search after a restart took two seconds: the pool sent `Connection: close` on every request, so each key opened a new socket."},
        {mara, "Is that the proxy or us?"},
        {nil,
         "Us. Fixed in lib/aveline/docs/search.ex and the pool's config; mock.css is untouched, and bin/check --browser is green."}
      ])

    release("v20", [logo])
    release("v21", [pins])

    agent_post("/docs", %{
      "title" => "Pictures: upload and crop",
      "body" =>
        "Every picture is cropped to a square before it is saved. Drag the crop box to move it; pinch or scroll to zoom.",
      "why" => "A start."
    })
    |> ok!()

    agent_post("/docs", %{
      "title" => "Runbook: image storage",
      "body" => "A picture replaced by a new crop leaves its old file behind for a day; the sweeper removes it.",
      "why" => "A start."
    })
    |> ok!()

    %{mara: mara, logo: logo, pins: pins, race: race, profile: profile, grid: grid, hover: hover, slow: slow}
  end

  test "1. a remembered phrase: the message it was said in, quoted", c do
    for q <- ["cuts my head off", ~s("cuts my head off"), "takes the middle"] do
      answer = found(c.mara, q)
      assert titles(answer) == ["profile-pictures"], q
      assert [%{"author" => %{"name" => "mara"}, "text" => text}] = top(answer)["found_messages"]
      assert text =~ "The upload takes the middle and cuts my head off."
    end

    assert [{"mara", quote}] = found(c.mara, "cuts my head off") |> top() |> quotes()
    assert quote =~ "[cuts] my [head] off."
  end

  test "2. a person's name and a word: what that person said about it, their words first", c do
    answer = found(c.mara, "mara crop")
    assert answer["matched"] == "all"

    assert Enum.sort(titles(answer)) == [
             "mock-grid-crop-marks",
             "profile-pictures",
             "workspace-logo-upload-and-crop-on-phones"
           ]

    for row <- answer["results"] do
      assert {"mara", _} = hd(quotes(row)), row["title"]
    end

    logo = Enum.find(answer["results"], &(&1["id"] == c.logo))
    assert logo["message_count"] == 2
    assert {"mara", "Good. Ship the [crop]."} in quotes(logo)
  end

  test "3. a version: the thread whose card shipped it, and the thread a release lists", c do
    answer = found(c.mara, "v28")
    assert titles(answer) == ["hover-card-on-phones"]
    assert [{_, quote}] = quotes(top(answer))
    assert quote =~ "Ship [v28]: the card opens where there is room"

    # No message of doc-pins says v21: its release does.
    answer = found(c.mara, "v21")
    assert titles(answer) == ["doc-pins"]
    assert top(answer)["matched_in"] == ["release"]

    # Both: the message that says it is quoted.
    answer = found(c.mara, "V20")
    assert titles(answer) == ["workspace-logo-upload-and-crop-on-phones"]
    assert top(answer)["matched_in"] == ["message", "release"]
    assert [{_, "Live in [v20]. Nothing is left open here."}] = quotes(top(answer))
  end

  test "4. a file name, whole, by its last part or by its path", c do
    for q <- ["search.ex", "docs/search.ex", "lib/aveline/docs/search.ex", "mock.css", "bin/check"] do
      answer = found(c.mara, q)
      assert hd(titles(answer)) == "search-slow-on-first-key", q
      assert answer["matched"] == "all", q
      assert [{_, quote}] = quotes(top(answer))
      assert quote =~ "the pool's config", q
    end

    assert [{_, quote}] = found(c.mara, "docs/search.ex") |> top() |> quotes()
    assert quote =~ "lib/aveline/[docs]/[search].[ex] and the pool's config"
    assert [{_, quote}] = found(c.mara, "mock.css") |> top() |> quotes()
    assert quote =~ "[mock].[css] is untouched"
  end

  test "5. a mistyped word: read as the nearest word the texts hold, and said so", c do
    answer = found(c.mara, "profle pictres")
    assert answer["matched"] == "near"
    assert answer["read"]["q"] == "profil pictur"
    assert answer["read"]["near"] == "profile pictures"
    assert hd(titles(answer)) == "profile-pictures"

    answer = found(c.mara, "logo uplaod")
    assert answer["matched"] == "near"
    assert hd(titles(answer)) == "workspace-logo-upload-and-crop-on-phones"

    # Beside a name.
    answer = found(c.mara, "mara cropp")
    assert answer["matched"] == "near"
    assert answer["read"]["q"] == "mara crop"
    assert length(answer["results"]) == 3
  end

  test "6. a hyphenated title, as written or as words: that thread first", c do
    for q <- ["board-delete-race", "board delete race", "delete-race"] do
      answer = found(c.mara, q)
      assert titles(answer) == ["board-delete-race"], q
      assert marked(top(answer)["title_parts"]) =~ "[delete]-[race]", q
    end

    # Other threads hold both words in a message; the title is first.
    answer = found(c.mara, "hover card")
    assert titles(answer) == ["hover-card-on-phones", "profile-pictures"]
    assert c.race != c.hover
  end

  test "7. a code word with its punctuation", c do
    for q <- ["connection: close", "Connection:close", ~s("connection: close")] do
      answer = found(c.mara, q)
      assert titles(answer) == ["search-slow-on-first-key"], q
      assert [{_, quote}] = quotes(top(answer))
      assert quote =~ "the pool sent `[Connection]: [close]` on every request", q
    end

    assert found(c.mara, "--browser") |> titles() == ["search-slow-on-first-key"]
  end

  test "8. a question as it was asked: the thread that answers it", c do
    answer = found(c.mara, "how do I change my picture")
    assert hd(titles(answer)) == "profile-pictures"
    assert "question" in top(answer)["matched_in"]
    assert [%{"text" => "How do I change my profile picture?"}] = top(answer)["matched_questions"]
  end

  test "9. a number with its unit", c do
    answer = found(c.mara, "44px")
    assert titles(answer) == ["workspace-logo-upload-and-crop-on-phones"]
    assert [{_, quote}] = quotes(top(answer))
    assert quote =~ "Made the handles [44px]."
  end

  test "10. one word that is in many places: titles first, the most said first among them", c do
    answer = found(c.mara, "crop")

    assert titles(answer) == [
             # In its title, and five of its messages say it.
             "workspace-logo-upload-and-crop-on-phones",
             # In its title; three messages.
             "mock-grid-crop-marks",
             # In its title, and its body says it twice.
             "Pictures: upload and crop",
             # Not in a title: two messages, then one line of a doc.
             "profile-pictures",
             "Runbook: image storage"
           ]

    assert answer["counts"] == %{"docs" => 2, "threads" => 3}
    logo = top(answer)
    assert logo["message_count"] == 5
    assert length(logo["found_messages"]) == 2
    assert c.grid != c.logo
  end
end
