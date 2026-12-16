defmodule Aveline.PhotosRulesTest do
  @moduledoc "What a person's photo may be, and the names a path may give one (`Aveline.Photos.Rules`)."
  use ExUnit.Case, async: true

  alias Aveline.Jpegs
  alias Aveline.Photos.{Refusal, Rules}

  test "a length, before anything is parsed" do
    assert Rules.check_length(0) == {:error, {:invalid, :photo, :missing}}
    assert Rules.check_length(1) == :ok
    assert Rules.check_length(Rules.max_bytes()) == :ok
    assert Rules.check_length(Rules.max_bytes() + 1) == {:error, {:invalid, :photo, :too_big}}
  end

  test "512 by 512 and no other size; kept as it is rebuilt" do
    photo = Jpegs.photo()
    {:ok, %{bytes: rebuilt}} = Aveline.Photos.Jpeg.rebuild(photo)
    assert Rules.check(photo) == {:ok, %{content_type: "image/jpeg", width: 512, height: 512, bytes: rebuilt}}

    for side <- [1, 256, 504, 513, 1024],
        do: assert(Rules.check(Jpegs.photo(side: side)) == {:error, {:invalid, :photo, :wrong_size}})
  end

  test "whatever the parser refuses is not a JPEG to keep; length first" do
    for bytes <- ["x", binary_part(Jpegs.photo(), 0, 100), <<0xFF, 0xD8, 0xFF, 0xD9>>],
        do: assert(Rules.check(bytes) == {:error, {:invalid, :photo, :not_a_jpeg}})

    assert Rules.check("") == {:error, {:invalid, :photo, :missing}}
    assert Rules.check(:binary.copy("x", 200_001)) == {:error, {:invalid, :photo, :too_big}}
  end

  test "a version in a path" do
    assert Rules.parse_version("12") == {:ok, 12}

    for raw <- ["0", "-1", "012", "1.0", "1 ", "", "x", nil, %{}, String.duplicate("9", 19)],
        do: assert(Rules.parse_version(raw) == {:error, :not_found})
  end

  test "a person in a path: an account's id, as it is written everywhere" do
    id = "0b5a0b1e-7a0e-4c5e-9a3e-2f6f0c1d2e3f"
    assert Rules.parse_person(id) == {:ok, id}

    for raw <- [String.upcase(id), String.replace(id, "-", ""), "maya", "", nil, %{}, <<0::128>>],
        do: assert(Rules.parse_person(raw) == {:error, :not_found})
  end

  test "every reason is said" do
    reasons =
      [:not_found, {:rate_limited, 3}, :images_unavailable] ++
        for(r <- [:missing, :too_big, :too_slow, :no_length, :not_a_jpeg, :wrong_size], do: {:invalid, :photo, r})

    assert Enum.map(reasons, &Aveline.Chat.Json.status(Refusal.render(&1))) == [
             404,
             429,
             429,
             422,
             422,
             422,
             422,
             422,
             422
           ]
  end
end
