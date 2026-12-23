defmodule Aveline.Docs.Refusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the docs' doors
  (`Aveline.Docs`: docs, versions, questions, search, tags, views and
  boards), as data, and the one place each is said: `render/1` maps a
  reason to the envelope's error (status, code, the person's sentence;
  docs/api.md, "Docs"). The doors, the rules (`Aveline.Docs.Rules`,
  `Aveline.Docs.Commands`) and the stores return reasons; nothing else in
  the area holds a sentence for a refusal.
  """

  alias Aveline.Chat.Json
  alias Aveline.Docs.PinRules
  alias Aveline.Line
  alias Aveline.Refusal

  @type line :: Line.reason()

  @type t ::
          Refusal.common()
          | {:invalid, :title, :missing | line()}
          | {:invalid, :summary, :not_text | line()}
          | {:invalid, :body, :missing | :nul | :too_long | :too_many_bytes}
          | {:invalid, :why, :missing | line()}
          | {:invalid, :questions, :not_list | :too_many}
          | {:invalid, :question, :not_text | :not_listed | :listed | line()}
          | {:invalid, :question_change, :missing}
          | {:invalid, :tags,
             :not_list
             | :too_many
             | :twice
             | {:unknown, [String.t()]}
             | {:scope_twice, [String.t()]}
             | {:gone, [String.t()]}}
          | {:invalid, :tag_slug, :missing | :format}
          | {:invalid, :tag_description, :missing | line()}
          | {:invalid, :position, :range}
          | {:invalid, :color, :unknown}
          | {:invalid, :edits,
             :missing
             | :shape
             | :none
             | :too_many
             | {:matches, pos_integer(), non_neg_integer()}
             | {:shape, pos_integer()}}
          | {:invalid, :base, :missing}
          | {:invalid, :version, :missing | :current}
          | {:invalid, :thread, :people | :format}
          | {:invalid, :view_name, :missing | line()}
          | {:invalid, :edited_days, :range}
          | {:invalid, :group_by, :format}
          | {:invalid, :sort, :unknown}
          | {:invalid, :layout, :unknown | :board_without_group}
          | {:invalid, :search, :too_long | :not_text | :nul | :unreadable}
          | {:invalid, :tag_filter, :format | :too_many}
          | {:invalid, :move, :shape}
          | {:invalid, :cursor, :format}
          | {:invalid, :offset, :format}
          | {:invalid, :rows, :format}
          | {:invalid, :column, :no_group | {:not_of, String.t()}}
          | {:invalid, :board, :no_group}
          | {:invalid, :section, :format | :no_headings | {:none, [String.t()]}}
          | {:forbidden, :not_your_thread}
          | {:conflict, {:changed, pos_integer(), pos_integer()}}
          | {:conflict, {:moved, String.t(), String.t() | nil}}
          | {:conflict, :deleted}
          | {:conflict, :orientation}
          | {:conflict, :already_deleted}
          | {:conflict, :not_deleted}
          | {:conflict, :slug_full}
          | {:conflict, {:tag_taken, String.t()}}
          | {:conflict, :tags_full}
          | {:conflict, :scope_clash}
          | {:conflict, :views_full}
          | {:conflict, {:pins_full, PinRules.thing()}}
          | {:over_cap, pos_integer()}
          | {:search_limited, pos_integer()}
          | {:search_limited, pos_integer(), pos_integer()}
          | :search_slow
          | :threads_slow
          | :search_busy

  alias Aveline.Docs.{Rules, SearchRules}

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:not_a_request), do: Refusal.render(:not_a_request)
  def render({:rate_limited, _} = r), do: Refusal.render(r)

  def render({:invalid, :title, :missing}), do: invalid("A doc needs a title.")
  def render({:invalid, :title, line}), do: invalid(Refusal.line("A title", line))
  def render({:invalid, :summary, :not_text}), do: invalid("That is not a summary.")
  def render({:invalid, :summary, line}), do: invalid(Refusal.line("A summary", line))

  def render({:invalid, :body, :missing}), do: invalid("A doc needs a body (it may be empty).")
  def render({:invalid, :body, :nul}), do: invalid("Plain text only.")
  def render({:invalid, :body, :too_long}), do: invalid("A doc is 100,000 characters at most: split it.")
  def render({:invalid, :body, :too_many_bytes}), do: invalid("A doc is 400,000 bytes at most: split it.")

  def render({:invalid, :why, :missing}), do: invalid("Say why, in a line: it is kept in the doc's history.")
  def render({:invalid, :why, line}), do: invalid(Refusal.line("A why", line))

  def render({:invalid, :questions, :not_list}), do: invalid("Questions are a list of words.")
  def render({:invalid, :questions, :too_many}), do: invalid("A doc answers at most 20 questions.")
  def render({:invalid, :question, :not_text}), do: invalid("A question is words.")
  def render({:invalid, :question, :not_listed}), do: invalid("That doc does not list that question.")
  def render({:invalid, :question, :listed}), do: invalid("That doc lists that question already.")
  def render({:invalid, :question, line}), do: invalid(Refusal.line("A question", line))
  def render({:invalid, :question_change, :missing}), do: invalid("Name a question to `add` or to `remove`.")

  def render({:invalid, :tags, :not_list}), do: invalid("Tags are a list of tag names.")
  def render({:invalid, :tags, :too_many}), do: invalid("Sixteen tags at most.")
  def render({:invalid, :tags, :twice}), do: invalid("A tag is named twice.")

  def render({:invalid, :tags, {:unknown, slugs}}),
    do: invalid("No tag named " <> Enum.join(slugs, ", ") <> ": make it under Tags first.")

  def render({:invalid, :tags, {:scope_twice, scopes}}),
    do: invalid("One tag a scope: " <> Enum.join(scopes, ", ") <> " is named twice.")

  def render({:invalid, :tags, {:gone, slugs}}),
    do: invalid("No tag is named #{Enum.join(slugs, ", ")} now: make it under Tags first.")

  def render({:invalid, :tag_slug, :missing}), do: invalid("A tag needs a name.")

  def render({:invalid, :tag_slug, :format}),
    do: invalid("A tag is lowercase letters, digits and hyphens, with one colon for a scope (status:todo).")

  def render({:invalid, :tag_description, :missing}), do: invalid("A tag needs a description: what it means.")
  def render({:invalid, :tag_description, line}), do: invalid(Refusal.line("A description", line))
  def render({:invalid, :position, :range}), do: invalid("A position is a whole number from 0 to 999, or none.")

  def render({:invalid, :color, :unknown}),
    do: invalid("A colour is one of " <> Enum.join(Rules.colors(), ", ") <> ".")

  def render({:invalid, :edits, :missing}), do: invalid("Name the edits: [{replace, with}].")
  def render({:invalid, :edits, :shape}), do: invalid("Each edit is {replace, with}: the exact old text and the new.")
  def render({:invalid, :edits, :none}), do: invalid("Name at least one edit.")
  def render({:invalid, :edits, :too_many}), do: invalid("Twenty edits at most; send the whole body instead.")

  def render({:invalid, :edits, {:matches, i, n}}),
    do:
      invalid(
        "Edit #{i} matches #{n} times; it must match exactly once" <>
          if(n == 0, do: ".", else: ": add more of the text around it.")
      )

  def render({:invalid, :edits, {:shape, i}}),
    do: invalid("Edit #{i} needs the exact text to replace and its replacement.")

  def render({:invalid, :base, :missing}), do: invalid("Name the version you read (`base`).")
  def render({:invalid, :version, :missing}), do: invalid("Name the version to restore.")
  def render({:invalid, :version, :current}), do: invalid("That is the current version already.")
  def render({:invalid, :thread, :people}), do: invalid("Only an agent records a doc's change in a thread.")
  def render({:invalid, :thread, :format}), do: invalid("A thread is its id.")

  def render({:invalid, :view_name, :missing}), do: invalid("A view needs a name.")
  def render({:invalid, :view_name, line}), do: invalid(Refusal.line("A view's name", line))
  def render({:invalid, :edited_days, :range}), do: invalid("Edited within is 1 to 365 days, or none.")
  def render({:invalid, :group_by, :format}), do: invalid("Group by a tag scope, such as status.")
  def render({:invalid, :sort, :unknown}), do: invalid("An order is recent, oldest or title.")
  def render({:invalid, :layout, :unknown}), do: invalid("A layout is list or board.")

  def render({:invalid, :layout, :board_without_group}),
    do: invalid("A board groups by a scope: choose one to group by.")

  def render({:invalid, :search, :too_long}), do: invalid("200 characters at most.")
  def render({:invalid, :search, :not_text}), do: invalid("That is not a search.")
  def render({:invalid, :search, :nul}), do: invalid("Plain text only.")
  def render({:invalid, :search, :unreadable}), do: invalid("That search cannot be read: use plain words.")
  def render({:invalid, :tag_filter, :format}), do: invalid("A tag filter is tag names, separated by commas.")
  def render({:invalid, :tag_filter, :too_many}), do: invalid("Sixteen tags at most.")

  def render({:invalid, :move, :shape}),
    do: invalid("A move is from one tag to another of its scope, or to or from none (null).")

  def render({:invalid, :cursor, :format}), do: invalid("That is not a cursor.")
  def render({:invalid, :offset, :format}), do: invalid("That is not an offset.")
  def render({:invalid, :rows, :format}), do: invalid("Rows are a column and how many, as in status:todo:70.")
  def render({:invalid, :column, :no_group}), do: invalid("This view groups by nothing: it has no columns.")
  def render({:invalid, :column, {:not_of, scope}}), do: invalid("A column is a tag of #{scope}, or none.")
  def render({:invalid, :board, :no_group}), do: invalid("This view groups by nothing: it has no board.")

  def render({:invalid, :section, :format}),
    do: invalid("A section is named by its heading, 200 characters at most.")

  def render({:invalid, :section, :no_headings}), do: invalid("This doc has no headings: read it whole.")

  def render({:invalid, :section, {:none, headings}}),
    do:
      invalid(
        "No one section of this doc is headed that. Its headings: " <>
          (headings |> Enum.uniq() |> Enum.take(40) |> Enum.join("; "))
      )

  def render({:forbidden, :not_your_thread}),
    do: {:forbidden, "not_your_thread", "That thread is another agent's: read it, but do not write in it."}

  def render({:conflict, {:changed, base, current}}),
    do:
      {:conflict, "changed", "This doc changed since version #{base}: it is at version #{current} now. Read it again.",
       [{"current", current}]}

  def render({:conflict, {:moved, scope, nil}}),
    do: {:conflict, "moved", "Someone took its #{scope} tag off meanwhile."}

  def render({:conflict, {:moved, _scope, tag}}), do: {:conflict, "moved", "Someone moved it to #{tag} meanwhile."}
  def render({:conflict, :deleted}), do: {:conflict, "deleted", "That doc is deleted: undelete it first."}

  def render({:conflict, :orientation}),
    do:
      {:conflict, "orientation", "The orientation cannot be deleted: every app has one, and the agents read it first."}

  def render({:conflict, :already_deleted}), do: {:conflict, "unchanged", "That doc is deleted already."}
  def render({:conflict, :not_deleted}), do: {:conflict, "unchanged", "That doc is not deleted."}
  def render({:conflict, :slug_full}), do: {:conflict, "slug_taken", "Too many docs share that title: choose another."}
  def render({:conflict, {:tag_taken, slug}}), do: {:conflict, "taken", "A tag named #{slug} exists already."}

  def render({:conflict, :tags_full}),
    do: {:conflict, "tags_full", "#{Rules.max_tag_count()} tags at most: delete one first."}

  def render({:conflict, :scope_clash}),
    do: {:conflict, "scope", "A doc would then carry two tags of one scope: change those docs first."}

  def render({:conflict, :views_full}),
    do: {:conflict, "views_full", "#{Rules.max_views()} views at most: delete one first."}

  def render({:conflict, {:pins_full, thing}}),
    do: {:conflict, "pins_full", "You can pin #{PinRules.max_pins()} #{thing} at most: unpin one first."}

  def render({:over_cap, cap}),
    do: {:limited, "docs_budget", "#{cap} doc versions a day for each writer. Try again tomorrow.", 3600}

  def render({:search_limited, s}), do: render({:search_limited, s, SearchRules.per_minute()})

  # A search with a minute of its own (the search of everything) says its own number.
  def render({:search_limited, s, per_minute}),
    do: {:limited, "search_limited", "#{per_minute} searches a minute: wait a moment and search again.", s}

  def render(:search_slow),
    do: {:limited, "search_slow", "That search took too long: try fewer or plainer words.", 2}

  # The threads' search reads stored words through an index: when it is
  # slow the node is, and no other wording of the search would help.
  def render(:threads_slow),
    do: {:limited, "search_slow", "That search took too long and was stopped: try again in a moment.", 2}

  def render(:search_busy),
    do: {:limited, "search_busy", "Too many searches are running: try again in a moment.", 1}

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}

  defp invalid(sentence), do: Refusal.invalid(sentence)
end
