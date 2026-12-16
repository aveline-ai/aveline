defmodule Aveline.Jpegs do
  @moduledoc """
  JPEGs written by hand for the tests: real ones (a browser draws them: a
  flat square of one colour), from pieces a test can take out, put in,
  repeat or cut (`Aveline.Photos.Jpeg`; `test/aveline/photos_jpeg_test.exs`
  has cjpeg's and a canvas's checked the same way by hand).

  `pieces/1` gives the file as a list, in order: `{:segment, marker,
  body}`, or `{:raw, bytes}` (a scan's coded data, the start, the end).
  `encode/1` writes a list of them.
  """

  @type piece :: {:segment, byte(), binary()} | {:raw, binary()}

  # One code of one bit for "nothing" (class and slot first): the DC's
  # also has a two-bit code for a difference of eight bits.
  @dc <<0x00, 1, 1, 0::size(14)-unit(8), 0, 8>>
  @ac <<0x10, 1, 0::size(15)-unit(8), 0>>

  @doc """
  The pieces of a square photo of one flat colour. Options: `side`
  (512), `shade` (128 to 255: how light; tells one photo from another),
  `progressive` (false), `restart` (0, or every how many blocks),
  `grey` (false: one component).
  """
  @spec pieces(keyword()) :: [piece()]
  def pieces(opts \\ []) do
    side = Keyword.get(opts, :side, 512)
    shade = Keyword.get(opts, :shade, 200)
    progressive? = Keyword.get(opts, :progressive, false)
    restart = Keyword.get(opts, :restart, 0)
    ids = if Keyword.get(opts, :grey, false), do: [1], else: [1, 2, 3]
    n = length(ids)
    blocks = div(side + 7, 8) ** 2
    frame = <<8, side::16, side::16, n>> <> for(id <- ids, into: <<>>, do: <<id, 0x11, 0>>)

    [
      {:raw, <<0xFF, 0xD8>>},
      {:segment, 0xDB, <<0>> <> :binary.copy(<<1>>, 64)},
      {:segment, if(progressive?, do: 0xC2, else: 0xC0), frame},
      {:segment, 0xC4, @dc <> @ac}
    ] ++
      if(restart > 0, do: [{:segment, 0xDD, <<restart::16>>}], else: []) ++
      scans(ids, blocks, shade, restart, progressive?) ++ [{:raw, <<0xFF, 0xD9>>}]
  end

  @doc "The whole file (the options of `pieces/1`)."
  @spec photo(keyword()) :: binary()
  def photo(opts \\ []), do: opts |> pieces() |> encode()

  @doc "The pieces written out."
  @spec encode([piece()]) :: binary()
  def encode(pieces) do
    Enum.map_join(pieces, fn
      {:segment, marker, body} -> <<0xFF, marker, byte_size(body) + 2::16, body::binary>>
      {:raw, bytes} -> bytes
    end)
  end

  defp scans(ids, blocks, shade, restart, false),
    do: [scan(ids, 0, 63), {:raw, coded(blocks, length(ids), shade, restart, 1)}]

  defp scans(ids, blocks, shade, restart, true) do
    [scan(ids, 0, 0), {:raw, coded(blocks, length(ids), shade, restart, 0)}] ++
      Enum.flat_map(ids, &[scan([&1], 1, 63), {:raw, intervals(blocks, restart, fn n -> <<0::size(n)>> end)}])
  end

  defp scan(ids, from, to) do
    {:segment, 0xDA, <<length(ids)>> <> for(id <- ids, into: <<>>, do: <<id, 0x00>>) <> <<from, to, 0>>}
  end

  # Each block of each component: its DC's difference (the first block of
  # an interval carries the shade, the rest none), then `ac` bits that say
  # there is nothing more.
  defp coded(blocks, n, shade, restart, ac) do
    diff = min(max((shade - 128) * 8, 128), 255)

    intervals(blocks, restart, fn count ->
      first = <<0b10::2, diff::8, 0::size(ac), 0::size((n - 1) * (1 + ac))>>
      <<first::bitstring, 0::size((count - 1) * n * (1 + ac))>>
    end)
  end

  # The blocks cut into intervals, each ended on a byte (filled with ones)
  # and parted by restart markers 0 to 7 and round.
  defp intervals(blocks, 0, write), do: padded(write.(blocks))

  defp intervals(blocks, every, write) do
    starts = Enum.to_list(0..(blocks - 1)//every)

    starts
    |> Enum.with_index()
    |> Enum.map_join(fn {at, i} ->
      mark = if i == 0, do: <<>>, else: <<0xFF, 0xD0 + rem(i - 1, 8)>>
      mark <> padded(write.(min(every, blocks - at)))
    end)
  end

  defp padded(bits) do
    short = rem(8 - rem(bit_size(bits), 8), 8)
    ones = Bitwise.bsl(1, short) - 1
    :binary.replace(<<bits::bitstring, ones::size(short)>>, <<0xFF>>, <<0xFF, 0x00>>, [:global])
  end
end
