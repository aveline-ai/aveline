defmodule Aveline.Docs.Json do
  @moduledoc """
  Pure: data in, data out. The docs' doors' render step (docs/api.md,
  "Docs"): a version, a list item, a search result, a tag, a view, a
  board's column and who wrote each, as the wire says them (ordered
  objects, `Aveline.Chat.Json`). Nothing here reads or decides.
  """

  import Aveline.Chat.Json, only: [object: 1]

  alias Aveline.Docs.{SearchRules, Tag, Version, View}

  @type json :: Jason.OrderedObject.t()

  # `role_at_write`: a person's role when they wrote the version (owner or
  # member); null for an agent and the library.
  # Who wrote it (decision 12): the Workshop's `{kind, id, name,
  # role_at_write}`, and v2's `agent_key_id` and `for` (the person behind
  # an agent).
  @doc "Who wrote a version, or last changed a tag or a view."
  @spec by(map()) :: json()
  def by(by),
    do:
      object([
        {"kind", by.kind},
        {"id", by.id},
        {"name", by.name},
        {"role_at_write", by[:role]},
        {"agent_key_id", by[:agent_key_id]},
        {"for", by[:for] && object([{"id", by.for.id}, {"name", by.for.name}])}
      ])

  @doc "A doc in full (one version), with any extra fields after."
  @spec doc(Version.t(), [{String.t(), term()}]) :: json()
  def doc(doc, extra \\ []) do
    object(
      [
        {"slug", doc.slug},
        {"title", doc.title},
        {"summary", doc.summary},
        {"body", doc.body},
        {"tags", doc.tags},
        {"version", doc.version},
        {"latest", doc.latest},
        {"orientation", doc.orientation},
        {"deleted", doc.deleted},
        {"why", doc.why},
        {"by", by(doc.by)},
        {"at_ms", doc.at_ms},
        {"questions", Map.get(doc, :questions, [])}
      ] ++ extra
    )
  end

  @doc "A doc as a list shows it (a version, or a search's result)."
  @spec item(Version.t() | map()) :: json()
  def item(doc) do
    object([
      {"slug", doc.slug},
      {"title", doc.title},
      {"summary", doc.summary},
      {"tags", doc.tags},
      {"version", doc.version},
      {"orientation", doc.orientation},
      {"why", doc.why},
      {"by", by(doc.by)},
      {"at_ms", doc.at_ms}
    ])
  end

  @doc "A search's result: the item, where it matched, its matched questions and snippets."
  @spec found(map()) :: json()
  def found(r) do
    %Jason.OrderedObject{values: values} = item(r)

    object(
      values ++
        [
          {"matched_in", r.matched_in},
          {"matched_questions",
           Enum.map(r.matched_questions, fn p ->
             object([{"text", SearchRules.plain(p)}, {"parts", p}])
           end)},
          {"snippets",
           Enum.map(r.snippets, fn s ->
             object([
               {"heading", s.heading},
               {"text", SearchRules.plain(s.parts)},
               {"parts", s.parts}
             ])
           end)}
        ]
    )
  end

  @doc """
  A question `doc-questions?q=` found: a doc's (`kind: "doc"`, its `slug`
  and `title`), or one a thread answers (`kind: "thread"`, its
  `thread_id`, its `ref` as a message names it, its `title`, whether it
  is `archived`). `parts` mark the matched words.
  """
  @spec question(map()) :: json()
  def question(%{thread_id: id} = q) do
    object([
      {"question", q.question},
      {"parts", q.parts},
      {"kind", "thread"},
      {"thread_id", id},
      {"ref", Aveline.Chat.ThreadSearch.Rules.ref(id)},
      {"title", q.title},
      {"archived", q.archived}
    ])
  end

  def question(q) do
    object([{"question", q.question}, {"parts", q.parts}, {"kind", "doc"}, {"slug", q.slug}, {"title", q.title}])
  end

  @doc "A search's `answers` (kept for clients before 0.14.2): the docs whose questions match, five at most."
  @spec answers([map()]) :: [json()]
  def answers(results) do
    results
    |> Enum.filter(&(&1.matched_questions != []))
    |> Enum.take(5)
    |> Enum.map(fn r ->
      object([
        {"slug", r.slug},
        {"title", r.title},
        {"question", r.matched_questions |> hd() |> SearchRules.plain()}
      ])
    end)
  end

  @doc "One version in a doc's history."
  @spec version(Version.t()) :: json()
  def version(doc) do
    object([
      {"version", doc.version},
      {"title", doc.title},
      {"tags", doc.tags},
      {"deleted", doc.deleted},
      {"why", doc.why},
      {"by", by(doc.by)},
      {"at_ms", doc.at_ms}
    ])
  end

  @doc "A doc's head in its history: its address, title, latest version and state, with any extra fields after."
  @spec history_head(Version.t(), [{String.t(), term()}]) :: json()
  def history_head(current, extra) do
    object(
      [
        {"slug", current.slug},
        {"title", current.title},
        {"latest", current.version},
        {"orientation", current.orientation},
        {"deleted", current.deleted}
      ] ++ extra
    )
  end

  @doc "One section of a doc (`?section=`)."
  @spec section(Version.t(), map()) :: json()
  def section(doc, s) do
    object([
      {"slug", doc.slug},
      {"title", doc.title},
      {"version", doc.version},
      {"heading", s.heading},
      {"level", s.level},
      {"text", s.text}
    ])
  end

  @doc "Where a doc is mentioned: a release or a thread."
  @spec mention(map()) :: json()
  def mention(%{kind: "release"} = m),
    do: object([{"kind", "release"}, {"version", m.version}, {"at_ms", m.at_ms}])

  def mention(m),
    do: object([{"kind", "thread"}, {"id", m.id}, {"title", m.title}, {"at_ms", m.at_ms}])

  @doc "A tag."
  @spec tag(Tag.t()) :: json()
  def tag(tag) do
    object([
      {"slug", tag.slug},
      {"description", tag.description},
      {"color", tag.color},
      {"position", tag.position},
      {"count", tag.count},
      {"by", by(tag.by)},
      {"at_ms", tag.at_ms}
    ])
  end

  @doc "A saved view."
  @spec view(View.t()) :: json()
  def view(v) do
    object([
      {"slug", v.slug},
      {"name", v.name},
      {"tags", v.tags},
      {"edited_days", v.edited_days},
      {"group_by", v.group_by},
      {"sort", v.sort},
      {"layout", v.layout},
      {"by", v.by},
      {"who", by(v.who)},
      {"at_ms", v.at_ms}
    ])
  end

  @doc "A saved view as the list of them shows it: with how many docs it shows, when they were counted."
  @spec listed_view(View.t(), non_neg_integer() | nil) :: json()
  def listed_view(v, nil), do: view(v)

  def listed_view(v, count) do
    %Jason.OrderedObject{values: values} = view(v)
    object(values ++ [{"count", count}])
  end

  @doc """
  What a person pinned for themselves, as a field of their own answer;
  none on an agent's (nil), which is told nothing of pins.
  """
  @spec pins([json() | String.t()] | nil) :: [{String.t(), term()}]
  def pins(nil), do: []
  def pins(pins), do: [{"pins", pins}]

  @doc """
  A pin pressed (`kind` doc or view), as its door answers it and as the
  person's other tabs hear it; `doc`, the row of a doc pinned.
  """
  @spec pressed(:doc | :view, String.t(), boolean(), Version.t() | nil) :: [{String.t(), term()}]
  def pressed(kind, slug, pinned, doc),
    do: [{"kind", Atom.to_string(kind)}, {"slug", slug}, {"pinned", pinned}, {"doc", doc && item(doc)}]

  @doc "A list's counts, `{count, total}`, as fields of its answer; none when it was not asked for them, or they could not be had."
  @spec counts({non_neg_integer(), non_neg_integer()} | nil) :: [{String.t(), term()}]
  def counts(nil), do: []
  def counts({count, total}), do: [{"count", count}, {"total", total}]

  @doc "A doc's write, as the lobby hears it: an open page says a newer version exists."
  @spec said(Version.t()) :: json()
  def said(doc) do
    object([
      {"kind", "doc"},
      {"slug", doc.slug},
      {"version", doc.version},
      {"deleted", doc.deleted}
    ])
  end
end
