defmodule Aveline.Chat.Refusal do
  @moduledoc """
  Pure: data in, data out. Every refusal of the chat's doors (threads,
  messages, images, reads, reactions, pins, the bell, cards, forms, the archive card, grids,
  a grid's reviews, releases and the agents' chat doors), as data, and the one place each
  is said: `render/1` maps a reason to the envelope's error (status, code,
  the person's sentence; docs/api.md). The rules, the doors and the
  stores return reasons; nothing else in the area holds a sentence for a
  refusal (`test/aveline/chat_refusal_test.exs` pins every one, byte for
  byte).

  A one-line field's shape is `Aveline.Line`'s reason, or `:not_words`
  when what arrived is not a string at all.
  """

  alias Aveline.Chat.Archive.Rules, as: ArchiveRules
  alias Aveline.Chat.Grids.Rules, as: GridRules
  alias Aveline.Chat.Json
  alias Aveline.Line
  alias Aveline.Refusal
  alias Aveline.Releases.Rules, as: ReleaseRules

  @typedoc "A one-line field's refusal: its shape, or not a string."
  @type line :: Line.reason() | :not_words

  @type form_reason ::
          :shape
          | :count
          | {:intro, line()}
          | {:question, pos_integer(), :shape | :options | :labels | :multi}
          | {:question, pos_integer(), :header | :question, line()}
          | {:option, pos_integer(), :shape | :recommended_first | :recommended | {:card_word, String.t()}}
          | {:option, pos_integer(), :label | :description, line()}

  @type answers_reason ::
          :shape
          | :count
          | :none
          | {pos_integer(), :shape | :choices | :unknown_choice | :one}
          | {pos_integer(), :other, line()}

  @type grid_what :: :variant | :page

  @type grid_reason ::
          :not_json
          | :shape
          | {:names, grid_what(), :count}
          | {:name, grid_what(), line() | {:twice, String.t()}}
          | :cell_unknown
          | {:cell_image, non_neg_integer()}
          | {:cell_twice, String.t(), String.t()}
          | :image_twice
          | :cell_shape
          | :uncovered
          | :cells_shape
          | :ask

  @type review_reason ::
          :shape
          | :empty
          | {:count, pos_integer()}
          | :too_long
          | :nothing_said
          | {:item, pos_integer(), :shape | :not_a_cell | :twice | :unmarked | :no_pick | :unnoted}
          | {:item, pos_integer(), :note, line()}
          | {:comment, :not_words | :nul | :controls | {:too_long, pos_integer()}}
          | :draft_id

  @type release_reason ::
          :shape
          | :version
          | :sha
          | :body_empty
          | :body_char
          | :body_long
          | :too_many_threads
          | :thread_id
          | :future
          | :too_early
          | :time_format
          | :no_thread

  @type images_reason ::
          {:too_many, pos_integer()}
          | {:too_many_in_grid, pos_integer()}
          | :too_big
          | :too_heavy
          | :not_an_image
          | :stray

  @typedoc "A card refusal past the unknown answer (`Aveline.Cards.Rules.refusal/0` but `:not_found` and `:deployer_only`)."
  @type card_reason :: :answered | :withdrawn | :not_pending | :not_approved | :spent | :ref_taken

  @typedoc """
  An archive card's refusal past its body's shape: the thread has a live
  card already (its id and the message it stands on), the card is closed,
  it changed since the page that tapped it was drawn, no agent has
  answered yet, the thread is archived already, or is not.
  """
  @type archive_reason ::
          {:live, pos_integer(), pos_integer()}
          | :closed
          | :changed
          | :checking
          | :thread_archived
          | :not_archived
          | :record_changed

  @type t ::
          Refusal.common()
          | {:invalid, :text, :empty | :too_long}
          | {:invalid, :images, images_reason()}
          | {:invalid, :title, :reserved | :empty | :fixed}
          | {:invalid, :replies, :too_many | :length}
          | {:invalid, :ref | :handover_ref | :handover, :shape}
          | {:invalid, :state | :kind | :answer | :reaction, :unknown}
          | {:invalid, :card_title, :missing}
          | {:invalid, :form, form_reason()}
          | {:invalid, :answers, answers_reason()}
          | {:invalid, :grid, grid_reason()}
          | {:invalid, :review, review_reason()}
          | {:invalid, :release, release_reason()}
          | {:over_budget, :day | :store}
          | {:card, card_reason()}
          | :deployer_only
          | :builder_only
          | :not_your_thread
          | {:invalid, :search_thread, :format}
          | {:conflict, :named | :answers_closed | :form_closed | :draft_sent}
          | {:conflict, {:forms_open, pos_integer()}}
          | {:forms_limited, pos_integer()}
          | {:invalid, :archive, Aveline.Chat.Archive.Rules.reason()}
          | {:archive, archive_reason()}
          | {:archive_limited, pos_integer()}
          | {:search, :empty | :too_long | :not_text | :nul | :unreadable}
          | {:search_limited, pos_integer()}
          | {:search_limited, pos_integer(), pos_integer()}
          | :search_slow
          | :search_busy
          | :upload_busy
          | :images_unavailable
          | {:agent_limited, pos_integer(), pos_integer()}

  @doc "The envelope's error for a reason."
  @spec render(t()) :: Json.error()
  def render(:not_found), do: Refusal.render(:not_found)
  def render(:not_a_request), do: Refusal.render(:not_a_request)
  def render({:rate_limited, _} = r), do: Refusal.render(r)

  def render({:invalid, :text, :empty}), do: invalid("Say something.")
  def render({:invalid, :text, :too_long}), do: invalid("Keep it under 8,000 characters.")

  def render({:invalid, :images, {:too_many, n}}), do: invalid("Up to #{n} images.")
  def render({:invalid, :images, {:too_many_in_grid, n}}), do: invalid("Up to #{n} images in a grid.")
  def render({:invalid, :images, :too_big}), do: invalid("Each image is 6 MB at most.")
  def render({:invalid, :images, :too_heavy}), do: invalid("The images on one message are 24 MB at most.")
  def render({:invalid, :images, :not_an_image}), do: invalid("PNG, JPEG, WebP or GIF only.")
  def render({:invalid, :images, :stray}), do: invalid("Images go in images[] (or image), ten at most.")

  def render({:invalid, :title, :reserved}), do: invalid("wrong-<number> is kept for correction threads.")
  def render({:invalid, :title, :empty}), do: invalid("Give it a name.")
  def render({:invalid, :title, :fixed}), do: invalid("This thread keeps its name.")

  def render({:invalid, :replies, :too_many}), do: invalid("At most 4 replies.")
  def render({:invalid, :replies, :length}), do: invalid("A reply is 1 to 40 characters.")

  def render({:invalid, :ref, :shape}),
    do: invalid("A ref is 1 to 64 letters, digits or -_.:/#@, or deploy- or merge- and a full commit.")

  def render({:invalid, :handover_ref, :shape}), do: invalid("A handover's ref is 1 to 120 letters, digits or -_.:/#@.")
  def render({:invalid, :handover, :shape}), do: invalid("A handover is {thread_id, ref, text}.")

  def render({:invalid, :state, :unknown}),
    do: invalid("A state is one of idle, thinking, building, gate, deploying, waiting, queued.")

  def render({:invalid, :kind, :unknown}), do: invalid("A kind is text or status.")
  def render({:invalid, :answer, :unknown}), do: invalid("Approve or decline.")
  def render({:invalid, :reaction, :unknown}), do: invalid("That is not one of the reactions.")
  def render({:invalid, :card_title, :missing}), do: invalid("A card needs a title.")

  def render({:invalid, :form, reason}), do: invalid(form(reason))
  def render({:invalid, :answers, reason}), do: invalid(answers(reason))
  def render({:invalid, :grid, reason}), do: invalid(grid(reason))
  def render({:invalid, :review, reason}), do: invalid(review(reason))
  def render({:invalid, :release, reason}), do: invalid(release(reason))

  def render({:over_budget, :day}), do: budget("That's a lot for one day. Try again tomorrow.")

  def render({:over_budget, :store}),
    do: budget("This workspace is out of room for images. Ask an owner to clear some.")

  def render({:card, :answered}), do: {:conflict, "answered", "Already answered."}
  def render({:card, :withdrawn}), do: {:conflict, "withdrawn", "That card was withdrawn."}
  def render({:card, :not_pending}), do: {:conflict, "not_pending", "Only a card still waiting is withdrawn."}
  def render({:card, :not_approved}), do: {:conflict, "not_approved", "Only an approved card is spent."}
  def render({:card, :spent}), do: {:conflict, "spent", "That card is already spent: a card is used once."}
  def render({:card, :ref_taken}), do: {:conflict, "ref_taken", "A card already has that ref."}

  def render(:deployer_only),
    do:
      {:forbidden, "deployer_only",
       "Only the deploying agent may do that. A builder hands its work over (POST handover)."}

  def render(:builder_only), do: {:forbidden, "builder_only", "Only a building agent hands its work over."}

  def render(:not_your_thread),
    do: {:forbidden, "not_your_thread", "That thread is another agent's: read it, but do not write in it."}

  def render({:invalid, :search_thread, :format}),
    do: invalid("thread_id is a thread's id: a whole number.")

  def render({:conflict, :named}), do: {:conflict, "named", "A person named this thread."}

  def render({:conflict, :answers_closed}),
    do: {:conflict, "closed", "These questions are answered or withdrawn already."}

  def render({:conflict, :draft_sent}),
    do: {:conflict, "draft_sent", "That draft was already sent: send this as a new review."}

  def render({:conflict, :form_closed}), do: {:conflict, "closed", "That form is answered or withdrawn already."}

  def render({:conflict, {:forms_open, n}}),
    do: {:conflict, "forms_open", "This thread has #{n} open forms: wait for an answer, or withdraw one."}

  def render({:forms_limited, n}), do: {:limited, "forms_limited", "#{n} forms an hour at most.", 3600}
  def render({:invalid, :archive, reason}), do: invalid(archive(reason))

  def render({:archive, {:live, card_id, message_id}}),
    do:
      {:conflict, "archive_open", "This thread has an archive card already.",
       [{"card_id", card_id}, {"message_id", message_id}]}

  def render({:archive, :closed}), do: {:conflict, "closed", "That archive card is closed already."}

  def render({:archive, :changed}),
    do: {:conflict, "changed", "The agent changed this card a moment ago: read it again."}

  def render({:archive, :checking}),
    do: {:conflict, "checking", "The agent has not answered yet: wait for it, or cancel."}

  def render({:archive, :thread_archived}), do: {:conflict, "archived", "This thread is archived already."}

  def render({:archive, :not_archived}),
    do: {:conflict, "not_archived", "Only an archived thread's summary and questions are edited."}

  def render({:archive, :record_changed}),
    do:
      {:conflict, "record_changed",
       "Someone else saved this summary while you were editing. Theirs is shown: save again to replace it with yours."}

  def render({:archive_limited, n}),
    do: {:limited, "archive_limited", "#{n} archive cards an hour at most.", 3600}

  # The threads' search refuses as the docs' does, in the docs' words.
  def render({:search, :empty}), do: invalid("Say what to search for: q.")
  def render({:search, why}), do: Aveline.Docs.Refusal.render({:invalid, :search, why})
  def render({:search_limited, _} = r), do: Aveline.Docs.Refusal.render(r)
  def render({:search_limited, _, _} = r), do: Aveline.Docs.Refusal.render(r)
  def render(:search_slow), do: Aveline.Docs.Refusal.render(:threads_slow)
  def render(:search_busy), do: Aveline.Docs.Refusal.render(:search_busy)

  def render(:upload_busy), do: {:limited, "upload_busy", "One upload at a time. Try again in a moment.", 2}

  def render(:images_unavailable),
    do: {:limited, "images_unavailable", "The images could not be stored just now. Try again in a minute.", 60}

  def render({:agent_limited, n, s}),
    do: {:limited, "rate_limited", "This agent is over its #{n} requests a minute. Slow down.", s}

  @doc "A door's answer with its refusal, if any, rendered."
  @spec answer({:ok, String.t()} | {:error, t()}) :: Json.answer()
  def answer({:ok, json}), do: {:ok, json}
  def answer({:error, reason}), do: {:error, render(reason)}

  # ---------- Forms ----------

  defp form(:shape), do: "A form is {intro?, questions}."
  defp form(:count), do: "A form asks 1 to 10 questions."
  defp form({:intro, l}), do: line("The intro", l)
  defp form({:question, n, :shape}), do: "Question #{n} is {header, question, options, multi?}."
  defp form({:question, n, :options}), do: "Question #{n} offers 2 to 4 options."
  defp form({:question, n, :labels}), do: "Question #{n}'s options have one label each, all different."
  defp form({:question, n, :multi}), do: "Question #{n}'s multi is true or false."
  defp form({:question, n, :header, l}), do: line("Question #{n}'s header", l)
  defp form({:question, n, :question, l}), do: line("Question #{n}", l)
  defp form({:option, n, :shape}), do: "An option of question #{n} is {label, description?}."

  defp form({:option, n, {:card_word, label}}),
    do: "Question #{n}: \"#{label}\" is a card's button, not an option: a form is never an approval."

  defp form({:option, n, :recommended_first}), do: "Question #{n}: only the first option may be the recommended one."
  defp form({:option, n, :recommended}), do: "Question #{n}: recommended is true or false."
  defp form({:option, n, :label, l}), do: line("An option of question #{n}", l)
  defp form({:option, n, :description, l}), do: line("An option's description in question #{n}", l)

  defp answers(:shape), do: "Answers are a list, one a question."
  defp answers(:count), do: "Answer each question, or skip it."
  defp answers(:none), do: "Answer at least one question."
  defp answers({n, :shape}), do: "Question #{n}'s answer is {choices, other?} or {skipped}."
  defp answers({n, :choices}), do: "Question #{n}'s choices are a list."
  defp answers({n, :unknown_choice}), do: "Question #{n}: choose its options."
  defp answers({n, :one}), do: "Question #{n} takes one answer."
  defp answers({n, :other, l}), do: line("Question #{n}'s own answer", l)

  # ---------- The archive card ----------

  defp archive(:shape),
    do: "An archive card is {summary, questions?} when the thread is ready, or {not_ready: true, open} when it is not."

  defp archive(:both),
    do:
      "An archive card says ready or not ready, never both: summary and questions without not_ready, or not_ready with open alone."

  defp archive(:edit_shape),
    do:
      "A thread's record is {summary, questions, at}: the summary words (empty for none), the questions a list, at the written.at_ms you read (or null)."

  defp archive({:summary, l}), do: line("The summary", l)
  defp archive(:questions), do: "Questions are a list of at most #{ArchiveRules.max_questions()}."
  defp archive({:question, n, :twice}), do: "Each question once: question #{n} is there twice."
  defp archive({:question, n, l}), do: line("Question #{n}", l)
  defp archive(:open), do: "Name 1 to #{ArchiveRules.max_open()} things still open."
  defp archive({:open, n, l}), do: line("Open thing #{n}", l)
  defp archive(:answer), do: "Archive or keep."

  # ---------- Grids ----------

  defp grid(:not_json), do: "A grid is JSON: {variants, pages, cells}."
  defp grid(:shape), do: "A grid is {variants, pages, cells}."
  defp grid({:names, :variant, :count}), do: "A grid has 1 to #{GridRules.max_variants()} variants."
  defp grid({:names, :page, :count}), do: "A grid has 1 to #{GridRules.max_pages()} pages."
  defp grid({:name, what, {:twice, name}}), do: "Each #{what} once: #{name} twice."
  defp grid({:name, what, l}), do: line("A #{what}'s name", l)
  defp grid(:cell_unknown), do: "A cell names a variant and a page of the grid."
  defp grid({:cell_image, count}), do: "A cell's image is one of the images sent (0 to #{count - 1})."
  defp grid({:cell_twice, v, p}), do: "One image a cell: #{v} · #{p} twice."
  defp grid(:image_twice), do: "Each image in one cell."
  defp grid(:cell_shape), do: "A cell is {variant, page, image}."
  defp grid(:uncovered), do: "Every image stands in one cell of the grid."
  defp grid(:cells_shape), do: "A grid's cells are a list."
  defp grid(:ask), do: "A grid's ask is pick (people choose) or look (nothing to choose)."

  # ---------- A grid's reviews ----------

  defp review(:shape), do: "A review is {items: [{image_id, picked?, note?}], comment?}."
  defp review(:empty), do: "Pick a mock, write a note or write a comment first."
  defp review({:count, n}), do: "A review marks #{n} mocks at most."

  defp review(:too_long),
    do: "A review is 8,000 characters (32,000 bytes) in all at most: shorten a note or the comment."

  defp review(:draft_id), do: "A draft id is 8 to 64 letters, digits, - or _."

  defp review({:item, n, :shape}), do: "Item #{n} is {image_id, picked?, note?}."
  defp review({:item, n, :not_a_cell}), do: "Item #{n}: that image is not a cell of this grid."
  defp review({:item, n, :twice}), do: "Item #{n}: that cell is already in the review."
  defp review({:item, n, :unmarked}), do: "Item #{n}: pick it or write a note."
  defp review(:nothing_said), do: "Write a note or a comment first."
  defp review({:item, n, :no_pick}), do: "Item #{n}: this grid asks for no pick. Send a note."
  defp review({:item, n, :unnoted}), do: "Item #{n}: write a note."
  defp review({:item, n, :note, l}), do: line("Item #{n}'s note", l)
  defp review({:comment, :not_words}), do: "A comment is words."
  defp review({:comment, :nul}), do: "Plain text only."

  defp review({:comment, :controls}),
    do: "A comment is plain text: no tabs or control characters (a line ends with a line feed)."

  defp review({:comment, {:too_long, max}}), do: "A comment is #{thousands(max)} characters at most."

  defp thousands(n) when n >= 1000,
    do: "#{div(n, 1000)},#{n |> rem(1000) |> Integer.to_string() |> String.pad_leading(3, "0")}"

  defp thousands(n), do: Integer.to_string(n)

  # ---------- Releases ----------

  defp release(:shape), do: "A release is {version, sha, text, thread_ids?, shipped_at?}."
  defp release(:version), do: "A version is v and its number, like v553."
  defp release(:sha), do: "A sha is the full commit: 40 hex characters, or 64."
  defp release(:body_empty), do: "Say what shipped."
  defp release(:body_char), do: "That text has a character it cannot hold."
  defp release(:body_long), do: "A release says what shipped in at most #{ReleaseRules.max_body()} characters."
  defp release(:too_many_threads), do: "A release names at most #{ReleaseRules.max_threads()} threads."
  defp release(:thread_id), do: "A thread id is a number."
  defp release(:future), do: "That time is in the future."
  defp release(:too_early), do: "That time is before 2026."
  defp release(:time_format), do: "A time is ISO 8601, like 2026-11-29T12:40:00Z."
  defp release(:no_thread), do: "No thread has that id."

  defp line(label, :not_words), do: label <> " is words."
  defp line(label, reason), do: Refusal.line(label, reason)

  defp invalid(sentence), do: Refusal.invalid(sentence)
  defp budget(sentence), do: {:limited, "workshop_budget", sentence, 3600}
end
