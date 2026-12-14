defmodule Aveline.LogoRulesTest do
  @moduledoc """
  A workspace's logo, decided (`Aveline.Workspaces.LogoRules`): who may do
  what, what a logo may be (by its size, then its bytes), which version
  is the logo now, and every refusal's sentence
  (`Aveline.Workspaces.LogoRefusal`), table-driven over the closed sets.
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.Json
  alias Aveline.Workspaces.{LogoChange, LogoRefusal, LogoRules}

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
       )
  @jpeg <<0xFF, 0xD8, 0xFF, 0xC0, 0, 17, 8, 0, 32, 0, 48, 3, 1, 0x22, 0, 2, 0x11, 1, 3, 0x11, 1>>
  @webp "RIFF" <> <<30::little-32>> <> "WEBP" <> "VP8X" <> <<10::little-32, 0::32, 63::little-24, 31::little-24>>
  @gif "GIF89a" <> <<4::little-16, 4::little-16, 0, 0, 0>>
  @svg ~s|<svg xmlns="http://www.w3.org/2000/svg" width="4" height="4"><script>alert(1)</script></svg>|

  defp change(kind, file_id),
    do: %LogoChange{kind: kind, file_id: file_id, actor: nil, role: :owner, at: ~U[2026-12-14 10:00:00Z]}

  test "who may do what: every role at every action" do
    table = [
      {:owner, :read, :ok},
      {:owner, :set, :ok},
      {:owner, :remove, :ok},
      {:member, :read, :ok},
      {:member, :set, {:error, :owners_only}},
      {:member, :remove, {:error, :owners_only}}
    ]

    assert length(table) == 2 * length(LogoRules.actions())
    for {role, action, expected} <- table, do: assert(LogoRules.may(role, action) == expected, "#{role} #{action}")
  end

  test "the sizes, before a byte is read: exactly one file, not empty, within the cap" do
    cap = LogoRules.max_bytes()
    assert cap == 6_000_000

    table = [
      {[], {:error, {:invalid, :logo, :missing}}},
      {[0], {:error, {:invalid, :logo, :not_an_image}}},
      {[1], :ok},
      {[cap], :ok},
      {[cap + 1], {:error, {:invalid, :logo, :too_big}}},
      {[10, 10], {:error, {:invalid, :logo, :one}}},
      {[cap + 1, 10], {:error, {:invalid, :logo, :one}}}
    ]

    for {sizes, expected} <- table, do: assert(LogoRules.check_sizes(sizes) == expected, inspect(sizes))
  end

  test "the bytes decide: a PNG, a JPEG and a WebP are logos, with their sizes read from the header" do
    assert {:ok, %{content_type: "image/png", width: 1, height: 1, bytes: @png}} = LogoRules.check_image(@png)
    assert {:ok, %{content_type: "image/jpeg", width: 48, height: 32}} = LogoRules.check_image(@jpeg)
    assert {:ok, %{content_type: "image/webp", width: 64, height: 32}} = LogoRules.check_image(@webp)
    assert LogoRules.types() == ~w(image/png image/jpeg image/webp)
  end

  test "anything else is not a logo: a GIF, an SVG, HTML, a truncated header, an image past the limits, nothing" do
    huge = <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, 13::32, "IHDR", 12_001::32, 10::32, 0::40>>
    zero = <<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, 13::32, "IHDR", 0::32, 10::32, 0::40>>

    for {what, bytes} <- [
          {"a GIF", @gif},
          {"an SVG", @svg},
          {"HTML", "<!doctype html><script>alert(1);</script>"},
          {"a PNG's first bytes", binary_part(@png, 0, 12)},
          {"a side past the limit", huge},
          {"a side of zero", zero},
          {"words", "logo.png"}
        ] do
      assert LogoRules.check_image(bytes) == {:error, {:invalid, :logo, :not_an_image}}, what
    end

    assert LogoRules.check_image("") == {:error, {:invalid, :logo, :not_an_image}}

    over = @png <> :binary.copy(<<0>>, LogoRules.max_bytes())
    assert LogoRules.check_image(over) == {:error, {:invalid, :logo, :too_big}}
  end

  test "a version in a path is a positive integer in plain digits, or nothing here" do
    for {raw, expected} <- [
          {"7", {:ok, 7}},
          {"123456", {:ok, 123_456}},
          {"0", {:error, :not_found}},
          {"-1", {:error, :not_found}},
          {"07", {:error, :not_found}},
          {"+7", {:error, :not_found}},
          {"7.png", {:error, :not_found}},
          {"", {:error, :not_found}},
          {"../7", {:error, :not_found}},
          {String.duplicate("9", 30), {:error, :not_found}},
          {nil, {:error, :not_found}},
          {7, {:error, :not_found}}
        ] do
      assert LogoRules.parse_version(raw) == expected, inspect(raw)
    end
  end

  test "the logo is the newest change's file, and only that version is served" do
    table = [
      {nil, nil},
      {change(:set, 5), 5},
      {change(:removed, nil), nil},
      # A set whose file is gone names nothing.
      {change(:set, nil), nil}
    ]

    for {latest, current} <- table do
      assert LogoRules.current(latest) == current
      assert LogoRules.decide_read(latest, 5) == if(current == 5, do: :ok, else: {:error, :not_found})
      assert LogoRules.decide_read(latest, 4) == {:error, :not_found}
      assert LogoRules.decide_remove(latest) == if(current, do: :remove, else: :unchanged)
    end
  end

  test "every refusal renders: its status, code and sentence" do
    table = [
      {:not_found, 404, "not_found", "Not found"},
      {:owners_only, 404, "not_found", "Not found"},
      {{:rate_limited, 7}, 429, "rate_limited", "That's a lot at once. Try again in a minute."},
      {{:invalid, :logo, :missing}, 422, "validation_failed", "Choose an image to upload."},
      {{:invalid, :logo, :one}, 422, "validation_failed", "A workspace has one logo: send one image."},
      {{:invalid, :logo, :too_big}, 422, "validation_failed", "A logo is 6 MB at most."},
      {{:invalid, :logo, :not_an_image}, 422, "validation_failed", "A logo is a PNG, JPEG or WebP image."},
      {:images_unavailable, 429, "images_unavailable", "The logo could not be stored just now. Try again in a minute."}
    ]

    for {reason, status, code, sentence} <- table do
      error = LogoRefusal.render(reason)
      assert {Json.status(error), Json.code(error), Json.message(error)} == {status, code, sentence}, inspect(reason)
    end

    assert LogoRefusal.render(:owners_only) == LogoRefusal.render(:not_found)
  end
end
