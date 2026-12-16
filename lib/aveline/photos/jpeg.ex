defmodule Aveline.Photos.Jpeg do
  @moduledoc """
  Pure: data in, data out. A JPEG taken apart and written again from
  the parts one is drawn from, and no others (docs/api.md, "A person's
  photo"). Written against hostile input: anything it does not know is a
  refusal, never passed along.

  `rebuild/1` reads the file segment by segment, once, front to back (in
  time linear in its size), and answers a new file made of:

    * the start, and one JFIF segment of our own (the same bytes in every
      file: it says the colours are YCbCr, as a canvas writes them);
    * the quantization and Huffman tables, each parsed to its last byte
      and written again;
    * the one frame header (baseline, extended or progressive Huffman,
      8 bits, one or three components);
    * a restart interval, when it has one;
    * each scan's header and its coded data;
    * the end.

  Everything else is dropped: every APP segment (EXIF and its place,
  the thumbnail within it, XMP, a colour profile), comments, fill bytes
  before a marker, and whatever follows the end. A file that is cut
  short, whose lengths do not add up, that holds a second image, tables a
  scan needs but nobody wrote, a marker that does not belong, or more
  tables or scans than any encoder writes, is refused.

  What it cannot know, as it decodes nothing: whether the coded data is a
  picture (one that is nonsense is drawn grey or blank), nor whether every
  byte of it is drawn. It is carried as it is, so someone who means to can
  hide bytes in it, after its last block or in a table no component uses:
  harmless as it is served (an image, never run), and theirs to put there.
  What a camera or an editor adds by itself is in none of those places.
  """

  import Bitwise

  @typedoc "The frame as the header says it."
  @type size :: {width :: pos_integer(), height :: pos_integer()}

  @typedoc """
  Why a file is not one: not a JPEG at all, cut short, a segment whose
  inside does not add up, a marker that does not belong there, a kind of
  JPEG browsers do not draw, or too many tables or scans.
  """
  @type reason :: :not_a_jpeg | :truncated | :malformed | :misplaced | :unsupported | :too_many

  # No encoder comes near either; a file past them is made to cost time.
  @max_tables 64
  @max_scans 32

  @jfif <<0xFF, 0xE0, 16::16, "JFIF", 0, 1, 1, 0, 1::16, 1::16, 0, 0>>

  # What has been read so far: the frame, the tables there are (by kind
  # and slot), the restart interval, which components a scan has drawn,
  # the counts, and the new file's pieces (newest first).
  @enforce_keys [:frame, :quant, :huffman, :restart, :drawn, :tables, :scans, :out]
  defstruct @enforce_keys

  @doc "The file again, holding only the parts it is drawn from, and its size; or why it is not a JPEG to keep."
  @spec rebuild(binary()) :: {:ok, %{bytes: binary(), size: size()}} | {:error, reason()}
  def rebuild(<<0xFF, 0xD8, rest::binary>>) do
    with {:ok, %__MODULE__{frame: frame, out: out}} <- segments(rest, nothing_yet()) do
      bytes = IO.iodata_to_binary([<<0xFF, 0xD8>>, @jfif, Enum.reverse(out), <<0xFF, 0xD9>>])
      {:ok, %{bytes: bytes, size: {frame.width, frame.height}}}
    end
  end

  def rebuild(bytes) when is_binary(bytes), do: {:error, :not_a_jpeg}

  defp nothing_yet,
    do: %__MODULE__{frame: nil, quant: %{}, huffman: %{}, restart: 0, drawn: %{}, tables: 0, scans: 0, out: []}

  # ---------- Segment by segment ----------

  # A marker is FF and a byte; any number of FF before it is fill, dropped.
  defp segments(<<0xFF, rest::binary>>, file), do: marker(rest, file)
  defp segments(<<>>, _file), do: {:error, :truncated}
  defp segments(_other, _file), do: {:error, :malformed}

  defp marker(<<0xFF, rest::binary>>, file), do: marker(rest, file)
  defp marker(<<marker, rest::binary>>, file), do: segment(marker, rest, file)
  defp marker(<<>>, _file), do: {:error, :truncated}

  # The end: only once every component has been drawn. What follows it is
  # no part of the picture, and is dropped unread.
  defp segment(0xD9, _trailing, %{scans: 0}), do: {:error, :misplaced}
  defp segment(0xD9, _trailing, file), do: if(all_drawn?(file), do: {:ok, file}, else: {:error, :truncated})

  # Markers with no length: a second start, a restart outside a scan, 01, 00.
  defp segment(marker, _rest, _file) when marker == 0xD8 or marker in 0xD0..0xD7 or marker in [0x00, 0x01],
    do: {:error, :misplaced}

  defp segment(marker, <<length::16, rest::binary>>, file) when length >= 2 and byte_size(rest) >= length - 2 do
    <<body::binary-size(length - 2), rest::binary>> = rest

    case take(marker, body, file) do
      {:ok, file} -> segments(rest, file)
      {:scan, file} -> coded(rest, file)
      {:error, reason} -> {:error, reason}
    end
  end

  defp segment(_marker, <<length::16, _::binary>>, _file) when length < 2, do: {:error, :malformed}
  defp segment(_marker, _cut, _file), do: {:error, :truncated}

  # Dropped, by their length, never looked into: APP0 to APP15, a comment.
  defp take(marker, _body, file) when marker in 0xE0..0xEF or marker == 0xFE, do: {:ok, file}
  defp take(0xDB, body, file), do: quant(body, file)
  defp take(0xC4, body, file), do: huffman(body, file)
  defp take(marker, body, file) when marker in [0xC0, 0xC1, 0xC2], do: frame(marker, body, file)
  defp take(0xDD, <<interval::16>> = body, file), do: {:ok, emit(%{file | restart: interval}, 0xDD, body)}
  defp take(0xDD, _body, _file), do: {:error, :malformed}
  defp take(0xDA, body, file), do: scan(body, file)
  # Lossless, differential and arithmetic frames, arithmetic tables, a
  # height given later, hierarchies: no canvas writes them, no browser
  # draws them.
  defp take(_marker, _body, _file), do: {:error, :unsupported}

  # ---------- Tables ----------

  defp quant(<<>>, _file), do: {:error, :malformed}
  defp quant(body, file), do: quant(body, body, file)

  defp quant(<<>>, whole, file), do: {:ok, emit(file, 0xDB, whole)}
  defp quant(_rest, _whole, %{tables: n}) when n >= @max_tables, do: {:error, :too_many}

  # One byte a value (64) or two (128), in slot 0 to 3.
  defp quant(<<wide::4, slot::4, rest::binary>>, whole, file) when wide in 0..1 and slot in 0..3 do
    case rest do
      <<_values::binary-size((wide + 1) * 64), rest::binary>> ->
        quant(rest, whole, %{file | quant: Map.put(file.quant, slot, true), tables: file.tables + 1})

      _cut ->
        {:error, :malformed}
    end
  end

  defp quant(_rest, _whole, _file), do: {:error, :malformed}

  defp huffman(<<>>, _file), do: {:error, :malformed}
  defp huffman(body, file), do: huffman(body, body, file)

  defp huffman(<<>>, whole, file), do: {:ok, emit(file, 0xC4, whole)}
  defp huffman(_rest, _whole, %{tables: n}) when n >= @max_tables, do: {:error, :too_many}

  # How many codes of each length (1 to 16 bits), then their symbols.
  defp huffman(<<class::4, slot::4, counts::binary-size(16), rest::binary>>, whole, file)
       when class in 0..1 and slot in 0..3 do
    counts = :binary.bin_to_list(counts)
    symbols = Enum.sum(counts)

    with true <- symbols in 1..256 and codes_fit?(counts),
         <<_symbols::binary-size(symbols), rest::binary>> <- rest do
      huffman(rest, whole, %{file | huffman: Map.put(file.huffman, {class, slot}, true), tables: file.tables + 1})
    else
      _ -> {:error, :malformed}
    end
  end

  defp huffman(_rest, _whole, _file), do: {:error, :malformed}

  # Whether that many codes of each length exist: no length promises more
  # than the shorter codes left room for.
  defp codes_fit?(counts) do
    Enum.reduce_while(counts, 1, fn count, room ->
      left = room * 2 - count
      if left >= 0, do: {:cont, left}, else: {:halt, -1}
    end) >= 0
  end

  # ---------- The frame ----------

  defp frame(_marker, _body, %{frame: %{}}), do: {:error, :misplaced}

  defp frame(marker, <<8, height::16, width::16, n, components::binary>> = body, file)
       when n in [1, 3] and byte_size(components) == n * 3 and height > 0 and width > 0 do
    parts = for <<id, h::4, v::4, table <- components>>, do: %{id: id, h: h, v: v, table: table}
    ids = Enum.map(parts, & &1.id)
    blocks = parts |> Enum.map(&(&1.h * &1.v)) |> Enum.sum()

    if Enum.all?(parts, &(&1.h in 1..4 and &1.v in 1..4 and &1.table in 0..3)) and Enum.uniq(ids) == ids and
         blocks <= 10 do
      frame = %{
        width: width,
        height: height,
        progressive?: marker == 0xC2,
        parts: Map.new(parts, &{&1.id, &1.table})
      }

      {:ok, emit(%{file | frame: frame}, marker, body)}
    else
      {:error, :malformed}
    end
  end

  # Twelve bits, two or four components (CMYK): real, and not what a canvas writes.
  defp frame(_marker, <<precision, _size::32, n, components::binary>>, _file)
       when byte_size(components) == n * 3 and (precision != 8 or n not in [1, 3]),
       do: {:error, :unsupported}

  defp frame(_marker, _body, _file), do: {:error, :malformed}

  # ---------- A scan ----------

  defp scan(_body, %{frame: nil}), do: {:error, :misplaced}
  defp scan(_body, %{scans: n}) when n >= @max_scans, do: {:error, :too_many}

  defp scan(<<n, rest::binary>> = body, file) when n in 1..3 and byte_size(rest) == n * 2 + 3 do
    <<selectors::binary-size(n * 2), from, to, high::4, low::4>> = rest
    chosen = for <<id, dc::4, ac::4 <- selectors>>, do: {id, dc, ac}
    ids = Enum.map(chosen, &elem(&1, 0))
    band = {from, to, high, low}

    cond do
      Enum.uniq(ids) != ids or not Enum.all?(ids, &is_map_key(file.frame.parts, &1)) -> {:error, :malformed}
      not band?(file.frame, n, band) -> {:error, :malformed}
      not Enum.all?(chosen, &tables?(file, &1, band)) -> {:error, :malformed}
      not file.frame.progressive? and Enum.any?(ids, &is_map_key(file.drawn, &1)) -> {:error, :misplaced}
      from > 0 and not Enum.all?(ids, &is_map_key(file.drawn, &1)) -> {:error, :misplaced}
      true -> {:scan, %{emit(file, 0xDA, body) | scans: file.scans + 1, drawn: drawn(file, ids)}}
    end
  end

  defp scan(_body, _file), do: {:error, :malformed}

  defp drawn(file, ids), do: Enum.reduce(ids, file.drawn, &Map.put(&2, &1, true))
  defp all_drawn?(file), do: map_size(file.drawn) == map_size(file.frame.parts)

  # Which coefficients a scan may carry. Not progressive: all of them.
  # Progressive: the DC alone, or a band of one component's AC; a later
  # pass refines by one bit.
  defp band?(%{progressive?: false}, _n, band), do: band == {0, 63, 0, 0}

  defp band?(%{progressive?: true}, n, {from, to, high, low}) do
    coefficients? = (from == 0 and to == 0) or (n == 1 and from in 1..63 and to in from..63//1)
    coefficients? and low <= 13 and (high == 0 or high == low + 1)
  end

  # Every table the scan reads has been written before it.
  defp tables?(%{frame: frame} = file, {id, dc, ac}, {from, to, high, _low}) do
    dc? = from > 0 or high > 0 or is_map_key(file.huffman, {0, dc})
    ac? = to == 0 or is_map_key(file.huffman, {1, ac})
    is_map_key(file.quant, frame.parts[id]) and dc? and ac?
  end

  # The coded data after a scan's header: every byte up to the next marker
  # that is not a restart, where FF 00 is the byte FF. Restarts are the
  # picture's only where an interval was given, and count 0 to 7 and round.
  defp coded(data, file) do
    case coded_length(data, 0, 0, file.restart > 0) do
      {:ok, 0} ->
        {:error, :malformed}

      {:ok, length} ->
        <<kept::binary-size(length), rest::binary>> = data
        segments(rest, %{file | out: [kept | file.out]})

      {:error, reason} ->
        {:error, reason}
    end
  end

  defp coded_length(<<0xFF, 0x00, rest::binary>>, n, next, restarts?), do: coded_length(rest, n + 2, next, restarts?)

  defp coded_length(<<0xFF, marker, rest::binary>>, n, next, restarts?) when marker in 0xD0..0xD7 do
    if restarts? and marker == 0xD0 + next,
      do: coded_length(rest, n + 2, next + 1 &&& 7, restarts?),
      else: {:error, :misplaced}
  end

  defp coded_length(<<0xFF, _marker, _rest::binary>>, n, _next, _restarts?), do: {:ok, n}
  defp coded_length(<<0xFF>>, _n, _next, _restarts?), do: {:error, :truncated}
  defp coded_length(<<_byte, rest::binary>>, n, next, restarts?), do: coded_length(rest, n + 1, next, restarts?)
  defp coded_length(<<>>, _n, _next, _restarts?), do: {:error, :truncated}

  # ---------- The new file ----------

  defp emit(file, marker, body), do: %{file | out: [[<<0xFF, marker, byte_size(body) + 2::16>>, body] | file.out]}
end
