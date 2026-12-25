defmodule Aveline.SkillsRefusalTest do
  @moduledoc """
  Every refusal of the skills' doors (`Aveline.Skills.Refusal`;
  docs/api.md, "Skills"), as data, and its rendered answer, byte for
  byte: the CLI and the page read these. A new reason gets a row here.
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.Json
  alias Aveline.Skills.Refusal

  defp invalid(message), do: {422, ~s({"ok":false,"error":{"code":"validation_failed","message":"#{message}"}})}

  @name "a name is lowercase letters, digits and hyphens, starting with a letter or a digit, 64 characters at most."

  defp rendered do
    [
      {:not_found, {404, ~s({"ok":false,"error":{"code":"not_found","message":"Not found"}})}},
      {:not_a_request, invalid("That is not a request.")},
      {{:rate_limited, 7},
       {429,
        ~s({"ok":false,"error":{"code":"rate_limited","message":"That's a lot at once. Try again in a minute.",) <>
          ~s("retry_after_s":7}})}},
      {:deployer_only,
       {403,
        ~s({"ok":false,"error":{"code":"deployer_only","message":"Only the deploying agent may do that. ) <>
          ~s(A builder hands its work over \(POST handover\)."}})}},
      {{:invalid, :sync, {:too_big, 8_000_000}},
       {422,
        ~s({"ok":false,"error":{"code":"sync_too_big","message":"A sync is 8 MB at most: ) <>
          ~s(send fewer changed skills at once."}})}},
      {{:invalid, :sync, :too_dense},
       {422,
        ~s({"ok":false,"error":{"code":"sync_too_big","message":"A sync's JSON takes more memory to read ) <>
          ~s(than the server allows: send fewer changed skills at once."}})}},
      {{:invalid, :commit}, invalid("A commit is its full id: 40 or 64 lowercase hex characters.")},
      {{:invalid, :skills, :missing}, invalid("Send skills: the list of every skill the checkout holds.")},
      {{:invalid, :skills, {:too_many, 200}}, invalid("A workspace holds 200 skills at most.")},
      {{:invalid, {:entry, 3}, :shape}, invalid("Skill 3: send an object with a name and a sha256.")},
      {{:invalid, {:entry, 12}, :name}, invalid("Skill 12: " <> @name)},
      {{:invalid, {:skill, "pdf"}, :twice}, invalid("pdf: named twice.")},
      {{:invalid, {:skill, "pdf"}, :sha256}, invalid("pdf: a sha256 is 64 lowercase hex characters.")},
      {{:invalid, {:skill, "pdf"}, :body_not_text}, invalid("pdf: body is SKILL.md's text.")},
      {{:invalid, {:skill, "pdf"}, {:too_big, 262_144}}, invalid("pdf: SKILL.md is 256 KB at most.")},
      {{:invalid, {:skill, "pdf"}, :not_utf8}, invalid("pdf: SKILL.md is not UTF-8 text.")},
      {{:invalid, {:skill, "pdf"}, :nul}, invalid("pdf: SKILL.md holds a NUL character.")},
      {{:invalid, {:skill, "pdf"}, :sha256_mismatch}, invalid("pdf: sha256 is not the sha256 of the body sent.")},
      {{:invalid, {:skill, "pdf"}, :files_without_body},
       invalid("pdf: files come with the body: send the skill in full.")},
      {{:invalid, {:skill, "pdf"}, {:files, :shape}}, invalid("pdf: files is a list of {path, size}.")},
      {{:invalid, {:skill, "pdf"}, {:files, {:too_many, 200}}}, invalid("pdf: 200 files at most.")},
      {{:invalid, {:skill, "pdf"}, {:files, :size}}, invalid("pdf: a file's size is a whole number of bytes.")},
      {{:invalid, {:skill, "pdf"}, {:files, :twice}}, invalid("pdf: a file is listed twice.")},
      {{:invalid, {:skill, "pdf"}, {:path, :not_text}}, invalid("pdf: a file's path is text.")},
      {{:invalid, {:skill, "pdf"}, {:path, :empty}}, invalid("pdf: a file's path cannot be empty.")},
      {{:invalid, {:skill, "pdf"}, {:path, :too_long}}, invalid("pdf: a file's path is 255 bytes at most.")},
      {{:invalid, {:skill, "pdf"}, {:path, :not_utf8}}, invalid("pdf: a file's path is not UTF-8 text.")},
      {{:invalid, {:skill, "pdf"}, {:path, :nul}}, invalid("pdf: a file's path holds a NUL character.")},
      {{:invalid, {:skill, "pdf"}, {:path, :backslash}},
       invalid("pdf: a file's path uses forward slashes, never a backslash.")},
      {{:invalid, {:skill, "pdf"}, {:path, :controls}},
       invalid("pdf: a file's path is plain text: no control or invisible characters.")},
      {{:invalid, {:skill, "pdf"}, {:path, :absolute}},
       invalid("pdf: a file's path is relative to the skill's folder: no leading slash.")},
      {{:invalid, {:skill, "pdf"}, {:path, :dots}},
       invalid("pdf: a file's path has no empty part, no . and no .. in it.")},
      {{:invalid, {:skill, "pdf"}, {:path, :spaces}},
       invalid("pdf: a file's path has no part that starts or ends with a space.")},
      {{:invalid, {:skill, "pdf"}, {:path, :skill_md}},
       invalid("pdf: SKILL.md is the skill itself: files lists the others.")},
      {{:invalid, :manifests, {:too_many, 5_000}}, invalid("A workspace's skills list 5,000 files at most in all.")},
      {{:invalid, :section, :no_headings}, invalid("This skill has no headings: read it whole.")},
      {{:invalid, :section, {:none, ["The check", "The tap"]}},
       invalid("No one section of this skill is headed that. Its headings: The check; The tap")},
      {{:conflict, {:stale, ["a", "b-2"]}},
       {409,
        ~s({"ok":false,"error":{"code":"skills_stale","message":"The instance does not hold these skills ) <>
          ~s(under the sha256 given: send them in full.","skills":["a","b-2"]}})}}
    ]
  end

  test "every reason's answer, byte for byte" do
    for {reason, answer} <- rendered() do
      assert reason |> Refusal.render() |> Json.error() == answer, inspect(reason)
    end
  end

  test "a door's answer passes through, its refusal rendered" do
    assert Refusal.answer({:ok, "{}"}) == {:ok, "{}"}
    assert Refusal.answer({:error, :not_found}) == {:error, {:not_found, "Not found"}}
  end

  test "every reason the rules can give is rendered: a path's, a manifest's, a skill's" do
    alias Aveline.Skills.Rules
    said = Enum.map(rendered(), &elem(&1, 0))

    paths = ["", String.duplicate("a", 256), <<0xFF>>, "a\0", "a\\b", "a\nb", "/a", "a/..", "a /b", "skill.md", 1]

    for path <- paths,
        {:error, reason} = Rules.check_path(path),
        do: assert({:invalid, {:skill, "pdf"}, {:path, reason}} in said)

    for files <- [nil, [1], [%{"path" => "a", "size" => -1}], List.duplicate(%{"path" => "a", "size" => 1}, 2)],
        {:error, reason} = Rules.check_files(files),
        do: assert({:invalid, {:skill, "pdf"}, reason} in said)
  end
end
