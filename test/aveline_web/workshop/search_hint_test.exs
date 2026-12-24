defmodule AvelineWeb.Workshop.SearchHintTest do
  @moduledoc """
  An agent's search that went badly says so in one `hint` (docs/api.md,
  "A search's hint"; the words are `Aveline.Search.Hint`'s, tested
  there): nothing found, or only some of the words. A good answer has
  none, and a person's answer never has one.
  """
  use AvelineWeb.WorkshopCase, async: false

  defp doc!(title, questions) do
    agent_post("/docs", %{
      "title" => title,
      "body" => "Words about #{title}.",
      "why" => "A start.",
      "questions" => questions
    })
    |> ok!()
  end

  describe "the threads' search" do
    test "a good answer has no hint; nothing in the open threads says the archived were not searched" do
      thread(token(), "Zoom on a phone")

      good = agent_get("/threads?q=zoom") |> ok!()
      assert good["count"] == 1
      refute Map.has_key?(good, "hint")

      none = agent_get("/threads?q=marmalade") |> ok!()
      assert none["count"] == 0 and none["in"] == "open"
      assert none["hint"] =~ "archived threads were not searched"

      all = agent_get("/threads?q=marmalade&archived=all") |> ok!()
      assert all["hint"] =~ "Nothing matched."
      refute all["hint"] =~ "--all"
    end

    test "threads that hold only some of the words are leads" do
      thread(token(), "Zoom on a phone")

      some = agent_get("/threads?q=zoom+marmalade&archived=all") |> ok!()
      assert some["matched"] == "any" and some["count"] == 1
      assert some["hint"] =~ "leads"
      refute some["hint"] =~ "--all"

      open = agent_get("/threads?q=zoom+marmalade") |> ok!()
      assert open["matched"] == "any" and open["count"] == 1 and open["in"] == "open"
      assert open["hint"] =~ "leads"
      assert open["hint"] =~ "Archived threads were not searched"
      assert open["hint"] =~ "--all"
    end
  end

  describe "the docs' and the questions' searches" do
    test "good, some of the words, nothing" do
      doc!("Zoom levels", ["How far does zoom go?"])

      for door <- ["/docs", "/doc-questions"] do
        good = agent_get(door <> "?q=zoom") |> ok!()
        assert good["matched"] == "all"
        refute Map.has_key?(good, "hint")

        some = agent_get(door <> "?q=zoom+marmalade") |> ok!()
        assert some["matched"] == "any"
        assert some["hint"] =~ "leads"

        none = agent_get(door <> "?q=marmalade") |> ok!()
        assert none["hint"] =~ "Nothing matched."
      end
    end

    test "a person's answer has no hint" do
      owner = account("owner")
      doc!("Zoom levels", ["How far does zoom go?"])

      for door <- ["/docs", "/doc-questions", "/threads"] do
        refute person_get(owner, door <> "?q=marmalade") |> ok!() |> Map.has_key?("hint")
      end
    end
  end
end
