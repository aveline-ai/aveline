defmodule Aveline.RefusalTuplesTest do
  @moduledoc """
  All refusals are data (AGENTS.md, "Refusals are data"): a rule, a door
  or a store returns a reason, and one renderer per area turns it into
  the envelope's error, the sentence a person reads. So the
  sentence-carrying tuple (`Aveline.Chat.Json.error/0`:
  `{:invalid, "code", "sentence"}` and its kin) is written in the
  renderers alone, and nowhere else in lib/.
  """
  use ExUnit.Case, async: true

  @renderers ~w(
    lib/aveline/refusal.ex
    lib/aveline/chat/refusal.ex
    lib/aveline/queries/refusal.ex
    lib/aveline/docs/refusal.ex
    lib/aveline/agents/refusal.ex
    lib/aveline/workspaces/member_refusal.ex
    lib/aveline/workspaces/logo_refusal.ex
    lib/aveline/photos/refusal.ex
    lib/aveline/skills/refusal.ex
    lib/aveline/chat/json.ex
    lib/aveline_web/envelope.ex
  )

  @tuple ~r/\{:(not_found|invalid|conflict|limited|forbidden),\s*"/

  test "every renderer named here exists" do
    for file <- @renderers, do: assert(File.exists?(file), file)
  end

  test "no module but a renderer writes a sentence-carrying refusal" do
    offenders =
      for file <- Path.wildcard("lib/**/*.ex"),
          file not in @renderers,
          text = File.read!(file),
          text =~ @tuple or text =~ ~r/Json\.invalid\(|invalid: 1\]/,
          do: file

    assert offenders == [], "refusals as sentences outside a renderer: #{inspect(offenders)}"
  end

  test "the guard sees a sentence tuple" do
    assert ~s|{:error, {:conflict, "closed", "Already."}}| =~ @tuple
    assert ~s|{:not_found, "Not found"}| =~ @tuple
    refute ~s|{:error, {:conflict, :named}}| =~ @tuple
  end
end
