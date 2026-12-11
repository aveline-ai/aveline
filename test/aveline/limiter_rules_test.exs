defmodule Aveline.Limiter.RulesTest do
  use ExUnit.Case, async: true

  alias Aveline.Limiter.{Bucket, Rules}

  @a %Bucket{key: "a", limit: 2, window_s: 60}
  @b %Bucket{key: "b", limit: 1, window_s: 600}

  test "every bucket with room: each counts one more" do
    assert Rules.reserve(%{}, [@a, @b], 1_000) == {:ok, %{"a" => {1_000, 1}, "b" => {1_000, 1}}}
    assert Rules.reserve(%{"a" => {990, 1}}, [@a], 1_000) == {:ok, %{"a" => {990, 2}}}
  end

  test "one full bucket refuses all of them, naming the one that frees up last" do
    entries = %{"a" => {990, 2}, "b" => {900, 1}}
    assert Rules.reserve(entries, [@a, @b], 1_000) == {:refused, "b", 500}
    assert Rules.reserve(%{"a" => {990, 2}}, [@a, @b], 1_000) == {:refused, "a", 50}
  end

  test "a window that has run out starts again" do
    assert Rules.reserve(%{"a" => {900, 2}}, [@a], 1_000) == {:ok, %{"a" => {1_000, 1}}}
  end

  test "the wait is at least a second" do
    assert Rules.reserve(%{"a" => {941, 2}}, [@a], 1_000) == {:refused, "a", 1}
  end
end
