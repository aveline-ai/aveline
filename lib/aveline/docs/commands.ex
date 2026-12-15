defmodule Aveline.Docs.Commands do
  @moduledoc """
  Pure: data in, data out. The parse and decide steps of the docs' doors
  (`Aveline.Docs`; docs/api.md, "Docs"): a request becomes a command
  struct here or a refusal (`Aveline.Docs.Refusal`), and no map with
  string keys goes past the parse; a write's decision takes the command
  and the doc's current version (locked, inside the store's transaction)
  and answers the fields of the next version, or a refusal. The door loads
  what a decision reads and writes what it decides.

      parse_create(body, kind, known)  -> %CreateDoc{} | refusal          pure
      the thread an agent names       -> thread | refusal                 load (IO)
      Store.create(...)               -> version | refusal                write (one transaction)
      the doc as JSON                 -> the answer                       render (pure, `Aveline.Docs.Json`)

      parse_save(body, kind, known)    -> %SaveDoc{} | refusal             pure
      Store.next(..., &decide(cmd, &1)) -> version | refusal               load, decide, write: one transaction

  A field is parsed in the order the doors always answered it, so the
  first refusal a request meets is the one it always met.
  """

  alias Aveline.Chat.Rules, as: ChatRules
  alias Aveline.Docs.{Refusal, Rules, SearchRules, Version}

  @typedoc "Who asks, as a parse needs it: a person or an agent."
  @type kind :: :person | :agent

  @typedoc "The thread an agent records a doc's change against (nil: none)."
  @type thread :: pos_integer() | nil

  @typedoc "What a write's quiet line in a thread says happened."
  @type change :: :created | :updated | :retagged | :deleted

  # A version is a Postgres integer: anything above 2^31 - 1 is no version.
  @max_int 2_147_483_647

  defmodule CreateDoc do
    @moduledoc "A `POST docs` body, checked: version 1 of a new doc."
    @enforce_keys [:title, :summary, :body, :tags, :questions, :why, :thread]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            title: String.t(),
            summary: String.t() | nil,
            body: String.t(),
            tags: [String.t()],
            questions: [String.t()],
            why: String.t(),
            thread: Aveline.Docs.Commands.thread()
          }
  end

  defmodule SaveDoc do
    @moduledoc "A `POST docs/:slug` body, checked: the fields it changes (a field left out keeps its value)."
    @enforce_keys [:base, :why, :fields, :thread]
    defstruct @enforce_keys

    @type field :: :title | :summary | :body | :tags | :questions
    @type t :: %__MODULE__{
            base: pos_integer(),
            why: String.t(),
            fields: %{optional(field()) => term()},
            thread: Aveline.Docs.Commands.thread()
          }
  end

  defmodule EditDoc do
    @moduledoc "A `POST docs/:slug/edit` body, checked: exact-text edits, in order."
    @enforce_keys [:base, :why, :edits, :thread]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            base: pos_integer(),
            why: String.t(),
            edits: [{String.t(), String.t()}],
            thread: Aveline.Docs.Commands.thread()
          }
  end

  defmodule ChangeQuestion do
    @moduledoc "A `POST docs/:slug/questions` body, checked: one question added or removed."
    @enforce_keys [:why, :base, :change, :thread]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            why: String.t(),
            base: pos_integer() | nil,
            change: {:add, String.t()} | {:remove, String.t()},
            thread: Aveline.Docs.Commands.thread()
          }
  end

  defmodule RestoreDoc do
    @moduledoc "A `POST docs/:slug/restore` body, checked: the version whose words come back."
    @enforce_keys [:why, :version]
    defstruct @enforce_keys

    @type t :: %__MODULE__{why: String.t(), version: pos_integer()}
  end

  defmodule DeleteDoc do
    @moduledoc "A `POST docs/:slug/delete` or `/undelete` body, checked."
    @enforce_keys [:why, :deleted]
    defstruct @enforce_keys

    @type t :: %__MODULE__{why: String.t(), deleted: boolean()}
  end

  defmodule MoveDoc do
    @moduledoc "A `POST docs/:slug/move` body, checked: the tag of one scope a doc has (nil: none), and the one it is to have."
    @enforce_keys [:scope, :from, :to]
    defstruct @enforce_keys

    @type t :: %__MODULE__{scope: String.t(), from: String.t() | nil, to: String.t() | nil}
  end

  defmodule NewTag do
    @moduledoc "A `POST doc-tags` body, checked."
    @enforce_keys [:slug, :description, :color, :position]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            slug: String.t(),
            description: String.t(),
            color: String.t(),
            position: non_neg_integer() | nil
          }
  end

  defmodule ListQuery do
    @moduledoc "`GET docs?q=&tag=&before=&prefix=&counts=`, parsed: a search or a page of the list."
    @enforce_keys [:q, :tags, :cursor, :prefix, :counts]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            q: String.t() | nil,
            tags: [String.t()],
            cursor: {non_neg_integer(), non_neg_integer()} | nil,
            prefix: boolean(),
            counts: boolean()
          }
  end

  # ---------- Docs ----------

  @doc """
  Parse a `POST docs` body (an object) against the tags there are
  (`known`): title, summary, body, tags, questions, why, then the thread
  (an agent's alone).
  """
  @spec parse_create(map(), kind(), MapSet.t()) :: {:ok, CreateDoc.t()} | {:error, Refusal.t()}
  def parse_create(%{} = body, kind, known) do
    with {:ok, title} <- Rules.check_title(body["title"]),
         {:ok, summary} <- Rules.check_summary(body["summary"]),
         {:ok, text} <- Rules.check_body(body["body"] || ""),
         {:ok, tags} <- Rules.check_tags(body["tags"], known),
         {:ok, questions} <- Rules.check_questions(body["questions"] || []),
         {:ok, why} <- Rules.check_why(body["why"]),
         {:ok, thread} <- parse_thread(kind, body["thread"]) do
      {:ok,
       %CreateDoc{
         title: title,
         summary: summary,
         body: text,
         tags: tags,
         questions: questions,
         why: why,
         thread: thread
       }}
    end
  end

  @doc "A new doc's fields, as the store writes them."
  @spec new_doc(CreateDoc.t()) :: map()
  def new_doc(%CreateDoc{} = c),
    do: %{title: c.title, summary: c.summary, body: c.body, tags: c.tags, questions: c.questions, why: c.why}

  @doc "Parse a `POST docs/:slug` body: base, why, the fields it names (each checked), the thread."
  @spec parse_save(map(), kind(), MapSet.t()) :: {:ok, SaveDoc.t()} | {:error, Refusal.t()}
  def parse_save(%{} = body, kind, known) do
    with {:ok, base} <- base(body["base"]),
         {:ok, why} <- Rules.check_why(body["why"]),
         {:ok, fields} <- fields(body, known),
         {:ok, thread} <- parse_thread(kind, body["thread"]) do
      {:ok, %SaveDoc{base: base, why: why, fields: fields, thread: thread}}
    end
  end

  defp fields(body, known) do
    Enum.reduce_while(
      [
        {"title", :title, &Rules.check_title/1},
        {"summary", :summary, &Rules.check_summary/1},
        {"body", :body, &Rules.check_body/1},
        {"tags", :tags, &Rules.check_tags(&1, known)},
        {"questions", :questions, &Rules.check_questions/1}
      ],
      {:ok, %{}},
      fn {key, field, check}, {:ok, acc} ->
        if Map.has_key?(body, key) do
          case check.(body[key]) do
            {:ok, value} -> {:cont, {:ok, Map.put(acc, field, value)}}
            {:error, reason} -> {:halt, {:error, reason}}
          end
        else
          {:cont, {:ok, acc}}
        end
      end
    )
  end

  @doc "Parse a `POST docs/:slug/edit` body: base, why, the edits' shape, the thread."
  @spec parse_edit(map(), kind()) :: {:ok, EditDoc.t()} | {:error, Refusal.t()}
  def parse_edit(%{} = body, kind) do
    with {:ok, base} <- base(body["base"]),
         {:ok, why} <- Rules.check_why(body["why"]),
         {:ok, edits} <- edits(body["edits"]),
         {:ok, thread} <- parse_thread(kind, body["thread"]) do
      {:ok, %EditDoc{base: base, why: why, edits: edits, thread: thread}}
    end
  end

  defp edits(list) when is_list(list) do
    if Enum.all?(list, &match?(%{"replace" => r, "with" => w} when is_binary(r) and is_binary(w), &1)),
      do: {:ok, Enum.map(list, &{&1["replace"], &1["with"]})},
      else: {:error, {:invalid, :edits, :shape}}
  end

  defp edits(_), do: {:error, {:invalid, :edits, :missing}}

  @doc "Parse a `POST docs/:slug/questions` body: why, base (optional), the change, the thread."
  @spec parse_question(map(), kind()) :: {:ok, ChangeQuestion.t()} | {:error, Refusal.t()}
  def parse_question(%{} = body, kind) do
    with {:ok, why} <- Rules.check_why(body["why"]),
         {:ok, base} <- optional_base(body["base"]),
         {:ok, change} <- question_change(body),
         {:ok, thread} <- parse_thread(kind, body["thread"]) do
      {:ok, %ChangeQuestion{why: why, base: base, change: change, thread: thread}}
    end
  end

  defp optional_base(nil), do: {:ok, nil}
  defp optional_base(raw), do: base(raw)

  defp question_change(%{"add" => q}) do
    with {:ok, q} <- Rules.check_question(q), do: {:ok, {:add, q}}
  end

  defp question_change(%{"remove" => q}) when is_binary(q), do: {:ok, {:remove, String.trim(q)}}
  defp question_change(_), do: {:error, {:invalid, :question_change, :missing}}

  @doc "Parse a `POST docs/:slug/restore` body: why, then the version."
  @spec parse_restore(map()) :: {:ok, RestoreDoc.t()} | {:error, Refusal.t()}
  def parse_restore(%{} = body) do
    with {:ok, why} <- Rules.check_why(body["why"]),
         {:ok, n} <- whole(body["version"], {:invalid, :version, :missing}) do
      {:ok, %RestoreDoc{why: why, version: n}}
    end
  end

  @doc "Parse a `POST docs/:slug/delete` (`deleted` true) or `/undelete` body: the why."
  @spec parse_delete(map(), boolean()) :: {:ok, DeleteDoc.t()} | {:error, Refusal.t()}
  def parse_delete(%{} = body, deleted) when is_boolean(deleted) do
    with {:ok, why} <- Rules.check_why(body["why"]), do: {:ok, %DeleteDoc{why: why, deleted: deleted}}
  end

  @doc "Parse a `POST docs/:slug/move` body: two tags of one scope, or one and none (null)."
  @spec parse_move(map()) :: {:ok, MoveDoc.t()} | {:error, Refusal.t()}
  def parse_move(%{} = body) do
    {from, to} = {body["from"], body["to"]}
    named = Enum.reject([from, to], &is_nil/1)

    with true <- from != to and Enum.all?(named, &(is_binary(&1) and Rules.tag?(&1))),
         [scope] when is_binary(scope) <- named |> Enum.map(&Rules.scope/1) |> Enum.uniq() do
      {:ok, %MoveDoc{scope: scope, from: from, to: to}}
    else
      _ -> {:error, {:invalid, :move, :shape}}
    end
  end

  # The thread an agent's doc write is recorded against (an agent's alone:
  # a person's own edits stay on the doc's page), or nil.
  defp parse_thread(_kind, nil), do: {:ok, nil}
  defp parse_thread(:person, _raw), do: {:error, {:invalid, :thread, :people}}
  defp parse_thread(:agent, n) when is_integer(n) and n > 0, do: {:ok, n}

  defp parse_thread(:agent, raw) when is_binary(raw) do
    case ChatRules.parse_bounded(raw) do
      {:ok, n} when n > 0 -> {:ok, n}
      _ -> {:error, {:invalid, :thread, :format}}
    end
  end

  defp parse_thread(:agent, _raw), do: {:error, {:invalid, :thread, :format}}

  defp base(raw), do: whole(raw, {:invalid, :base, :missing})

  defp whole(n, _) when is_integer(n) and n > 0 and n <= @max_int, do: {:ok, n}

  defp whole(raw, reason) when is_binary(raw) do
    case ChatRules.parse_bounded(raw) do
      {:ok, n} when n > 0 and n <= @max_int -> {:ok, n}
      _ -> {:error, reason}
    end
  end

  defp whole(_, reason), do: {:error, reason}

  @doc "A version named in a request (`?v=`, `before`): a whole number a version may be, or `:error`."
  @spec version_number(term()) :: {:ok, non_neg_integer()} | :error
  def version_number(raw) do
    case ChatRules.parse_bounded(raw) do
      {:ok, n} when n <= @max_int -> {:ok, n}
      _ -> :error
    end
  end

  # ---------- Decisions (inside the write, on the locked current version) ----------

  @doc "The next version's fields from a save: the fields named and the why; never on a deleted doc."
  @spec decide_save(SaveDoc.t(), Version.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def decide_save(%SaveDoc{}, %Version{deleted: true}), do: {:error, {:conflict, :deleted}}
  def decide_save(%SaveDoc{fields: fields, why: why}, %Version{deleted: false}), do: {:ok, Map.put(fields, :why, why)}

  @doc "The next version's fields from exact-text edits on the current body."
  @spec decide_edit(EditDoc.t(), Version.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def decide_edit(%EditDoc{}, %Version{deleted: true}), do: {:error, {:conflict, :deleted}}

  def decide_edit(%EditDoc{edits: edits, why: why}, %Version{deleted: false, body: body}) do
    with {:ok, text} <- Rules.apply_edits(body, edits),
         {:ok, text} <- Rules.check_body(text) do
      {:ok, %{body: text, why: why}}
    end
  end

  @doc """
  The next version from a move: the scope's tag replaced where it stood,
  added at the end or taken off, every other tag and every word as they
  are now. Refused when the doc's tag of that scope is not the one the
  mover saw. The why is the move's own.
  """
  @spec decide_move(MoveDoc.t(), Version.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def decide_move(%MoveDoc{}, %Version{deleted: true}), do: {:error, {:conflict, :deleted}}

  def decide_move(%MoveDoc{scope: scope, from: from, to: to}, %Version{deleted: false, tags: tags}) do
    now = Enum.find(tags, &(Rules.scope(&1) == scope))

    moved =
      case {from, to} do
        {nil, to} -> tags ++ [to]
        {from, nil} -> List.delete(tags, from)
        {from, to} -> Enum.map(tags, &if(&1 == from, do: to, else: &1))
      end

    cond do
      now != from -> {:error, {:conflict, {:moved, scope, now}}}
      length(moved) > Rules.max_tags() -> {:error, {:invalid, :tags, :too_many}}
      to -> {:ok, %{tags: moved, why: "Moved to #{to}"}}
      true -> {:ok, %{tags: moved, why: "Taken out of #{from}"}}
    end
  end

  @doc "The next version's questions: one added at the end, or one removed; a question once."
  @spec decide_question(ChangeQuestion.t(), Version.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def decide_question(%ChangeQuestion{}, %Version{deleted: true}), do: {:error, {:conflict, :deleted}}

  def decide_question(%ChangeQuestion{change: change, why: why}, %Version{deleted: false, questions: current}) do
    questions =
      case change do
        {:add, q} -> current ++ [q]
        {:remove, q} -> List.delete(current, q)
      end

    cond do
      match?({:remove, _}, change) and questions == current ->
        {:error, {:invalid, :question, :not_listed}}

      true ->
        case Rules.check_questions(questions) do
          {:ok, ^questions} -> {:ok, %{questions: questions, why: why}}
          {:ok, _} -> {:error, {:invalid, :question, :listed}}
          {:error, reason} -> {:error, reason}
        end
    end
  end

  @doc """
  The next version from an old one's words (`old`), its tags those still
  there (`known`, read inside the write under the tags' lock); never the
  current version again.
  """
  @spec decide_restore(RestoreDoc.t(), Version.t(), Version.t(), MapSet.t()) ::
          {:ok, map()} | {:error, Refusal.t()}
  def decide_restore(%RestoreDoc{}, %Version{version: n}, %Version{version: n}, _known),
    do: {:error, {:invalid, :version, :current}}

  def decide_restore(%RestoreDoc{why: why}, %Version{} = old, %Version{}, known) do
    {:ok,
     %{
       title: old.title,
       summary: old.summary,
       body: old.body,
       tags: Enum.filter(old.tags, &MapSet.member?(known, &1)),
       questions: old.questions,
       deleted: false,
       why: why
     }}
  end

  @doc "A delete or an undelete: never the orientation's delete, never to the state it is in."
  @spec decide_delete(DeleteDoc.t(), Version.t()) :: {:ok, map()} | {:error, Refusal.t()}
  def decide_delete(%DeleteDoc{deleted: true}, %Version{orientation: true}), do: {:error, {:conflict, :orientation}}
  def decide_delete(%DeleteDoc{deleted: true}, %Version{deleted: true}), do: {:error, {:conflict, :already_deleted}}
  def decide_delete(%DeleteDoc{deleted: false}, %Version{deleted: false}), do: {:error, {:conflict, :not_deleted}}
  def decide_delete(%DeleteDoc{deleted: d, why: why}, %Version{}), do: {:ok, %{deleted: d, why: why}}

  @doc "What a save's quiet line in a thread says: deleted, retagged (only tags), or updated."
  @spec change_of(map()) :: change()
  def change_of(fields) do
    cond do
      Map.get(fields, :deleted) == true -> :deleted
      Map.keys(fields) -- [:why, :tags] == [] and Map.has_key?(fields, :tags) -> :retagged
      true -> :updated
    end
  end

  # ---------- Tags ----------

  @doc "Parse a `POST doc-tags` body: slug, description, colour (grey when none), position."
  @spec parse_new_tag(map()) :: {:ok, NewTag.t()} | {:error, Refusal.t()}
  def parse_new_tag(%{} = body) do
    with {:ok, slug} <- Rules.check_tag_slug(body["slug"]),
         {:ok, description} <- Rules.check_tag_description(body["description"]),
         {:ok, color} <- Rules.check_color(body["color"] || "grey"),
         {:ok, position} <- Rules.check_position(body["position"]) do
      {:ok, %NewTag{slug: slug, description: description, color: color, position: position}}
    end
  end

  @doc """
  Parse a `POST doc-tags/:slug` body against the tag as it is (a field
  left out keeps its value; `position` null: back to by name). The new
  slug is the tag's own when unchanged.
  """
  @spec parse_tag_change(map(), Aveline.Docs.Tag.t()) :: {:ok, NewTag.t()} | {:error, Refusal.t()}
  def parse_tag_change(%{} = body, %Aveline.Docs.Tag{} = tag) do
    with {:ok, slug} <- Rules.check_tag_slug(body["slug"] || tag.slug),
         {:ok, description} <- Rules.check_tag_description(body["description"] || tag.description),
         {:ok, color} <- Rules.check_color(body["color"] || tag.color),
         {:ok, position} <- Rules.check_position(Map.get(body, "position", tag.position)) do
      {:ok, %NewTag{slug: slug, description: description, color: color, position: position}}
    end
  end

  # ---------- Reads ----------

  @doc "Parse `GET docs`'s list or search: `q`, `tag`, `before`, `prefix`, `counts`."
  @spec parse_list(map()) :: {:ok, ListQuery.t()} | {:error, Refusal.t()}
  def parse_list(params) do
    with {:ok, q} <- SearchRules.query(params["q"]),
         {:ok, tags} <- tag_filter(params["tag"]),
         {:ok, cursor} <- cursor(params["before"]) do
      {:ok, %ListQuery{q: q, tags: tags, cursor: cursor, prefix: prefix?(params), counts: counts?(params)}}
    end
  end

  @doc "A tag filter (`tag=a,b`): tag names, separated by commas, each once, sixteen at most; what they ask is `Aveline.Docs.TagFilter`'s."
  @spec tag_filter(term()) :: {:ok, [String.t()]} | {:error, Refusal.t()}
  def tag_filter(nil), do: {:ok, []}
  def tag_filter(""), do: {:ok, []}

  def tag_filter(raw) when is_binary(raw) do
    tags = raw |> String.split(",", trim: true) |> Enum.map(&String.trim/1) |> Enum.uniq()

    cond do
      not Enum.all?(tags, &Rules.tag?/1) -> {:error, {:invalid, :tag_filter, :format}}
      length(tags) > Rules.max_tags() -> {:error, {:invalid, :tag_filter, :too_many}}
      true -> {:ok, tags}
    end
  end

  def tag_filter(_), do: {:error, {:invalid, :tag_filter, :format}}

  @doc "How far a board's columns are read (`rows=ticket:todo:70,none:40`): `%{column => rows}`."
  @spec board_rows(term()) :: {:ok, %{String.t() => pos_integer()}} | {:error, Refusal.t()}
  def board_rows(nil), do: {:ok, %{}}
  def board_rows(""), do: {:ok, %{}}

  def board_rows(raw) when is_binary(raw) do
    asked = Enum.map(String.split(raw, ","), &Regex.run(~r/\A(none|[a-z0-9][a-z0-9:-]*):([1-9][0-9]{0,3})\z/, &1))

    if Enum.all?(asked),
      do: {:ok, Map.new(asked, fn [_, column, n] -> {column, String.to_integer(n)} end)},
      else: {:error, {:invalid, :rows, :format}}
  end

  def board_rows(_), do: {:error, {:invalid, :rows, :format}}

  defp cursor(nil), do: {:ok, nil}
  defp cursor(""), do: {:ok, nil}

  defp cursor(raw) when is_binary(raw) do
    with [a, b] <- String.split(raw, "_"),
         {:ok, ms} <- ChatRules.parse_bounded(a),
         {:ok, id} <- ChatRules.parse_bounded(b) do
      {:ok, {ms, id}}
    else
      _ -> {:error, {:invalid, :cursor, :format}}
    end
  end

  defp cursor(_), do: {:error, {:invalid, :cursor, :format}}

  @doc """
  Whether a search's last word is matched as a prefix too: the page's
  as-you-type box asks `prefix=1`, and while no space follows the word.
  """
  @spec prefix?(map()) :: boolean()
  def prefix?(%{"prefix" => p, "q" => q}) when p in ["1", "true"] and is_binary(q),
    do: not String.match?(q, ~r/\s$/u)

  def prefix?(_), do: false

  @doc "Whether a list is asked for its counts too (`counts=1`; docs/api.md, \"Counts\")."
  @spec counts?(map()) :: boolean()
  def counts?(params), do: params["counts"] in ["1", "true"]

  @doc "An offset into a view's docs or a question list: 0 to 10,000."
  @spec offset(term()) :: {:ok, non_neg_integer()} | {:error, Refusal.t()}
  def offset(nil), do: {:ok, 0}
  def offset(""), do: {:ok, 0}

  def offset(raw) do
    case ChatRules.parse_bounded(raw) do
      {:ok, n} when n <= 10_000 -> {:ok, n}
      _ -> {:error, {:invalid, :offset, :format}}
    end
  end

  @doc "A board's column a view asks for: none, `none` (no tag of its scope) or a tag of its scope."
  @spec column(Aveline.Docs.View.t(), term()) ::
          {:ok, nil | {:none, String.t()} | {:tag, String.t()}} | {:error, Refusal.t()}
  def column(_view, nil), do: {:ok, nil}
  def column(_view, ""), do: {:ok, nil}
  def column(%Aveline.Docs.View{group_by: nil}, _), do: {:error, {:invalid, :column, :no_group}}
  def column(%Aveline.Docs.View{group_by: scope}, "none"), do: {:ok, {:none, scope}}

  def column(%Aveline.Docs.View{group_by: scope}, tag) do
    if is_binary(tag) and Rules.scope(tag) == scope and Rules.tag?(tag),
      do: {:ok, {:tag, tag}},
      else: {:error, {:invalid, :column, {:not_of, scope}}}
  end

  @doc "A section asked of a doc (`?section=`): its heading, 200 characters at most."
  @spec section(term()) :: {:ok, String.t()} | {:error, Refusal.t()}
  def section(raw) do
    if is_binary(raw) and String.length(raw) <= 200,
      do: {:ok, raw},
      else: {:error, {:invalid, :section, :format}}
  end
end
