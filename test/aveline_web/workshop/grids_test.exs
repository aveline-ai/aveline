defmodule AvelineWeb.Workshop.GridsTest do
  @moduledoc """
  Mock grids (docs/workshop.md, "Mock grids"): an agent's images as a
  table of variants by pages, a cell missing where no image stands; up to
  24 images for a grid (ten otherwise), the same bytes either way; the
  layout checked before anything is written.

  Ported from the Workshop's `Workshop.Web.GridsTest` onto one workspace
  (`AvelineWeb.WorkshopCase`).
  """
  use AvelineWeb.WorkshopCase, async: false

  @api "/papi/workshop"

  defp grid_post(thread, n, grid) do
    agent()
    |> post(@api <> "/agent/messages", %{
      "thread_id" => to_string(thread),
      "text" => "Three looks, four pages.",
      "images" => for(_ <- 1..n, do: png_upload()),
      "grid" => Jason.encode!(grid)
    })
  end

  defp read(user, t),
    do: user |> signed_in() |> get(@api <> "/threads/#{t}") |> json_response(200)

  defp grid(cells) do
    %{
      "variants" => ["Calm modern", "Arcade", "Paper"],
      "pages" => ["Start", "Mid challenge", "Win", "Settings"],
      "cells" => cells
    }
  end

  # Every cell but Paper · Settings, in reading order.
  defp full_but_one do
    for v <- ["Calm modern", "Arcade", "Paper"],
        p <- ["Start", "Mid challenge", "Win", "Settings"],
        not (v == "Paper" and p == "Settings"),
        do: %{"variant" => v, "page" => p, "image" => 0}
  end

  defp cells(n) do
    full_but_one()
    |> Enum.take(n)
    |> Enum.with_index()
    |> Enum.map(fn {c, i} -> %{c | "image" => i} end)
  end

  test "a 3 by 4 grid with one cell missing: people read the layout, each cell an image of the message" do
    owner = account("owner")
    t = thread()
    posted = grid_post(t, 11, grid(cells(11))) |> json_response(200)
    assert length(posted["message"]["file_ids"]) == 11

    line = List.last(read(owner, t)["messages"])

    assert %{
             "variants" => ["Calm modern", "Arcade", "Paper"],
             "pages" => [_, _, _, "Settings"],
             "cells" => cells
           } = line["grid"]

    assert length(cells) == 11
    ids = Enum.map(line["images"], & &1["id"])
    assert Enum.sort(Enum.map(cells, & &1["image_id"])) == Enum.sort(ids)
    refute Enum.any?(cells, &(&1["variant"] == 2 and &1["page"] == 3))

    assert %{"variant" => 0, "page" => 0} =
             Enum.find(cells, &(&1["image_id"] == hd(Enum.sort(ids))))
  end

  test "a grid's checks, before anything is written" do
    t = thread()
    before = Repo.query!("SELECT count(*) FROM messages", []).rows

    for bad <- [
          grid(cells(3)) |> Map.put("variants", []),
          grid(cells(3)) |> Map.put("pages", ["A", "A"]),
          grid([%{"variant" => "Nope", "page" => "Start", "image" => 0}]),
          grid([
            %{"variant" => "Arcade", "page" => "Start", "image" => 0},
            %{"variant" => "Arcade", "page" => "Start", "image" => 1}
          ]),
          grid(cells(2))
        ] do
      assert grid_post(t, 3, bad) |> json_response(422)
    end

    assert Repo.query!("SELECT count(*) FROM messages", []).rows == before
  end

  test "a grid says what it asks: pick unless it says look, stored with the layout and read by people" do
    owner = account("owner")
    t = thread()
    two = [%{"variant" => "Calm modern", "page" => "Start", "image" => 0}]

    asks =
      for {said, read} <- [{:none, "pick"}, {"pick", "pick"}, {"look", "look"}] do
        grid = if said == :none, do: grid(two), else: Map.put(grid(two), "ask", said)
        id = (grid_post(t, 1, grid) |> json_response(200))["message"]["id"]
        [[stored]] = Repo.query!("SELECT ask FROM grids WHERE message_id = $1", [id]).rows
        assert stored == read, inspect(said)
        {id, read}
      end

    # The agent's own answer says a look was taken as one, and only then:
    # a pick grid's line has no such field, as before.
    for {said, field} <- [{"look", %{"ask" => "look"}}, {"pick", nil}] do
      posted = grid_post(t, 1, Map.put(grid(two), "ask", said)) |> json_response(200)
      assert posted["message"]["grid"] == field, said
      assert Map.has_key?(posted["message"], "grid") == (said == "look")
    end

    lines = read(owner, t)["messages"]

    for {id, ask} <- asks do
      assert Enum.find(lines, &(&1["id"] == id))["grid"]["ask"] == ask
    end

    # A grid from before the column (and one an older release writes
    # during a deploy) has none: it asks for a pick, as it always did.
    {old, _} = hd(asks)
    Repo.query!("UPDATE grids SET ask = NULL WHERE message_id = $1", [old])
    assert Enum.find(read(owner, t)["messages"], &(&1["id"] == old))["grid"]["ask"] == "pick"

    # Anything else is refused in words, and nothing is written.
    before = Repo.query!("SELECT count(*) FROM messages", []).rows

    for bad <- ["choose", "LOOK", "", 1, true, ["look"]] do
      conn = grid_post(t, 1, Map.put(grid(two), "ask", bad))

      assert json_response(conn, 422)["error"]["message"] ==
               "A grid's ask is pick (people choose) or look (nothing to choose).",
             inspect(bad)
    end

    assert Repo.query!("SELECT count(*) FROM messages", []).rows == before
  end

  test "up to 24 images for a grid, ten without one" do
    t = thread()

    many =
      for i <- 0..23,
          do: %{"variant" => "V#{rem(i, 6)}", "page" => "P#{div(i, 6)}", "image" => i}

    g = %{
      "variants" => for(i <- 0..5, do: "V#{i}"),
      "pages" => for(i <- 0..3, do: "P#{i}"),
      "cells" => many
    }

    assert grid_post(t, 24, g) |> json_response(200)

    assert agent()
           |> post(@api <> "/agent/messages", %{
             "thread_id" => to_string(t),
             "text" => "eleven",
             "images" => for(_ <- 1..11, do: png_upload())
           })
           |> json_response(422)
  end

  # A valid grey PNG `w` pixels wide: each image distinct, its width the
  # sign of which one it is.
  defp png(w) do
    chunk = fn type, data ->
      <<byte_size(data)::32>> <> type <> data <> <<:erlang.crc32(type <> data)::32>>
    end

    rows = for _ <- 1..2, into: <<>>, do: <<0>> <> :binary.copy(<<128>>, w)

    <<137, 80, 78, 71, 13, 10, 26, 10>> <>
      chunk.("IHDR", <<w::32, 2::32, 8, 0, 0, 0, 0>>) <>
      chunk.("IDAT", :zlib.compress(rows)) <> chunk.("IEND", <<>>)
  end

  test "each cell shows the image sent for it: cells in a shuffled order, posts at once" do
    owner = account("owner")

    # One upload at a time a caller: the deployer and two builders, at once,
    # each in a thread of its own.
    tokens =
      [token()] ++
        for name <- ["Bo", "Cy"] do
          member = account("member")
          Repo.query!("UPDATE users SET username = $2 WHERE id = $1::text::uuid", [member.id, name])
          {:ok, %{token: token}} = mint_builder(name)
          token
        end

    names = for(v <- ["A", "B", "C"], p <- ["P", "Q"], do: {v, p})

    post_one = fn {token, t, base} ->
      # Image i is (base + i) pixels wide; the cells name them out of order.
      cells =
        names
        |> Enum.with_index()
        |> Enum.map(fn {{v, p}, i} -> %{"variant" => v, "page" => p, "image" => i} end)
        |> Enum.shuffle()

      agent(build_conn(), token)
      |> post(@api <> "/agent/messages", %{
        "thread_id" => to_string(t),
        "text" => "base #{base}",
        "images" => for(i <- 0..5, do: png_upload(png(base + i))),
        "grid" => Jason.encode!(%{"variants" => ["A", "B", "C"], "pages" => ["P", "Q"], "cells" => cells})
      })
      |> json_response(200)
    end

    jobs =
      tokens
      |> Enum.with_index(1)
      |> Enum.map(fn {token, k} ->
        {token, thread(token, "T#{k}"), k * 10}
      end)

    jobs
    |> Enum.map(fn job -> fn -> post_one.(job) end end)
    |> Aveline.Concurrently.run()

    messages = Enum.flat_map(jobs, fn {_, t, _} -> read(owner, t)["messages"] end)

    for m <- messages, m["grid"] != nil do
      "base " <> base = m["body"]
      widths = Map.new(m["images"], &{&1["id"], &1["width"]})

      for c <- m["grid"]["cells"] do
        v = Enum.at(m["grid"]["variants"], c["variant"])
        p = Enum.at(m["grid"]["pages"], c["page"])
        index = Enum.find_index(names, &(&1 == {v, p}))
        assert widths[c["image_id"]] == String.to_integer(base) + index, "#{v} · #{p}"
      end
    end

    assert length(Enum.filter(messages, & &1["grid"])) == 3
  end
end
