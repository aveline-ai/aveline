defmodule Aveline.Skills.Json do
  @moduledoc """
  Pure: data in, data out. The skills on the wire (docs/api.md,
  "Skills"): a skill as the list shows it and whole, a sync with who sent
  it (docs/api.md, "Who wrote it": the agent's key and who minted it),
  the pending request, the caps, and the line a request is in the
  deployer's inbox. Text only: a SKILL.md leaves as it arrived, never as
  HTML.
  """

  import Aveline.Chat.Json, only: [object: 1]

  alias Aveline.Agents
  alias Aveline.Chat.Wire
  alias Aveline.Skills.{Entry, Frontmatter, Listed, Request, Rules, Skill, Sync}

  @doc "A skill in the people's list: no text."
  @spec listed_json(Listed.t()) :: Jason.OrderedObject.t()
  def listed_json(%Listed{} = s) do
    object([
      {"name", s.name},
      {"description", s.description},
      {"sha256", s.sha256},
      {"bytes", s.bytes},
      {"file_count", s.files},
      {"synced", object([{"id", s.synced.id}, {"commit", s.synced.commit}, {"at_ms", ms(s.synced.at)}])}
    ])
  end

  @doc """
  One skill, whole: its text as it arrived, the line its Markdown starts
  on (`body_line`: 1, or the line after its frontmatter), its
  frontmatter's fields, its manifest and the sync that last wrote it.
  """
  @spec skill_json(Skill.t()) :: Jason.OrderedObject.t()
  def skill_json(%Skill{} = s) do
    object([
      {"name", s.name},
      {"sha256", s.sha256},
      {"bytes", byte_size(s.body)},
      {"text", s.body},
      {"body_line", Frontmatter.parse(s.body).lines + 1},
      {"frontmatter", object([{"name", s.title}, {"description", s.description}])},
      {"files", Enum.map(s.files, &file_json/1)},
      {"sync", sync_json(s.sync)}
    ])
  end

  @doc """
  One skill as an agent reads it (`GET agent/skills/<name>`): its name,
  what it is for, the commit and the time of the sync that last wrote
  it, its headings in order, and `text`, its Markdown after the
  frontmatter. Less than people read: no frontmatter's lines, no
  manifest of its other files, and nothing of who sent the sync (an
  agent's key and who minted it are not a builder's to read).
  """
  @spec read_json(Skill.t()) :: Jason.OrderedObject.t()
  def read_json(%Skill{} = s) do
    text = s.body |> Rules.markdown() |> String.trim_leading("\n")

    object([
      {"name", s.name},
      {"description", s.description},
      {"commit", s.sync.commit},
      {"at_ms", ms(s.sync.at)},
      {"headings",
       for {level, heading} <- Aveline.Docs.Sections.headings(text) do
         object([{"heading", heading}, {"level", level}])
       end},
      {"text", text}
    ])
  end

  @doc "One section of a skill's Markdown (`?section=`), with the commit of the sync that last wrote it."
  @spec section_json(Skill.t(), map()) :: Jason.OrderedObject.t()
  def section_json(%Skill{} = skill, s) do
    object([
      {"name", skill.name},
      {"commit", skill.sync.commit},
      {"heading", s.heading},
      {"level", s.level},
      {"text", s.text}
    ])
  end

  @doc """
  A skill a search found (`Aveline.Skills.Search`): its name, what it is
  for, the commit of the sync that last wrote it, where the words sit
  (`matched_in` of `name`, `description`, `body`), the words around the
  match in what it is for (`description_parts`, null when it holds
  none) and up to two snippets of its text, each under its heading.
  Marks are `parts` (plain, marked, plain, ...), never HTML.
  """
  @spec found_json(map()) :: Jason.OrderedObject.t()
  def found_json(r) do
    object([
      {"name", r.name},
      {"description", r.description},
      {"commit", r.commit},
      {"at_ms", r.at_ms},
      {"matched_in", r.matched_in},
      # It holds every word of the search (true in an every-word answer;
      # in an any-word one, the skill whose text holds them all).
      {"every", r.every},
      {"name_parts", r.name_parts},
      {"description_parts", r.description_parts},
      {"snippets",
       Enum.map(r.snippets, fn s ->
         object([{"heading", s.heading}, {"text", Enum.join(s.parts)}, {"parts", s.parts}])
       end)}
    ])
  end

  @doc "A skill as the deployer compares its checkout with: its name, sha256 and manifest. No text."
  @spec held_json({String.t(), %{sha256: String.t(), files: [Entry.file()]}}) :: Jason.OrderedObject.t()
  def held_json({name, %{sha256: sha256, files: files}}),
    do: object([{"name", name}, {"sha256", sha256}, {"files", Enum.map(files, &file_json/1)}])

  defp file_json(%{path: path, size: size}), do: object([{"path", path}, {"size", size}])

  @doc "A sync: its commit, when, its counts, the agent that sent it, and the request it answered."
  @spec sync_json(Sync.t() | nil) :: Jason.OrderedObject.t() | nil
  def sync_json(nil), do: nil

  def sync_json(%Sync{} = s) do
    object([
      {"id", s.id},
      {"commit", s.commit},
      {"at_ms", ms(s.at)},
      {"added", s.added},
      {"changed", s.changed},
      {"removed", s.removed},
      {"unchanged", s.unchanged},
      {"by", object([{"kind", "agent"}, {"name", Agents.Rules.name(s.agent.kind, nil)} | Wire.writer_fields(s.agent)])},
      {"requested", pending_json(s.requested)}
    ])
  end

  @doc "A request for a sync: who asked (null once the account is gone), their role then, when."
  @spec pending_json(Request.t() | nil) :: Jason.OrderedObject.t() | nil
  def pending_json(nil), do: nil

  def pending_json(%Request{} = r) do
    object([
      {"by", r.user_id && object([{"id", r.user_id}, {"name", r.name}])},
      {"role", Atom.to_string(r.role)},
      {"at_ms", ms(r.at)}
    ])
  end

  @doc "The caps a sync is held to, for the CLI to check before it sends."
  @spec caps_json() :: Jason.OrderedObject.t()
  def caps_json do
    object([
      {"skills", Rules.max_skills()},
      {"skill_bytes", Rules.max_skill_bytes()},
      {"files", Rules.max_files()},
      {"total_files", Rules.max_total_files()},
      {"path_bytes", Rules.max_path_bytes()},
      {"sync_bytes", Rules.max_sync_bytes()}
    ])
  end

  @doc """
  The pending request as a line of the deployer's inbox, in a message's
  shape (`Aveline.Chat.Wire.agent_message_json/3`) with no thread and no
  words: `kind` `skills_sync`, who asked (`author_id`, `name`, and their
  `role` at that moment) and when. Nothing in it is to be run.
  """
  @spec inbox_line(Request.t()) :: Jason.OrderedObject.t()
  def inbox_line(%Request{id: id} = r) when is_integer(id) do
    object([
      {"id", id},
      {"thread_id", nil},
      {"thread_title", ""},
      {"kind", "skills_sync"},
      {"author", "user"},
      {"author_id", r.user_id},
      {"name", r.name},
      {"role", Atom.to_string(r.role)},
      {"text", ""},
      {"replies", []},
      {"file_ids", []},
      {"approval", nil},
      {"at_ms", ms(r.at)},
      {"ref", nil},
      {"agent", nil}
    ])
  end

  defp ms(%DateTime{} = at), do: DateTime.to_unix(at, :millisecond)
end
