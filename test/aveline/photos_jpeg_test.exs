defmodule Aveline.PhotosJpegTest do
  @moduledoc """
  The JPEG a person sends, taken apart and written again
  (`Aveline.Photos.Jpeg`), against hostile input. Each kind of file that
  is kept; each thing that is dropped; each thing that is refused; and
  properties over thousands of made-up files: whatever goes in, what
  comes out holds only what drawing needs, and the time it takes grows
  with the size and no faster.
  """
  use ExUnit.Case, async: true

  alias Aveline.Jpegs
  alias Aveline.Photos.Jpeg

  @start <<0xFF, 0xD8>>
  @finish <<0xFF, 0xD9>>
  @jfif <<0xFF, 0xE0, 16::16, "JFIF", 0, 1, 1, 0, 1::16, 1::16, 0, 0>>

  # What every file kept opens with, then the file's own pieces.
  defp kept(<<@start, rest::binary>>), do: @start <> @jfif <> rest

  defp insert(pieces, at, piece), do: List.insert_at(pieces, at, piece)
  defp app(n, body), do: {:segment, 0xE0 + n, body}

  # A walk of its own over a file that was kept: the markers in order, or
  # a crash when anything is out of place.
  defp walk(<<@start, rest::binary>>), do: walk(rest, [])

  defp walk(@finish, found), do: Enum.reverse(found)

  defp walk(<<0xFF, marker, length::16, rest::binary>>, found) do
    <<body::binary-size(length - 2), rest::binary>> = rest
    rest = if marker == 0xDA, do: after_coded(rest), else: rest
    walk(rest, [{marker, body} | found])
  end

  defp after_coded(<<0xFF, 0x00, rest::binary>>), do: after_coded(rest)
  defp after_coded(<<0xFF, m, rest::binary>>) when m in 0xD0..0xD7, do: after_coded(rest)
  defp after_coded(<<0xFF, _, _::binary>> = rest), do: rest
  defp after_coded(<<_, rest::binary>>), do: after_coded(rest)

  describe "what is kept" do
    for {name, opts} <- [
          {"baseline, three components", []},
          {"progressive", [progressive: true]},
          {"with restart markers", [restart: 64]},
          {"progressive with restart markers", [progressive: true, restart: 100]},
          {"one component", [grey: true]},
          {"progressive, one component", [grey: true, progressive: true]}
        ] do
      test "#{name}: byte for byte, under a JFIF segment of ours" do
        photo = Jpegs.photo(unquote(opts))
        assert {:ok, %{bytes: bytes, size: {512, 512}}} = Jpeg.rebuild(photo)
        assert bytes == kept(photo)
        # Again: nothing more to take out.
        assert {:ok, %{bytes: ^bytes}} = Jpeg.rebuild(bytes)
      end
    end

    test "the size is the frame's, whatever it is" do
      assert {:ok, %{size: {64, 64}}} = Jpeg.rebuild(Jpegs.photo(side: 64))
    end

    test "one table a segment or several, in any order before the scan" do
      [start, quant, frame, {:segment, 0xC4, <<dc::binary-size(19), ac::binary>>} | rest] = Jpegs.pieces()
      parted = [start, {:segment, 0xC4, ac}, frame, {:segment, 0xC4, dc}, quant | rest]
      assert {:ok, %{bytes: bytes}} = Jpeg.rebuild(Jpegs.encode(parted))
      assert bytes == kept(Jpegs.encode(parted))
    end

    test "a wide quantization table (two bytes a value)" do
      pieces = List.replace_at(Jpegs.pieces(), 1, {:segment, 0xDB, <<0x10>> <> :binary.copy(<<0, 1>>, 64)})
      assert {:ok, _} = Jpeg.rebuild(Jpegs.encode(pieces))
    end
  end

  describe "what is dropped" do
    test "every APP segment and a comment, wherever it stands between segments" do
      pieces = Jpegs.pieces(progressive: true)
      clean = kept(Jpegs.encode(pieces))
      exif = "Exif" <> <<0, 0>> <> "GPS 48.8584 N, 2.2945 E"

      # After the start, between tables, between scans, before the end
      # (never inside a scan: there it is no segment).
      for {piece, at} <- Enum.with_index(pieces),
          elem(piece, 0) == :segment or at == length(pieces) - 1,
          n <- 0..15 do
        assert {:ok, %{bytes: ^clean}} = pieces |> insert(at, app(n, exif)) |> Jpegs.encode() |> Jpeg.rebuild()

        assert {:ok, %{bytes: ^clean}} =
                 pieces |> insert(at, {:segment, 0xFE, exif}) |> Jpegs.encode() |> Jpeg.rebuild()
      end
    end

    test "a thumbnail within APP data, a whole JPEG of its own" do
      thumbnail = Jpegs.photo(side: 64, shade: 140)
      clean = kept(Jpegs.photo())
      pieces = insert(Jpegs.pieces(), 1, app(1, "Exif" <> <<0, 0>> <> thumbnail))
      assert {:ok, %{bytes: ^clean}} = pieces |> Jpegs.encode() |> Jpeg.rebuild()
    end

    test "an APP segment that is empty, and one as long as a segment can be" do
      clean = kept(Jpegs.photo())

      for body <- ["", :binary.copy("x", 65_533)] do
        pieces = insert(Jpegs.pieces(), 1, app(2, body))
        assert {:ok, %{bytes: ^clean}} = pieces |> Jpegs.encode() |> Jpeg.rebuild()
      end
    end

    test "fill bytes before a marker, one or thousands" do
      pieces = Jpegs.pieces()
      clean = kept(Jpegs.encode(pieces))

      # Every marker but the start's; before the end too, where the fill
      # follows the coded data.
      for at <- 1..(length(pieces) - 1), at != 5, n <- [1, 2, 5_000] do
        filled = insert(pieces, at, {:raw, :binary.copy(<<0xFF>>, n)})
        assert {:ok, %{bytes: ^clean}} = filled |> Jpegs.encode() |> Jpeg.rebuild()
      end
    end

    test "whatever follows the end: bytes, a page, an archive, a second photo" do
      clean = kept(Jpegs.photo())

      for tail <- [<<0>>, "<!doctype html><script>alert(1)</script>", "PK" <> <<3, 4>>, Jpegs.photo(shade: 130)] do
        assert {:ok, %{bytes: ^clean}} = Jpeg.rebuild(Jpegs.photo() <> tail)
      end
    end

    test "a polyglot: a page in a comment that opens the file, closed in what follows the end" do
      pieces = insert(Jpegs.pieces(), 1, {:segment, 0xFE, "--><html><script>/*"})
      assert {:ok, %{bytes: bytes}} = Jpeg.rebuild(Jpegs.encode(pieces) <> "*/alert(1)</script></html>")
      refute bytes =~ "script"
    end
  end

  describe "what is refused" do
    defp refused(pieces) when is_list(pieces), do: pieces |> Jpegs.encode() |> refused()

    defp refused(bytes) do
      assert {:error, reason} = Jpeg.rebuild(bytes)
      reason
    end

    test "what is no JPEG" do
      for bytes <- ["", <<0xFF>>, "GIF89a", "<svg/>", <<0x89, "PNG">>, " " <> Jpegs.photo()] do
        assert refused(bytes) == :not_a_jpeg
      end
    end

    test "cut short, at every byte" do
      for opts <- [[side: 64], [side: 64, progressive: true, restart: 8]], photo = Jpegs.photo(opts) do
        for n <- 2..(byte_size(photo) - 1) do
          assert refused(binary_part(photo, 0, n)) in [:truncated, :malformed, :misplaced], "#{n} bytes"
        end
      end
    end

    test "an end before any picture, or before every component of it" do
      assert refused(@start <> @finish) == :misplaced
      assert refused(Enum.take(Jpegs.pieces(), 4) ++ [{:raw, @finish}]) == :misplaced

      # A scan of the first component alone, then the end.
      pieces = Jpegs.pieces()
      one = pieces |> List.replace_at(4, {:segment, 0xDA, <<1, 1, 0, 0, 63, 0>>})
      assert refused(one) == :truncated
    end

    test "a length that says less than itself, or more than there is" do
      for length <- [0, 1], do: assert(refused(<<@start, 0xFF, 0xE1, length::16, "x">>) == :malformed)
      assert refused(<<@start, 0xFF, 0xE1, 65_535::16, "Exif">>) == :truncated
      assert refused(<<@start, 0xFF, 0xE1, 0>>) == :truncated
    end

    test "a byte between segments that starts no marker" do
      for at <- [1, 2, 3, 4], do: assert(Jpegs.pieces() |> insert(at, {:raw, "x"}) |> refused() == :malformed)
    end

    test "tables that do not add up" do
      [_, quant, _, huffman | _] = pieces = Jpegs.pieces()
      {:segment, 0xDB, q} = quant
      {:segment, 0xC4, h} = huffman
      <<head, _first, counts::binary-size(15), symbols::binary>> = h

      for body <- [
            "",
            q <> "x",
            binary_part(q, 0, 64),
            <<4>> <> binary_part(q, 1, 64),
            <<0x20>> <> binary_part(q, 1, 64)
          ] do
        assert pieces |> List.replace_at(1, {:segment, 0xDB, body}) |> refused() == :malformed
      end

      for body <- [
            "",
            h <> "x",
            binary_part(h, 0, 10),
            # Slot 4; class 2; no codes; three codes of one bit.
            <<4>> <> binary_part(h, 1, byte_size(h) - 1),
            <<0x20>> <> binary_part(h, 1, byte_size(h) - 1),
            <<0, 0::size(16)-unit(8)>>,
            <<head, 3, counts::binary, symbols::binary, 1, 2>>
          ] do
        assert pieces |> List.replace_at(3, {:segment, 0xC4, body}) |> refused() == :malformed
      end
    end

    test "a frame that does not add up, a second one, and none before the scan" do
      pieces = Jpegs.pieces()

      for frame <- [
            <<8, 512::16, 512::16, 3, 1, 0x11, 0>>,
            <<8, 512::16, 512::16, 1, 1, 0x11, 0, 0>>,
            <<8, 0::16, 512::16, 1, 1, 0x11, 0>>,
            <<8, 512::16, 0::16, 1, 1, 0x11, 0>>,
            # A component twice; sampled by 0 and by 5; table 4; more blocks than a unit holds.
            <<8, 512::16, 512::16, 3, 1, 0x11, 0, 1, 0x11, 0, 3, 0x11, 0>>,
            <<8, 512::16, 512::16, 1, 1, 0x01, 0>>,
            <<8, 512::16, 512::16, 1, 1, 0x15, 0>>,
            <<8, 512::16, 512::16, 1, 1, 0x11, 4>>,
            <<8, 512::16, 512::16, 3, 1, 0x44, 0, 2, 0x11, 0, 3, 0x11, 0>>
          ] do
        assert pieces |> List.replace_at(2, {:segment, 0xC0, frame}) |> refused() == :malformed
      end

      assert pieces |> insert(3, Enum.at(pieces, 2)) |> refused() == :misplaced
      assert pieces |> List.delete_at(2) |> refused() == :misplaced
    end

    test "kinds no canvas writes: lossless, arithmetic, differential, twelve bits, CMYK, a height given later" do
      pieces = Jpegs.pieces()
      {:segment, 0xC0, frame} = Enum.at(pieces, 2)

      for marker <- [
            0xC3,
            0xC5,
            0xC6,
            0xC7,
            0xC8,
            0xC9,
            0xCA,
            0xCB,
            0xCC,
            0xCD,
            0xCE,
            0xCF,
            0xDC,
            0xDE,
            0xDF,
            0xF0,
            0x02
          ] do
        assert pieces |> List.replace_at(2, {:segment, marker, frame}) |> refused() == :unsupported
      end

      <<8, rest::binary>> = frame
      assert pieces |> List.replace_at(2, {:segment, 0xC1, <<12>> <> rest}) |> refused() == :unsupported
      cmyk = <<8, 512::16, 512::16, 4, 1, 0x11, 0, 2, 0x11, 0, 3, 0x11, 0, 4, 0x11, 0>>
      assert pieces |> List.replace_at(2, {:segment, 0xC0, cmyk}) |> refused() == :unsupported
    end

    test "markers that do not belong: a second start, a restart outside a scan, 01, 00" do
      for marker <- [0xD8, 0xD0, 0xD7, 0x01, 0x00], at <- 1..4 do
        assert Jpegs.pieces() |> insert(at, {:raw, <<0xFF, marker>>}) |> refused() == :misplaced
      end

      # A whole photo inside a photo, not in a segment's data.
      assert Jpegs.pieces() |> insert(3, {:raw, Jpegs.photo()}) |> refused() == :misplaced
    end

    test "restarts with no interval given, out of turn, or an interval that does not add up" do
      pieces = Jpegs.pieces(restart: 64)
      assert pieces |> List.delete_at(4) |> refused() == :misplaced
      assert pieces |> List.replace_at(4, {:segment, 0xDD, <<0::16>>}) |> refused() == :misplaced
      assert pieces |> List.replace_at(4, {:segment, 0xDD, <<1>>}) |> refused() == :malformed

      {:raw, coded} = Enum.at(pieces, 6)
      swapped = :binary.replace(coded, <<0xFF, 0xD1>>, <<0xFF, 0xD2>>)
      assert pieces |> List.replace_at(6, {:raw, swapped}) |> refused() == :misplaced
    end

    test "a scan that does not add up, names no component, or reads a table nobody wrote" do
      pieces = Jpegs.pieces()

      for scan <- [
            "",
            <<0, 0, 63, 0>>,
            <<3, 1, 0, 2, 0, 0, 63, 0>>,
            <<4, 1, 0, 2, 0, 3, 0, 4, 0, 0, 63, 0>>,
            <<1, 9, 0, 0, 63, 0>>,
            <<2, 1, 0, 1, 0, 0, 63, 0>>,
            <<3, 1, 0x10, 2, 0, 3, 0, 0, 63, 0>>,
            <<3, 1, 0x01, 2, 0, 3, 0, 0, 63, 0>>,
            # Baseline carries every coefficient, whole.
            <<3, 1, 0, 2, 0, 3, 0, 1, 63, 0>>,
            <<3, 1, 0, 2, 0, 3, 0, 0, 62, 0>>,
            <<3, 1, 0, 2, 0, 3, 0, 0, 63, 1>>
          ] do
        assert pieces |> List.replace_at(4, {:segment, 0xDA, scan}) |> refused() == :malformed
      end

      assert pieces |> List.delete_at(1) |> refused() == :malformed
      assert pieces |> List.delete_at(3) |> refused() == :malformed
      # No coded data at all.
      assert pieces |> List.delete_at(5) |> refused() == :malformed
      # The same component drawn twice.
      assert (Enum.take(pieces, 6) ++ Enum.slice(pieces, 4, 3)) |> refused() == :misplaced
    end

    test "a progressive scan of no band there is, of two components' bands, or before its first pass" do
      pieces = Jpegs.pieces(progressive: true)

      for scan <-
            [<<1, 1, 0, 1, 64, 0>>, <<1, 1, 0, 5, 4, 0>>, <<1, 1, 0, 0, 5, 0>>, <<2, 1, 0, 2, 0, 1, 63, 0>>] ++
              [<<1, 1, 0, 1, 63, 0x02>>, <<1, 1, 0, 1, 63, 0x0E>>] do
        pieces = List.replace_at(pieces, 6, {:segment, 0xDA, scan})

        if scan == <<1, 1, 0, 1, 63, 0x02>>,
          do: assert({:ok, _} = pieces |> Jpegs.encode() |> Jpeg.rebuild()),
          else: assert(refused(pieces) == :malformed, inspect(scan))
      end

      # The first component's band, before its DC.
      {dc, ac} = {Enum.slice(pieces, 4, 2), Enum.slice(pieces, 6, 2)}
      assert (Enum.take(pieces, 4) ++ ac ++ dc ++ [{:raw, @finish}]) |> refused() == :misplaced
    end

    test "more tables, or more scans, than any encoder writes" do
      [start, quant | rest] = Jpegs.pieces()
      assert refused([start | List.duplicate(quant, 65)] ++ rest) == :too_many

      pieces = Jpegs.pieces(progressive: true)
      again = List.flatten(List.duplicate(Enum.slice(pieces, 6, 2), 40))
      assert refused(Enum.take(pieces, 12) ++ again ++ [{:raw, @finish}]) == :too_many
    end
  end

  describe "properties, over files made up from a seed" do
    @runs 3_000

    # A file that holds marks in everything that must go: APP segments and
    # comments of any length anywhere, some holding a file of their own,
    # fill, and a tail.
    defp dressed(seed) do
      :rand.seed(:exsss, {seed, 7, 11})
      mark = "MARK" <> Integer.to_string(seed) <> "!"

      opts = [side: 64, progressive: flip(), grey: flip(), restart: Enum.random([0, 8, 13]), shade: 144 + rem(seed, 16)]

      pieces = Jpegs.pieces(opts)

      extra = fn ->
        for _ <- 1..Enum.random(0..3)//1 do
          noise = :rand.bytes(Enum.random(0..200))
          inside = Enum.random([mark, mark <> noise, noise <> mark, Jpegs.photo(side: 8) <> mark, mark <> @finish])

          Enum.random([
            app(Enum.random(0..15), inside),
            {:segment, 0xFE, inside},
            {:raw, :binary.copy(<<0xFF>>, Enum.random(1..20))}
          ])
        end
      end

      worn =
        Enum.flat_map(pieces, fn
          {:raw, <<0xFF, 0xD8>>} = start -> [start]
          {:raw, <<0xFF, 0xD9>>} = finish -> extra.() ++ [finish]
          {:raw, _} = coded -> [coded]
          segment -> extra.() ++ [segment]
        end)

      {mark, Jpegs.encode(pieces), Jpegs.encode(worn) <> Enum.random(["", mark, <<0xFF, 0xD8>> <> mark])}
    end

    defp flip, do: Enum.random([true, false])

    test "whatever is put in to be dropped, the photo comes out as it was without it" do
      for seed <- 1..div(@runs, 3) do
        {mark, plain, worn} = dressed(seed)
        assert {:ok, %{bytes: bytes}} = Jpeg.rebuild(worn), "seed #{seed}"
        assert bytes == kept(plain), "seed #{seed}"
        refute bytes =~ mark, "seed #{seed}"
      end
    end

    test "any file, however broken: refused, or kept holding only the segments that draw, and kept again the same" do
      outcomes =
        for seed <- 1..@runs do
          {_mark, _plain, worn} = dressed(seed)

          case Jpeg.rebuild(broken(worn)) do
            {:error, reason} ->
              assert reason in [:not_a_jpeg, :truncated, :malformed, :misplaced, :unsupported, :too_many]
              :refused

            {:ok, %{bytes: bytes}} ->
              assert [{0xE0, <<"JFIF", 0, _::binary-size(9)>>} | rest] = walk(bytes), "seed #{seed}"
              assert Enum.all?(rest, fn {m, _} -> m in [0xDB, 0xC4, 0xC0, 0xC1, 0xC2, 0xDD, 0xDA] end), "seed #{seed}"
              assert {:ok, %{bytes: ^bytes}} = Jpeg.rebuild(bytes), "seed #{seed}"
              :kept
          end
        end

      # The breaking is worth something: some of each.
      assert Enum.count(outcomes, &(&1 == :refused)) > 200
      assert Enum.count(outcomes, &(&1 == :kept)) > 100
    end

    defp broken(bytes), do: Enum.reduce(1..Enum.random(1..2), bytes, fn _, b -> break(b) end)

    defp break(bytes) do
      size = byte_size(bytes)
      at = Enum.random(0..size)
      <<before::binary-size(at), rest::binary>> = bytes

      case Enum.random(1..5) do
        1 -> before
        2 -> before <> :rand.bytes(Enum.random(1..4)) <> rest
        3 -> before <> binary_part(rest, min(1, byte_size(rest)), max(byte_size(rest) - 1, 0))
        4 -> before <> <<0xFF, Enum.random(0..255)>> <> rest
        5 -> before <> binary_part(bytes, div(at, 2), div(size - div(at, 2), 3)) <> rest
      end
    end

    test "noise alone, and noise after a start, is refused" do
      :rand.seed(:exsss, {1, 2, 3})

      for n <- 1..1_000, noise = :rand.bytes(rem(n, 300)) do
        assert {:error, _} = Jpeg.rebuild(noise)
        assert {:error, _} = Jpeg.rebuild(@start <> noise)
      end
    end

    # Counted in the runtime's own steps of work, not in time: twice the
    # file, twice the work.
    defp work(bytes) do
      {:reductions, before} = Process.info(self(), :reductions)
      Jpeg.rebuild(bytes)
      {:reductions, later} = Process.info(self(), :reductions)
      later - before
    end

    test "the work grows with the size and no faster, whatever the bytes are" do
      pieces = Jpegs.pieces()
      {:raw, coded} = Enum.at(pieces, 5)
      with_coded = fn extra -> pieces |> List.replace_at(5, {:raw, coded <> extra}) |> Jpegs.encode() end

      for {what, make} <- [
            {"fill", fn n -> @start <> :binary.copy(<<0xFF>>, n) end},
            {"empty APP segments", fn n -> @start <> :binary.copy(<<0xFF, 0xE1, 2::16>>, div(n, 4)) end},
            {"coded bytes", fn n -> with_coded.(:binary.copy("a", n)) end},
            {"coded FF 00", fn n -> with_coded.(:binary.copy(<<0xFF, 0>>, div(n, 2))) end},
            {"restarts",
             fn n ->
               marks = for(m <- 0xD0..0xD7, into: <<>>, do: <<0xFF, m>>)

               pieces
               |> insert(4, {:segment, 0xDD, <<1::16>>})
               |> List.replace_at(6, {:raw, "a" <> :binary.copy(marks, div(n, 16))})
               |> Jpegs.encode()
             end},
            {"a tail", fn n -> Jpegs.photo() <> :binary.copy("a", n) end}
          ] do
        small = work(make.(50_000))
        large = work(make.(200_000))
        assert large <= small * 6 + 5_000, "#{what}: #{small} for 50 KB, #{large} for 200 KB"
      end
    end
  end
end
