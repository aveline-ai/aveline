defmodule Aveline.Skills.Refusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the skills' doors
  (`Aveline.Skills`; docs/api.md, "Skills"), as data, and the one place
  each is said: `render/1` maps a reason to the envelope's error (status,
  code, the sentence). The rules, the store and the doors return reasons;
  nothing else in the area holds a sentence for a refusal. A sentence
  names a skill only by a name the rules accepted (lowercase letters,
  digits and hyphens), and never repeats a path or any other text the
  request sent.
  """

  alias Aveline.Chat.Json
  alias Aveline.Refusal
  alias Aveline.Skills.Rules

  @type t ::
          Refusal.common()
          | Rules.invalid()
          | Rules.stale()
          | Rules.too_many_files()
          | {:invalid, :sync, {:too_big, pos_integer()} | :too_dense}
          | :deployer_only
          | {:invalid, :search, :too_long | :not_text | :nul | :unreadable}
          | {:search_limited, pos_integer()}
          | :search_slow
          | :search_busy
          | {:invalid, :section, :format | :no_headings | {:none, [String.t()]}}
          | {:invalid, :search_thread, :format}

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:not_a_request), do: Refusal.render(:not_a_request)
  def render({:rate_limited, _} = reason), do: Refusal.render(reason)
  def render(:deployer_only), do: Aveline.Chat.Refusal.render(:deployer_only)

  # A search of the skills is refused as a search of the docs is, in the
  # docs' own words (one sentence for one refusal).
  def render({:invalid, :search, _} = reason), do: Aveline.Docs.Refusal.render(reason)
  def render({:search_limited, _} = reason), do: Aveline.Docs.Refusal.render(reason)
  def render(:search_slow), do: Aveline.Docs.Refusal.render(:search_slow)
  def render(:search_busy), do: Aveline.Docs.Refusal.render(:search_busy)

  def render({:invalid, :section, :format}), do: Aveline.Docs.Refusal.render({:invalid, :section, :format})
  def render({:invalid, :section, :no_headings}), do: Refusal.invalid("This skill has no headings: read it whole.")

  def render({:invalid, :section, {:none, headings}}),
    do:
      Refusal.invalid(
        "No one section of this skill is headed that. Its headings: " <>
          (headings |> Enum.uniq() |> Enum.take(40) |> Enum.join("; "))
      )

  def render({:invalid, :sync, {:too_big, bytes}}),
    do: {:invalid, "sync_too_big", "A sync is #{megabytes(bytes)} MB at most: send fewer changed skills at once."}

  def render({:invalid, :sync, :too_dense}),
    do:
      {:invalid, "sync_too_big",
       "A sync's JSON takes more memory to read than the server allows: send fewer changed skills at once."}

  def render({:invalid, :commit}),
    do: Refusal.invalid("A commit is its full id: 40 or 64 lowercase hex characters.")

  def render({:invalid, :skills, :missing}),
    do: Refusal.invalid("Send skills: the list of every skill the checkout holds.")

  def render({:invalid, :skills, {:too_many, max}}), do: Refusal.invalid("A workspace holds #{max} skills at most.")

  def render({:invalid, :manifests, {:too_many, max}}),
    do: Refusal.invalid("A workspace's skills list #{thousands(max)} files at most in all.")

  def render({:invalid, {:entry, n}, :shape}),
    do: Refusal.invalid("Skill #{n}: send an object with a name and a sha256.")

  def render({:invalid, {:entry, n}, :name}),
    do:
      Refusal.invalid(
        "Skill #{n}: a name is lowercase letters, digits and hyphens, " <>
          "starting with a letter or a digit, 64 characters at most."
      )

  def render({:invalid, {:skill, name}, reason}), do: Refusal.invalid(name <> ": " <> skill(reason))

  def render({:conflict, {:stale, names}}),
    do:
      {:conflict, "skills_stale", "The instance does not hold these skills under the sha256 given: send them in full.",
       [{"skills", names}]}

  defp skill(:twice), do: "named twice."
  defp skill(:sha256), do: "a sha256 is 64 lowercase hex characters."
  defp skill(:body_not_text), do: "body is SKILL.md's text."
  defp skill({:too_big, bytes}), do: "SKILL.md is #{div(bytes, 1024)} KB at most."
  defp skill(:not_utf8), do: "SKILL.md is not UTF-8 text."
  defp skill(:nul), do: "SKILL.md holds a NUL character."
  defp skill(:sha256_mismatch), do: "sha256 is not the sha256 of the body sent."
  defp skill(:files_without_body), do: "files come with the body: send the skill in full."
  defp skill({:files, :shape}), do: "files is a list of {path, size}."
  defp skill({:files, {:too_many, max}}), do: "#{max} files at most."
  defp skill({:files, :size}), do: "a file's size is a whole number of bytes."
  defp skill({:files, :twice}), do: "a file is listed twice."
  defp skill({:path, :not_text}), do: "a file's path is text."
  defp skill({:path, :empty}), do: "a file's path cannot be empty."
  defp skill({:path, :too_long}), do: "a file's path is #{Rules.max_path_bytes()} bytes at most."
  defp skill({:path, :not_utf8}), do: "a file's path is not UTF-8 text."
  defp skill({:path, :nul}), do: "a file's path holds a NUL character."
  defp skill({:path, :backslash}), do: "a file's path uses forward slashes, never a backslash."
  defp skill({:path, :controls}), do: "a file's path is plain text: no control or invisible characters."
  defp skill({:path, :absolute}), do: "a file's path is relative to the skill's folder: no leading slash."
  defp skill({:path, :dots}), do: "a file's path has no empty part, no . and no .. in it."
  defp skill({:path, :spaces}), do: "a file's path has no part that starts or ends with a space."
  defp skill({:path, :skill_md}), do: "SKILL.md is the skill itself: files lists the others."

  defp megabytes(bytes), do: div(bytes, 1_000_000)

  # 5000 as "5,000".
  defp thousands(n) do
    n
    |> Integer.digits()
    |> Enum.reverse()
    |> Enum.chunk_every(3)
    |> Enum.map_join(",", &Enum.join/1)
    |> String.reverse()
  end

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}
end
