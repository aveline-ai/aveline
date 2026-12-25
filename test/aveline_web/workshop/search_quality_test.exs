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

  # A search as the page sends it (`prefix=1`: the last word may be
  # unfinished) and as typed whole: the same results in the same order,
  # or the test fails. The skills' cases all ask both ways.
  defp both(user, q, more \\ "") do
    plain = person_get(user, "/search?q=" <> URI.encode_www_form(q) <> more) |> ok!()
    typing = person_get(user, "/search?prefix=1&q=" <> URI.encode_www_form(q) <> more) |> ok!()
    names = fn answer -> Enum.map(answer["results"], &{&1["kind"], &1["name"] || &1["title"]}) end

    assert {typing["matched"], typing["counts"], names.(typing)} == {plain["matched"], plain["counts"], names.(plain)},
           q

    plain
  end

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

    # One word right: what it finds stands, and the other reading is offered.
    answer = found(c.mara, "logo uplaod")
    assert answer["matched"] == "any"
    assert answer["read"]["maybe"] == "logo upload"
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

    assert answer["counts"] == %{"docs" => 2, "threads" => 3, "skills" => 0}
    logo = top(answer)
    assert logo["message_count"] == 5
    assert length(logo["found_messages"]) == 2
    assert c.grid != c.logo
  end

  # What a review of the search found (each on a workspace of its own
  # making, beside the one above): keep them as they are.
  describe "found in review" do
    defp matches(user, thread, q),
      do: person_get(user, "/threads/#{thread}/matches?q=" <> URI.encode_www_form(q)) |> ok!()

    # A long chatty thread: "reconnect" in fourteen messages, "jitter" in
    # one more, no message with both; and a thread whose one message
    # says it.
    defp drowning do
      chatty =
        thread_of(
          "socket-notes",
          for n <- 1..90 do
            cond do
              n <= 14 -> {nil, "Pass #{n}: the socket had to reconnect again after the deploy."}
              n == 15 -> {nil, "Pass #{n}: some jitter in the timings today."}
              true -> {nil, "Pass #{n}: nothing new in the logs."}
            end
          end
        )

      right = thread_of("socket-backoff", [{nil, "Reconnects back off with jitter, so a restart is not a stampede."}])
      {chatty, right}
    end

    test "11. a thread whose one message says it comes before a long one that holds the words between messages", c do
      {chatty, right} = drowning()

      answer = found(c.mara, "reconnect jitter")
      assert answer["matched"] == "all"
      assert Enum.map(answer["results"], & &1["id"]) == [right, chatty]
      assert [%{"message_count" => 1, "message_matched" => "all"}, spread] = answer["results"]
      # Fifteen of its messages hold one of the words; none holds both, and it says so.
      assert %{"message_count" => 15, "message_matched" => "any"} = spread

      # Both words mistyped: read as the nearest, in the same order.
      answer = found(c.mara, "reconect jiter")
      assert answer["matched"] == "near"
      assert answer["read"]["near"] =~ ~r/^reconnects? jitter$/
      assert Enum.map(answer["results"], & &1["id"]) == [right, chatty]

      # One mistyped: what the other finds stands, and the nearest reading is offered.
      answer = found(c.mara, "reconect jitter")
      assert answer["matched"] == "any"
      assert answer["read"]["maybe"] =~ ~r/^reconnects? jitter$/
      assert Enum.sort(Enum.map(answer["results"], & &1["id"])) == Enum.sort([right, chatty])
    end

    test "12. a thread's matches read an unfinished word as the search did", c do
      {chatty, _right} = drowning()
      answer = person_get(c.mara, "/search?prefix=1&q=reconn") |> ok!()
      assert %{"message_count" => 14} = Enum.find(answer["results"], &(&1["id"] == chatty))

      found = person_get(c.mara, "/threads/#{chatty}/matches?prefix=1&q=reconn") |> ok!()
      assert length(found["ids"]) == 14
      assert found["words"] == ["reconnect"]
      # A whole word that is none of theirs still finds none.
      assert matches(c.mara, chatty, "reconn")["ids"] == []
    end

    test "13. a word spelled right is not read as another while the other words find something", c do
      train = thread_of("train-times", [{nil, "The train logo is on the timetable page."}])
      thread_of("notes-plain", [{nil, "Plain text only, in black and red, on the stack."}])

      # `trail` is one letter from `train`; `logo` already finds the logo's threads.
      answer = found(c.mara, "trail logo")
      assert answer["matched"] == "any"
      assert answer["read"]["near"] == nil
      assert answer["read"]["q"] == "trail logo"
      assert "workspace-logo-upload-and-crop-on-phones" in titles(answer)
      # The other reading is offered, never taken.
      assert answer["read"]["maybe"] == "train logo"
      assert train in Enum.map(answer["results"], & &1["id"])

      # Four letters are too few for a letter more or fewer: `plan` is not `plain`.
      for q <- ["plan", "redis"] do
        answer = found(c.mara, q)
        assert answer["count"] == 0, q
        refute answer["matched"] == "near", q
      end

      # Asked for exactly, nothing is read as anything.
      answer = person_get(c.mara, "/search?exact=1&q=reconect+jiter") |> ok!()
      assert answer["count"] == 0 and answer["read"]["near"] == nil
    end

    test "14. the stored words are what a fresh reading of every message gives, after every archive flow", c do
      ask = fn t -> person_post(c.mara, "/threads/#{t}/archive-card", %{}) |> ok!() end
      fill = fn t, body -> agent_post("/archive-cards", Map.put(body, "thread_id", t)) |> ok!() end

      # Asked and answered ready, then archived (the setup did this twice); asked and not ready;
      # not ready, then ready; asked and left unanswered.
      t1 = thread_of("zeppelin-one", [{c.mara, "The zeppelin hangar."}])
      ask.(t1)
      fill.(t1, %{"not_ready" => true, "open" => ["The zeppelin hangar door is still open."]})
      t2 = thread_of("zeppelin-two", [{c.mara, "The zeppelin mast."}])
      ask.(t2)
      fill.(t2, %{"not_ready" => true, "open" => ["The mast is not painted."]})
      fill.(t2, %{"summary" => "The mast is painted.", "questions" => ["Is the mast painted?"]})
      t3 = thread_of("zeppelin-three", [{c.mara, "The zeppelin crew."}])
      ask.(t3)

      differ =
        Aveline.Repo.query!(
          """
          WITH want AS (
            SELECT m.id, message_search_words(message_search_text(m.approval_title, m.body, g.variants || g.pages)) AS words
            FROM messages m LEFT JOIN grids g ON g.workspace_id = m.workspace_id AND g.message_id = m.id
            WHERE m.workspace_id = $1 AND NOT EXISTS (SELECT 1 FROM archive_cards ac
              WHERE ac.workspace_id = m.workspace_id AND ac.message_id = m.id AND ac.summary IS NOT NULL)
          ), have AS (SELECT s.message_id AS id, s.words FROM message_search s WHERE s.workspace_id = $1)
          SELECT coalesce(want.id, have.id) FROM want FULL JOIN have ON have.id = want.id
          WHERE want.id IS NULL OR have.id IS NULL OR want.words <> have.words
          """,
          [Ecto.UUID.dump!(workspace_id())]
        ).rows

      assert differ == []

      # Every "Archive?" a person asked has its row, whether or not the agent has answered since.
      asked =
        Aveline.Repo.query!(
          "SELECT count(*), count(s.message_id) FROM messages m LEFT JOIN message_search s " <>
            "ON s.workspace_id = m.workspace_id AND s.message_id = m.id WHERE m.workspace_id = $1 AND m.body = 'Archive?'",
          [Ecto.UUID.dump!(workspace_id())]
        ).rows

      assert [[n, n]] = asked
      assert n >= 5
    end

    test "15. a version among other words finds what the version alone does", c do
      alone = found(c.mara, "v20")
      assert titles(alone) == ["workspace-logo-upload-and-crop-on-phones"]

      for q <- ["what shipped in v20", "v20 release", "What was in V20?"] do
        answer = found(c.mara, q)
        assert hd(titles(answer)) == "workspace-logo-upload-and-crop-on-phones", q
        assert "release" in top(answer)["matched_in"], q
      end
    end

    test "16. the same thing written glued or parted", c do
      t =
        thread_of("limits-and-zones", [
          {nil, "The upload limit is 25 MB now."},
          {nil, "A page holds 50,000 rows before it pages."},
          {nil, "On a phone it reads visualViewport for the keyboard."},
          {nil, "Times are shown in the reader's timezone."},
          {nil, "The old limit was 10mb and the pool had 1200 sockets."}
        ])

      for {q, said} <- [
            {"25mb", "25 MB"},
            {"25 mb", "25 MB"},
            {"50000", "50,000"},
            {"50,000", "50,000"},
            {"visual viewport", "visualViewport"},
            {"viewport", "visualViewport"},
            {"visualviewport", "visualViewport"},
            {"time zone", "timezone"},
            {"10 mb", "10mb"},
            {"1,200 sockets", "1200 sockets"}
          ] do
        answer = found(c.mara, q)
        assert Enum.map(answer["results"], & &1["id"]) == [t], q
        assert answer["matched"] == "all", q
        assert [%{"text" => text} | _] = top(answer)["found_messages"], q
        assert text =~ said, q
        # And the thread's stepper finds the same message.
        assert length(matches(c.mara, t, q)["ids"]) == 1, q
      end
    end

    test "17. the words in order, as typed, before words a stem scatters", c do
      agent_post("/docs", %{
        "title" => "Product docs",
        "body" =>
          "The product pages. Each product has a page; a product page that is down is listed. Product, product, product.",
        "why" => "A start."
      })
      |> ok!()

      thread_of("status-page-ideas", [{nil, "Down the list of products: the product list is down to one product."}])
      right = thread_of("friday-outage", [{c.mara, "Is production down? Nothing loads for me."}])

      answer = found(c.mara, "is production down")
      assert hd(answer["results"])["id"] == right
      assert length(answer["results"]) == 3

      # While it is typed, too.
      for q <- ["is+production+do", "is+production+down"] do
        answer = person_get(c.mara, "/search?prefix=1&q=" <> q) |> ok!()
        assert hd(answer["results"])["id"] == right, q
      end
    end

    test "18. what a card that is not ready lists as still open is found", c do
      t = thread_of("hangar", [{c.mara, "Close this one?"}])
      person_post(c.mara, "/threads/#{t}/archive-card", %{}) |> ok!()

      agent_post("/archive-cards", %{
        "thread_id" => t,
        "not_ready" => true,
        "open" => ["The zeppelin migration is not live."]
      })
      |> ok!()

      answer = found(c.mara, "zeppelin migration")
      assert Enum.map(answer["results"], & &1["id"]) == [t]
      assert [{_agent, quote}] = quotes(top(answer))
      assert quote =~ "[zeppelin] [migration]"

      # Ready after all: the message that listed it is still in the thread, and still found.
      agent_post("/archive-cards", %{"thread_id" => t, "summary" => "The hangar is closed.", "questions" => []})
      |> ok!()

      assert Enum.map(found(c.mara, "zeppelin migration")["results"], & &1["id"]) == [t]
    end

    test "19. from: someone who was removed still finds what they said", c do
      quill = named("member", "quill")
      t = thread_of("farewell", [{quill, "The narwhal notes are in the drawer."}])
      revoke("quill")

      answer = found(c.mara, "narwhal from:quill")
      assert Enum.map(answer["results"], & &1["id"]) == [t]
      assert %{"written" => "quill", "kind" => "user", "name" => "quill"} = answer["read"]["from"]
      # Someone who never wrote here is still nobody.
      assert found(c.mara, "narwhal from:nobodyhere")["count"] == 0
      # And the thread's stepper finds the same message.
      assert [_] = matches(c.mara, t, "narwhal from:quill")["ids"]
      assert matches(c.mara, t, "narwhal from:nobodyhere")["ids"] == []
    end

    test "21. a digit glued to letters is one word, not a digit and a word", c do
      fa = thread_of("sign-in-hardening", [{nil, "2FA is on for every owner now."}])

      thread_of("disk-and-waits", [
        {nil, "The volume is at 2.1 GB of 3, and a retry waits 2s."},
        {nil, "It took 3 tries, 4 of them slow, 10 in all; fa la la."}
      ])

      backup = thread_of("night-jobs", [{nil, "The 3am backup ran long."}])

      for {q, t} <- [{"2fa", fa}, {"3am backup", backup}] do
        answer = found(c.mara, q)
        assert Enum.map(answer["results"], & &1["id"]) == [t], q
        assert answer["matched"] == "all", q
      end

      for q <- ["3d", "4k", "10x"] do
        assert found(c.mara, q)["count"] == 0, q
      end
    end

    test "20. past the first twenty: offset and next", c do
      ids = for n <- 1..25, do: thread_of("ocelot-#{n}", [{nil, "An ocelot, number #{n}."}])

      first = found(c.mara, "ocelot")
      assert first["count"] == 25
      assert length(first["results"]) == 20
      assert first["offset"] == 0 and first["next"] == 20

      rest = person_get(c.mara, "/search?q=ocelot&offset=20") |> ok!()
      assert length(rest["results"]) == 5
      assert rest["offset"] == 20 and rest["next"] == nil and rest["count"] == 25
      assert Enum.sort(Enum.map(first["results"] ++ rest["results"], & &1["id"])) == Enum.sort(ids)

      assert %{"results" => [], "next" => nil} = person_get(c.mara, "/search?q=ocelot&offset=40") |> ok!()
      # Not a whole number from 0: the beginning.
      assert (person_get(c.mara, "/search?q=ocelot&offset=-3") |> ok!())["offset"] == 0
    end
  end

  describe "skills, a third kind" do
    setup do
      skill = fn name, description, body ->
        text = "---\nname: #{name}\ndescription: #{description}\n---\n\n#{body}\n"
        %{"name" => name, "sha256" => Base.encode16(:crypto.hash(:sha256, text), case: :lower), "body" => text}
      end

      agent_post("/skills/sync", %{
        "commit" => String.duplicate("c", 40),
        "skills" => [
          skill.(
            "mocks-first",
            "Use when a request changes how a screen looks, before any build is briefed.",
            "# Mocks first\n\nA build costs a build agent's time; a mock costs minutes.\n\n## The grid\n\nOffer the stills in the thread as a grid, and read the review a person sends back."
          ),
          skill.(
            "independent-review",
            "Use when a change needs a second reader before merge. Covers who reviews and when a verdict makes it ready.",
            "# Independent review\n\nA build agent reads its own diff through the reasons it wrote it.\n\n## The verdict\n\nReady, or the findings that block it."
          )
        ]
      })
      |> ok!()

      :ok
    end

    defp kinds(answer), do: Enum.map(answer["results"], &{&1["kind"], &1["name"] || &1["title"]})

    test "22. a skill by its name, as written or as words: that skill first", c do
      for q <- ["mocks-first", "mocks first", "independent review"] do
        answer = both(c.mara, q)
        assert {"skill", _} = hd(kinds(answer)), q
        assert answer["matched"] == "all", q
      end

      assert hd(kinds(both(c.mara, "mocks first"))) == {"skill", "mocks-first"}
    end

    test "23. words only in what a skill is for: the skill, its description marked", c do
      answer = both(c.mara, "second reader")
      assert kinds(answer) == [{"skill", "independent-review"}]
      assert top(answer)["matched_in"] == ["description"]
      assert marked(top(answer)["description_parts"]) =~ "needs a [second] [reader] before merge"
    end

    test "24. words in a skill's text: quoted under its heading", c do
      answer = both(c.mara, "findings that block")
      assert kinds(answer) == [{"skill", "independent-review"}]
      assert [%{"heading" => "The verdict", "parts" => parts}] = top(answer)["snippets"]
      assert marked(parts) =~ "[findings] that [block]"
    end

    test "25. a remembered phrase in a skill", c do
      answer = both(c.mara, ~s("a mock costs minutes"))
      assert kinds(answer) == [{"skill", "mocks-first"}]
      assert answer["matched"] == "all"
    end

    test "26. a mistyped word only a skill holds: read as the nearest, and said so", c do
      answer = both(c.mara, "verdcit")
      assert answer["matched"] == "near"
      assert answer["read"]["near"] == "verdict"
      assert kinds(answer) == [{"skill", "independent-review"}]
    end

    test "27. a word skills and threads share: all of them, one list; in:skills keeps the skills", c do
      answer = both(c.mara, "grid")
      assert {"thread", "mock-grid-crop-marks"} in kinds(answer)
      assert {"skill", "mocks-first"} in kinds(answer)
      assert answer["counts"]["skills"] == 1
      assert kinds(both(c.mara, "grid in:skills")) == [{"skill", "mocks-first"}]
    end
  end

  describe "skills among an ordinary word's results" do
    # A skill is long prose that says common words often; what it is for
    # lists when to use it. Neither may crowd out the thread that says
    # the word once (`Aveline.Skills.Search.matches/3`).
    setup do
      skill = fn name, description, body ->
        text = "---\nname: #{name}\ndescription: #{description}\n---\n\n# #{name}\n\n#{body}\n"
        %{"name" => name, "sha256" => Base.encode16(:crypto.hash(:sha256, text), case: :lower), "body" => text}
      end

      often = fn word, n -> Enum.map_join(1..n, " ", fn i -> "Rule #{i}: the #{word} comes first." end) end

      agent_post("/skills/sync", %{
        "commit" => String.duplicate("d", 40),
        "skills" => [
          skill.(
            "unit-tests-first",
            "Use when about to write, change or delete a test. Covers which tests to reach for.",
            often.("tests", 9) <> " " <> often.("name", 6)
          ),
          skill.(
            "pure-core",
            "Use when a function wants the database in the middle of a decision. Shows how to keep tests fast.",
            often.("tests", 7) <> " " <> often.("error", 8) <> " " <> often.("name", 5)
          ),
          skill.(
            "shipping",
            "Use when a pull request is ready to merge and a release is about to go live.",
            often.("release", 9) <> " " <> often.("error", 4)
          ),
          skill.(
            "accessibility",
            "Use when building or reviewing controls, focus and contrast.",
            often.("name", 12) <> " " <> often.("error", 6) <> " " <> often.("release", 3)
          )
        ]
      })
      |> ok!()

      red = thread(token(), "ci-is-red")
      text(red, nil, "The tests fail one run in five with a timeout error.")
      notes = thread(token(), "notes-page")
      text(notes, nil, "Each release lists its threads by name.")
      :ok
    end

    defp order(answer), do: Enum.map(answer["results"], &(&1["name"] || &1["title"]))

    test "28. tests: the skill named for them, then the thread, then skills that only mention them", c do
      assert ["unit-tests-first", "ci-is-red", "pure-core"] = order(both(c.mara, "tests"))
    end

    test "29. error: the thread that says it before every skill that says it often", c do
      assert ["ci-is-red", "pure-core", "accessibility", "shipping"] = order(both(c.mara, "error"))
    end

    test "30. release: the thread, then the skill that is for it, then one that mentions it", c do
      answer = both(c.mara, "release")
      mine = Enum.filter(order(answer), &(&1 in ["notes-page", "shipping", "accessibility"]))
      assert mine == ["notes-page", "shipping", "accessibility"]
      assert Enum.find_index(order(answer), &(&1 == "shipping")) > Enum.find_index(order(answer), &(&1 == "notes-page"))
      # No skill comes before a thread or a doc.
      kinds = Enum.map(answer["results"], & &1["kind"])
      assert kinds == Enum.reject(kinds, &(&1 == "skill")) ++ Enum.filter(kinds, &(&1 == "skill"))
    end

    test "31. name: the thread first; the skills by how often they say it", c do
      answer = both(c.mara, "name")
      kinds = Enum.map(answer["results"], & &1["kind"])
      assert kinds == Enum.reject(kinds, &(&1 == "skill")) ++ Enum.filter(kinds, &(&1 == "skill"))
      assert "notes-page" in order(answer)
      assert Enum.take(order(answer), -3) == ["accessibility", "unit-tests-first", "pure-core"]
    end

    test "44. an agent's search of the skills: the Desk's order under Skills, word for word", c do
      # (Words no thread here holds beside a skill's: with a thread that
      # holds some of them the Desk lists the any-word skills beside it,
      # and an agent's search, which reads the skills alone, answers as
      # the Desk does where no doc and no thread holds a word.)
      for q <- ["tests", "error", "release", "name", "shipping", "accessibility", "tests error"] do
        desk = both(c.mara, q, "&in=skills")
        agent = agent_get("/skills?q=" <> URI.encode_www_form(q)) |> ok!()
        typing = agent_get("/skills?prefix=1&q=" <> URI.encode_www_form(q)) |> ok!()

        assert {Enum.map(agent["skills"], & &1["name"]), agent["matched"]} == {order(desk), desk["matched"]}, q
        assert Enum.map(typing["skills"], & &1["name"]) == order(desk), q
      end

      # The skill named for the word first, then those that are for it, then those that mention it.
      assert ["unit-tests-first", "pure-core" | _] =
               Enum.map((agent_get("/skills?q=tests") |> ok!())["skills"], & &1["name"])
    end

    test "32. shipping, accessibility: a skill's own name is a title, so the skill is first", c do
      assert hd(order(both(c.mara, "shipping"))) == "shipping"
      assert hd(order(both(c.mara, "accessibility"))) == "accessibility"
      assert top(both(c.mara, "shipping"))["kind"] == "skill"
    end
  end

  describe "a skill's long text against the thread or doc named for the words" do
    # A SKILL.md of two thousand words holds most sets of three words
    # somewhere. That alone does not make the search one of every word
    # (`Aveline.Search.Rules.merge/6`): the thread or doc named for two
    # of the words is still found, and comes first.
    setup do
      skill = fn name, description, body ->
        text = "---\nname: #{name}\ndescription: #{description}\n---\n\n# #{name}\n\n#{body}\n"
        %{"name" => name, "sha256" => Base.encode16(:crypto.hash(:sha256, text), case: :lower), "body" => text}
      end

      agent_post("/skills/sync", %{
        "commit" => String.duplicate("e", 40),
        "skills" => [
          skill.(
            "accessibility",
            "Use when building or reviewing controls, focus and contrast.",
            "Every control is reached by the keyboard. Keep a list of the shortcuts a page adds. " <>
              "A list of headings helps. The keyboard is the first test. Shortcuts never trap focus."
          ),
          skill.(
            "postgres-migrations",
            "Use when adding or changing a migration.",
            "A change to a table takes a lock; set a lock timeout so a migration gives up with an error. " <>
              "Plan each change. A pricing table is an example of one that needs a plan for every change."
          ),
          skill.(
            "postgres-queries",
            "Use when writing a query that reads a big table.",
            "How a search works: an index, then filters. A migration that waits on a lock ends in a timeout error. " <>
              "Filters that cannot use the index make the search slow. Explain how it works in the pull request."
          ),
          skill.(
            "independent-review",
            "Use when a change is ready for a second reader.",
            "A review of a doc reads what the doc pins down. The pins in a review are the lines to check."
          ),
          skill.(
            "mocks-first",
            "Use when a screen is new. Draw the review before the doc.",
            "The doc for a screen pins its states; a review of the mocks comes before any code."
          ),
          skill.(
            "tide-tables",
            "Use when someone asks when the slip is dry. Covers reading the almanac at low water.",
            "Count the rows on the east pile."
          )
        ]
      })
      |> ok!()

      for {title, line} <- [
            {"keyboard-shortcuts", "Which keys should the keyboard shortcuts be?"},
            {"pricing-plan", "The pricing plan moves to three tiers."},
            {"migration-lock-timeout", "The migration hit its lock timeout on deploy."},
            {"doc-pins", "Doc pins: a doc pinned to a thread."}
          ] do
        text(thread(token(), title), nil, line)
      end

      for {title, body} <- [
            {"Keyboard shortcuts", "Slash opens the search. J and K move between threads."},
            {"How search works", "One box, every kind of result, ranked together."}
          ] do
        agent_post("/docs", %{"title" => title, "body" => body, "why" => "For the team.", "questions" => [title <> "?"]})
        |> ok!()
      end

      :ok
    end

    defp first_then_skill(user, q, firsts, skill, strict \\ false) do
      answer = both(user, q)
      names = order(answer)
      assert answer["matched"] == "any", inspect({q, names})
      for first <- firsts, do: assert(first in names, inspect({q, names}))
      assert skill in names, inspect({q, names})
      at = fn name -> Enum.find_index(names, &(&1 == name)) end
      for first <- firsts, do: assert(at.(first) < at.(skill), inspect({q, names}))
      # (`strict`: no skill before any thread or doc at all.)
      kinds = Enum.map(answer["results"], & &1["kind"])

      if strict do
        assert kinds == Enum.reject(kinds, &(&1 == "skill")) ++ Enum.filter(kinds, &(&1 == "skill")),
               inspect({q, names})
      end

      answer
    end

    test "33. keyboard shortcuts list: the thread and the doc of that name, then the skill whose text holds all three",
         c do
      answer =
        first_then_skill(
          c.mara,
          "keyboard shortcuts list",
          ["keyboard-shortcuts", "Keyboard shortcuts"],
          "accessibility"
        )

      assert answer["counts"]["threads"] >= 1 and answer["counts"]["docs"] >= 1 and answer["counts"]["skills"] >= 1
    end

    test "34. pricing plan change: the thread, then the skill", c do
      first_then_skill(c.mara, "pricing plan change", ["pricing-plan"], "postgres-migrations")
    end

    test "35. how search works filters: the doc, then the skill", c do
      first_then_skill(c.mara, "how search works filters", ["How search works"], "postgres-queries")
    end

    test "36. migration lock timeout error: the thread, then the skills", c do
      first_then_skill(c.mara, "migration lock timeout error", ["migration-lock-timeout"], "postgres-queries")
    end

    test "37. doc pins review: the thread, then the two skills", c do
      # (`independent-review` is named for one of the words, as a doc
      # titled "Review" would be: it comes before a thread that only
      # says one of them, after the thread named for two.)
      answer = first_then_skill(c.mara, "doc pins review", ["doc-pins"], "independent-review", false)
      assert "mocks-first" in order(answer)
      assert hd(order(answer)) == "doc-pins"
    end

    test "38. a skill whose name and what it is for hold every word: a search of every word, the skill alone", c do
      answer = both(c.mara, "tide tables almanac")
      assert answer["matched"] == "all"
      assert order(answer) == ["tide-tables"]
      assert answer["counts"] == %{"docs" => 0, "threads" => 0, "skills" => 1}

      # Wholly in what it is for, two words: it counts as a message that
      # says them, and the search is one of every word.
      answer = both(c.mara, "slip almanac")
      assert answer["matched"] == "all"
      assert order(answer) == ["tide-tables"]
    end

    test "41. a quote around one word, or bare words beside a phrase, is no phrase search: the thread still first", c do
      first_then_skill(
        c.mara,
        ~s("keyboard" shortcuts list),
        ["keyboard-shortcuts", "Keyboard shortcuts"],
        "accessibility"
      )

      first_then_skill(c.mara, ~s("migration" lock timeout error), ["migration-lock-timeout"], "postgres-queries")
      answer = first_then_skill(c.mara, ~s("lock timeout" pricing plan), ["pricing-plan"], "postgres-migrations", false)
      assert "migration-lock-timeout" in order(answer)
      # One quoted phrase and nothing else: found as typed, the skill alone.
      answer = both(c.mara, ~s("pricing table is an example"))
      assert answer["matched"] == "all"
      assert order(answer) == ["postgres-migrations"]
    end

    test "42. a skill named for one word does not stand before the thread titled for three", c do
      answer = both(c.mara, "migration lock timeout error")
      assert hd(order(answer)) == "migration-lock-timeout"
      assert Enum.find_index(order(answer), &(&1 == "postgres-migrations")) > 0
    end

    test "43. a skill whose text holds every word stands above what holds one of them, and says so", c do
      text(thread(token(), "harbour-notes"), nil, "The pile by the east wall needs paint.")
      answer = both(c.mara, "east pile rows")
      assert answer["matched"] == "any"
      assert order(answer) == ["tide-tables", "harbour-notes"]
      assert hd(answer["results"])["every"] == true
    end

    test "45. an agent's search of the skills: a skill whose text holds every word is found, every word", _c do
      # Nothing but skills is searched, so the skills that hold every word are the answer.
      for {q, first} <- [
            {"keyboard shortcuts list", "accessibility"},
            {"migration lock timeout error", "postgres-migrations"},
            {"tide tables almanac", "tide-tables"},
            {"slip almanac", "tide-tables"}
          ] do
        agent = agent_get("/skills?q=" <> URI.encode_www_form(q)) |> ok!()
        assert agent["matched"] == "all", q
        assert hd(agent["skills"])["name"] == first, q
        refute Map.has_key?(agent, "hint"), q
      end

      some = agent_get("/skills?q=" <> URI.encode_www_form("almanac quetzal")) |> ok!()
      assert some["matched"] == "any"
      assert hd(some["skills"])["name"] == "tide-tables"
      assert some["hint"] =~ "No result holds every word"
    end

    test "39. only a skill's text holds the words, and nothing else holds any: the skill, every word", c do
      answer = both(c.mara, "east pile rows")
      assert answer["matched"] == "all"
      assert order(answer) == ["tide-tables"]
    end

    test "40. under the Skills chip the same skills are listed, and the chips count the same", c do
      all = both(c.mara, "keyboard shortcuts list")
      skills = both(c.mara, "keyboard shortcuts list", "&in=skills")
      assert skills["counts"] == all["counts"]
      assert "accessibility" in order(skills)
      assert Enum.all?(skills["results"], &(&1["kind"] == "skill"))
    end
  end
end
