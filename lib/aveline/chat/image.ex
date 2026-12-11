defmodule Aveline.Chat.Image do
  @moduledoc """
  Pure: data in, data out. What an uploaded file is, by its bytes and never by the name or type the
  browser gave it (lifted from the Workshop's `Workshop.Image`): PNG, JPEG, WebP or GIF, with
  its width and height read from its header, or nothing. SVG, HTML and
  everything else are refused, so nothing served from a workspace can run.
  """

  @doc "The longest side an image may have."
  @spec max_side() :: pos_integer()
  def max_side, do: 12_000
  @doc "The most pixels (a small file can decode to a huge bitmap)."
  @spec max_pixels() :: pos_integer()
  def max_pixels, do: 40_000_000

  @doc """
  `{:ok, %{content_type, width, height}}`, or `:error` for anything else
  (including an image whose header names no size, a side of zero or past
  `max_side/0`, or more than `max_pixels/0`).
  """
  @spec sniff(term()) ::
          {:ok, %{content_type: String.t(), width: pos_integer(), height: pos_integer()}} | :error
  def sniff(bytes) when is_binary(bytes) do
    case detect(bytes) do
      {:ok, %{width: w, height: h} = s}
      when w > 0 and h > 0 and w <= 12_000 and h <= 12_000 and w * h <= 40_000_000 ->
        {:ok, s}

      _ ->
        :error
    end
  end

  def sniff(_), do: :error

  defp sniffed(type, w, h), do: {:ok, %{content_type: type, width: w, height: h}}

  defp detect(
         <<0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, _len::size(32), "IHDR", w::size(32), h::size(32), _::bits>>
       ),
       do: sniffed("image/png", w, h)

  defp detect(<<"GIF87a", w::little-size(16), h::little-size(16), _::bits>>),
    do: sniffed("image/gif", w, h)

  defp detect(<<"GIF89a", w::little-size(16), h::little-size(16), _::bits>>),
    do: sniffed("image/gif", w, h)

  defp detect(<<"RIFF", _::size(32), "WEBP", rest::bits>>), do: webp(rest)
  defp detect(<<0xFF, 0xD8, rest::bits>>), do: jpeg(rest)
  defp detect(_), do: :error

  # Lossy: the frame tag (3 bytes), the start code, then 14-bit sizes.
  defp webp(<<"VP8 ", _::size(32), _::size(24), 0x9D, 0x01, 0x2A, w::little-size(16), h::little-size(16), _::bits>>),
    do: sniffed("image/webp", rem(w, 16_384), rem(h, 16_384))

  # Lossless: the signature, then width-1 and height-1 in 14 bits each.
  defp webp(<<"VP8L", _::size(32), 0x2F, b0, b1, b2, b3, _::bits>>) do
    bits = b0 + b1 * 256 + b2 * 65_536 + b3 * 16_777_216
    sniffed("image/webp", rem(bits, 16_384) + 1, rem(div(bits, 16_384), 16_384) + 1)
  end

  # Extended: flags, then the canvas' width-1 and height-1 in 24 bits.
  defp webp(<<"VP8X", _::size(32), _::size(32), w::little-size(24), h::little-size(24), _::bits>>),
    do: sniffed("image/webp", w + 1, h + 1)

  defp webp(_), do: :error

  # Walk the JPEG's segments to its frame header (SOF0-SOF15 but the DHT,
  # JPG and DAC markers), which holds the height then the width.
  defp jpeg(<<0xFF, 0xFF, more::bits>>), do: jpeg(<<0xFF, more::bits>>)

  defp jpeg(<<0xFF, marker, _len::size(16), _precision, h::size(16), w::size(16), _::bits>>)
       when marker >= 0xC0 and marker <= 0xCF and marker != 0xC4 and marker != 0xC8 and
              marker != 0xCC,
       do: sniffed("image/jpeg", w, h)

  defp jpeg(<<0xFF, marker, _::bits>>) when marker == 0xD9 or marker == 0xDA, do: :error

  defp jpeg(<<0xFF, _marker, len::size(16), more::bits>>) when len >= 2 do
    n = len - 2

    if n <= byte_size(more) do
      jpeg(binary_part(more, n, byte_size(more) - n))
    else
      :error
    end
  end

  defp jpeg(_), do: :error
end
