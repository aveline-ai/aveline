defmodule Aveline.ChatRefusalTest do
  @moduledoc """
  Every refusal of the chat's doors (threads, messages, files, reads,
  reactions, pins, the bell, cards, forms, grids, a grid's reviews, releases and the
  agents' chat doors), as data, and its rendered answer, byte for byte:
  the wire the doors spoke before their refusals became data, pinned.
  A new reason gets a row here.
  """
  use ExUnit.Case, async: true

  alias Aveline.Chat.{Json, Refusal}
  alias Aveline.Chat.Forms.Rules, as: FormRules
  alias Aveline.Chat.Grids.Rules, as: GridRules
  alias Aveline.Chat.Reviews.Rules, as: ReviewRules
  alias Aveline.Releases.Rules, as: ReleaseRules

  @rendered [
    {:not_found, 404, "{\"ok\":false,\"error\":{\"code\":\"not_found\",\"message\":\"Not found\"}}"},
    {:not_a_request, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a request.\"}}"},
    {{:rate_limited, 7}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"rate_limited\",\"message\":\"That's a lot at once. Try again in a minute.\",\"retry_after_s\":7}}"},
    {{:invalid, :text, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Say something.\"}}"},
    {{:invalid, :text, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Keep it under 8,000 characters.\"}}"},
    {{:invalid, :images, {:too_many, 4}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Up to 4 images.\"}}"},
    {{:invalid, :images, {:too_many, 10}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Up to 10 images.\"}}"},
    {{:invalid, :images, {:too_many_in_grid, 24}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Up to 24 images in a grid.\"}}"},
    {{:invalid, :images, :too_big}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Each image is 6 MB at most.\"}}"},
    {{:invalid, :images, :too_heavy}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The images on one message are 24 MB at most.\"}}"},
    {{:invalid, :images, :not_an_image}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"PNG, JPEG, WebP or GIF only.\"}}"},
    {{:invalid, :images, :stray}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Images go in images[] (or image), ten at most.\"}}"},
    {{:invalid, :title, :reserved}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"wrong-<number> is kept for correction threads.\"}}"},
    {{:invalid, :title, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Give it a name.\"}}"},
    {{:invalid, :title, :fixed}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"This thread keeps its name.\"}}"},
    {{:invalid, :replies, :too_many}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"At most 4 replies.\"}}"},
    {{:invalid, :replies, :length}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A reply is 1 to 40 characters.\"}}"},
    {{:invalid, :ref, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A ref is 1 to 64 letters, digits or -_.:/#@, or deploy- or merge- and a full commit.\"}}"},
    {{:invalid, :handover_ref, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A handover's ref is 1 to 120 letters, digits or -_.:/#@.\"}}"},
    {{:invalid, :state, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A state is one of idle, thinking, building, gate, deploying, waiting, queued.\"}}"},
    {{:invalid, :kind, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A kind is text or status.\"}}"},
    {{:invalid, :card_title, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A card needs a title.\"}}"},
    {{:invalid, :answer, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Approve or decline.\"}}"},
    {{:invalid, :reaction, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not one of the reactions.\"}}"},
    {{:invalid, :handover, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A handover is {thread_id, ref, text}.\"}}"},
    {{:invalid, :form, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A form is {intro?, questions}.\"}}"},
    {{:invalid, :form, :count}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A form asks 1 to 10 questions.\"}}"},
    {{:invalid, :form, {:intro, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The intro is words.\"}}"},
    {{:invalid, :form, {:intro, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The intro cannot be empty.\"}}"},
    {{:invalid, :form, {:intro, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The intro is one line.\"}}"},
    {{:invalid, :form, {:intro, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :form, {:intro, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The intro is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :form, {:intro, {:too_long, 280}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The intro is 280 characters at most.\"}}"},
    {{:invalid, :form, {:question, 2, :shape}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2 is {header, question, options, multi?}.\"}}"},
    {{:invalid, :form, {:question, 2, :header, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's header is words.\"}}"},
    {{:invalid, :form, {:question, 2, :header, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's header cannot be empty.\"}}"},
    {{:invalid, :form, {:question, 2, :header, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's header is one line.\"}}"},
    {{:invalid, :form, {:question, 2, :header, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :form, {:question, 2, :header, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's header is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :form, {:question, 2, :header, {:too_long, 16}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's header is 16 characters at most.\"}}"},
    {{:invalid, :form, {:question, 3, :question, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 3 is words.\"}}"},
    {{:invalid, :form, {:question, 3, :question, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 3 cannot be empty.\"}}"},
    {{:invalid, :form, {:question, 3, :question, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 3 is one line.\"}}"},
    {{:invalid, :form, {:question, 3, :question, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :form, {:question, 3, :question, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 3 is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :form, {:question, 3, :question, {:too_long, 280}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 3 is 280 characters at most.\"}}"},
    {{:invalid, :form, {:question, 1, :options}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1 offers 2 to 4 options.\"}}"},
    {{:invalid, :form, {:question, 1, :labels}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1's options have one label each, all different.\"}}"},
    {{:invalid, :form, {:question, 1, :multi}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1's multi is true or false.\"}}"},
    {{:invalid, :form, {:option, 2, :shape}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option of question 2 is {label, description?}.\"}}"},
    {{:invalid, :form, {:option, 1, :label, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option of question 1 is words.\"}}"},
    {{:invalid, :form, {:option, 1, :label, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option of question 1 cannot be empty.\"}}"},
    {{:invalid, :form, {:option, 1, :label, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option of question 1 is one line.\"}}"},
    {{:invalid, :form, {:option, 1, :label, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :form, {:option, 1, :label, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option of question 1 is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :form, {:option, 1, :label, {:too_long, 60}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option of question 1 is 60 characters at most.\"}}"},
    {{:invalid, :form, {:option, 1, {:card_word, "Ship it"}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1: \\\"Ship it\\\" is a card's button, not an option: a form is never an approval.\"}}"},
    {{:invalid, :form, {:option, 2, :description, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option's description in question 2 is words.\"}}"},
    {{:invalid, :form, {:option, 2, :description, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option's description in question 2 cannot be empty.\"}}"},
    {{:invalid, :form, {:option, 2, :description, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option's description in question 2 is one line.\"}}"},
    {{:invalid, :form, {:option, 2, :description, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :form, {:option, 2, :description, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option's description in question 2 is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :form, {:option, 2, :description, {:too_long, 140}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An option's description in question 2 is 140 characters at most.\"}}"},
    {{:invalid, :form, {:option, 1, :recommended_first}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1: only the first option may be the recommended one.\"}}"},
    {{:invalid, :form, {:option, 1, :recommended}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1: recommended is true or false.\"}}"},
    {{:invalid, :answers, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Answers are a list, one a question.\"}}"},
    {{:invalid, :answers, :count}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Answer each question, or skip it.\"}}"},
    {{:invalid, :answers, :none}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Answer at least one question.\"}}"},
    {{:invalid, :answers, {2, :shape}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's answer is {choices, other?} or {skipped}.\"}}"},
    {{:invalid, :answers, {2, :choices}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's choices are a list.\"}}"},
    {{:invalid, :answers, {2, :unknown_choice}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2: choose its options.\"}}"},
    {{:invalid, :answers, {1, :one}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 1 takes one answer.\"}}"},
    {{:invalid, :answers, {2, :other, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's own answer is words.\"}}"},
    {{:invalid, :answers, {2, :other, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's own answer is one line.\"}}"},
    {{:invalid, :answers, {2, :other, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :answers, {2, :other, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's own answer is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :answers, {2, :other, {:too_long, 500}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 2's own answer is 500 characters at most.\"}}"},
    {{:invalid, :grid, :not_json}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A grid is JSON: {variants, pages, cells}.\"}}"},
    {{:invalid, :grid, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A grid is {variants, pages, cells}.\"}}"},
    {{:invalid, :grid, {:names, :variant, :count}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A grid has 1 to 6 variants.\"}}"},
    {{:invalid, :grid, {:names, :page, :count}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A grid has 1 to 12 pages.\"}}"},
    {{:invalid, :grid, {:name, :variant, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A variant's name is words.\"}}"},
    {{:invalid, :grid, {:name, :variant, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A variant's name cannot be empty.\"}}"},
    {{:invalid, :grid, {:name, :variant, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A variant's name is one line.\"}}"},
    {{:invalid, :grid, {:name, :variant, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :grid, {:name, :variant, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A variant's name is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :grid, {:name, :variant, {:too_long, 40}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A variant's name is 40 characters at most.\"}}"},
    {{:invalid, :grid, {:name, :page, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A page's name is words.\"}}"},
    {{:invalid, :grid, {:name, :page, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A page's name cannot be empty.\"}}"},
    {{:invalid, :grid, {:name, :page, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A page's name is one line.\"}}"},
    {{:invalid, :grid, {:name, :page, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :grid, {:name, :page, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A page's name is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :grid, {:name, :page, {:too_long, 40}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A page's name is 40 characters at most.\"}}"},
    {{:invalid, :grid, {:name, :page, {:twice, "Home"}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Each page once: Home twice.\"}}"},
    {{:invalid, :grid, :cell_unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A cell names a variant and a page of the grid.\"}}"},
    {{:invalid, :grid, {:cell_image, 1}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A cell's image is one of the images sent (0 to 0).\"}}"},
    {{:invalid, :grid, {:cell_twice, "One", "Home"}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"One image a cell: One · Home twice.\"}}"},
    {{:invalid, :grid, :image_twice}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Each image in one cell.\"}}"},
    {{:invalid, :grid, :cell_shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A cell is {variant, page, image}.\"}}"},
    {{:invalid, :grid, :uncovered}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Every image stands in one cell of the grid.\"}}"},
    {{:invalid, :grid, :cells_shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A grid's cells are a list.\"}}"},
    {{:invalid, :grid, :ask}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A grid's ask is pick (people choose) or look (nothing to choose).\"}}"},
    {{:invalid, :review, :nothing_said}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Write a note or a comment first.\"}}"},
    {{:invalid, :review, {:item, 2, :no_pick}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2: this grid asks for no pick. Send a note.\"}}"},
    {{:invalid, :review, {:item, 2, :unnoted}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2: write a note.\"}}"},
    {{:invalid, :review, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A review is {items: [{image_id, picked?, note?}], comment?}.\"}}"},
    {{:invalid, :review, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Pick a mock, write a note or write a comment first.\"}}"},
    {{:invalid, :review, {:count, 24}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A review marks 24 mocks at most.\"}}"},
    {{:invalid, :review, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A review is 8,000 characters (32,000 bytes) in all at most: shorten a note or the comment.\"}}"},
    {{:invalid, :review, :draft_id}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A draft id is 8 to 64 letters, digits, - or _.\"}}"},
    {{:invalid, :review, {:item, 2, :shape}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2 is {image_id, picked?, note?}.\"}}"},
    {{:invalid, :review, {:item, 2, :not_a_cell}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2: that image is not a cell of this grid.\"}}"},
    {{:invalid, :review, {:item, 2, :twice}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2: that cell is already in the review.\"}}"},
    {{:invalid, :review, {:item, 2, :unmarked}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2: pick it or write a note.\"}}"},
    {{:invalid, :review, {:item, 2, :note, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2's note is words.\"}}"},
    {{:invalid, :review, {:item, 2, :note, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2's note is one line.\"}}"},
    {{:invalid, :review, {:item, 2, :note, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :review, {:item, 2, :note, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2's note is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :review, {:item, 2, :note, {:too_long, 500}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Item 2's note is 500 characters at most.\"}}"},
    {{:invalid, :review, {:comment, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A comment is words.\"}}"},
    {{:invalid, :review, {:comment, :nul}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :review, {:comment, :controls}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A comment is plain text: no tabs or control characters (a line ends with a line feed).\"}}"},
    {{:invalid, :review, {:comment, {:too_long, 2000}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A comment is 2,000 characters at most.\"}}"},
    {{:invalid, :release, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A release is {version, sha, text, thread_ids?, shipped_at?}.\"}}"},
    {{:invalid, :release, :version}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A version is v and its number, like v553.\"}}"},
    {{:invalid, :release, :sha}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A sha is the full commit: 40 hex characters, or 64.\"}}"},
    {{:invalid, :release, :body_empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Say what shipped.\"}}"},
    {{:invalid, :release, :body_char}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That text has a character it cannot hold.\"}}"},
    {{:invalid, :release, :body_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A release says what shipped in at most 2000 characters.\"}}"},
    {{:invalid, :release, :too_many_threads}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A release names at most 10 threads.\"}}"},
    {{:invalid, :release, :thread_id}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A thread id is a number.\"}}"},
    {{:invalid, :release, :future}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That time is in the future.\"}}"},
    {{:invalid, :release, :too_early}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That time is before 2026.\"}}"},
    {{:invalid, :release, :time_format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A time is ISO 8601, like 2026-11-29T12:40:00Z.\"}}"},
    {{:invalid, :release, :no_thread}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"No thread has that id.\"}}"},
    {{:over_budget, :day}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"workshop_budget\",\"message\":\"That's a lot for one day. Try again tomorrow.\",\"retry_after_s\":3600}}"},
    {{:over_budget, :store}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"workshop_budget\",\"message\":\"This workspace is out of room for images. Ask an owner to clear some.\",\"retry_after_s\":3600}}"},
    {{:card, :answered}, 409, "{\"ok\":false,\"error\":{\"code\":\"answered\",\"message\":\"Already answered.\"}}"},
    {{:card, :withdrawn}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"withdrawn\",\"message\":\"That card was withdrawn.\"}}"},
    {{:card, :not_pending}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"not_pending\",\"message\":\"Only a card still waiting is withdrawn.\"}}"},
    {{:card, :not_approved}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"not_approved\",\"message\":\"Only an approved card is spent.\"}}"},
    {{:card, :spent}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"spent\",\"message\":\"That card is already spent: a card is used once.\"}}"},
    {{:card, :ref_taken}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"ref_taken\",\"message\":\"A card already has that ref.\"}}"},
    {:deployer_only, 403,
     "{\"ok\":false,\"error\":{\"code\":\"deployer_only\",\"message\":\"Only the deploying agent may do that. A builder hands its work over (POST handover).\"}}"},
    {:builder_only, 403,
     "{\"ok\":false,\"error\":{\"code\":\"builder_only\",\"message\":\"Only a building agent hands its work over.\"}}"},
    {:not_your_thread, 403,
     "{\"ok\":false,\"error\":{\"code\":\"not_your_thread\",\"message\":\"That thread is another agent's: read it, but do not write in it.\"}}"},
    {{:conflict, :named}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"named\",\"message\":\"A person named this thread.\"}}"},
    {{:conflict, :answers_closed}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"closed\",\"message\":\"These questions are answered or withdrawn already.\"}}"},
    {{:conflict, :form_closed}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"closed\",\"message\":\"That form is answered or withdrawn already.\"}}"},
    {{:conflict, :draft_sent}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"draft_sent\",\"message\":\"That draft was already sent: send this as a new review.\"}}"},
    {{:conflict, {:forms_open, 3}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"forms_open\",\"message\":\"This thread has 3 open forms: wait for an answer, or withdraw one.\"}}"},
    {{:forms_limited, 20}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"forms_limited\",\"message\":\"20 forms an hour at most.\",\"retry_after_s\":3600}}"},
    {{:invalid, :archive, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An archive card is {summary, questions?} when the thread is ready, or {not_ready: true, open} when it is not.\"}}"},
    {{:invalid, :archive, :both}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An archive card says ready or not ready, never both: summary and questions without not_ready, or not_ready with open alone.\"}}"},
    {{:invalid, :archive, :edit_shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A thread's record is {summary, questions, at}: the summary words (empty for none), the questions a list, at the written.at_ms you read (or null).\"}}"},
    {{:invalid, :archive, {:summary, :empty}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The summary cannot be empty.\"}}"},
    {{:invalid, :archive, {:summary, :not_words}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The summary is words.\"}}"},
    {{:invalid, :archive, {:summary, {:too_long, 600}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"The summary is 600 characters at most.\"}}"},
    {{:invalid, :archive, :questions}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Questions are a list of at most 8.\"}}"},
    {{:invalid, :archive, {:question, 2, :twice}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Each question once: question 2 is there twice.\"}}"},
    {{:invalid, :archive, {:question, 3, :multiline}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Question 3 is one line.\"}}"},
    {{:invalid, :archive, :open}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name 1 to 5 things still open.\"}}"},
    {{:invalid, :archive, {:open, 1, {:too_long, 160}}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Open thing 1 is 160 characters at most.\"}}"},
    {{:invalid, :archive, :answer}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Archive or keep.\"}}"},
    {{:archive, {:live, 7, 91}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"archive_open\",\"message\":\"This thread has an archive card already.\",\"card_id\":7,\"message_id\":91}}"},
    {{:archive, :closed}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"closed\",\"message\":\"That archive card is closed already.\"}}"},
    {{:archive, :changed}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"changed\",\"message\":\"The agent changed this card a moment ago: read it again.\"}}"},
    {{:archive, :checking}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"checking\",\"message\":\"The agent has not answered yet: wait for it, or cancel.\"}}"},
    {{:archive, :thread_archived}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"archived\",\"message\":\"This thread is archived already.\"}}"},
    {{:archive, :not_archived}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"not_archived\",\"message\":\"Only an archived thread's summary and questions are edited.\"}}"},
    {{:archive, :record_changed}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"record_changed\",\"message\":\"Someone else saved this summary while you were editing. Theirs is shown: save again to replace it with yours.\"}}"},
    {{:archive_limited, 30}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"archive_limited\",\"message\":\"30 archive cards an hour at most.\",\"retry_after_s\":3600}}"},
    {{:search, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Say what to search for: q.\"}}"},
    {{:search, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"200 characters at most.\"}}"},
    {{:search, :not_text}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a search.\"}}"},
    {{:search, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:search_limited, 7}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_limited\",\"message\":\"60 searches a minute: wait a moment and search again.\",\"retry_after_s\":7}}"},
    {{:search, :unreadable}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That search cannot be read: use plain words.\"}}"},
    {:search_slow, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_slow\",\"message\":\"That search took too long and was stopped: try again in a moment.\",\"retry_after_s\":2}}"},
    {:search_busy, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_busy\",\"message\":\"Too many searches are running: try again in a moment.\",\"retry_after_s\":1}}"},
    {:upload_busy, 429,
     "{\"ok\":false,\"error\":{\"code\":\"upload_busy\",\"message\":\"One upload at a time. Try again in a moment.\",\"retry_after_s\":2}}"},
    {:images_unavailable, 429,
     "{\"ok\":false,\"error\":{\"code\":\"images_unavailable\",\"message\":\"The images could not be stored just now. Try again in a minute.\",\"retry_after_s\":60}}"},
    {{:agent_limited, 240, 9}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"rate_limited\",\"message\":\"This agent is over its 240 requests a minute. Slow down.\",\"retry_after_s\":9}}"}
  ]

  test "every reason renders exactly as the doors said it" do
    for {reason, status, body} <- @rendered do
      assert Json.error(Refusal.render(reason)) == {status, body}, inspect(reason)
    end
  end

  test "every reason has its row" do
    assert Enum.map(@rendered, &elem(&1, 0)) == reasons()
  end

  @area ~w(
    lib/aveline/chat/people.ex lib/aveline/chat/agent_doors.ex lib/aveline/chat/rules.ex
    lib/aveline/chat/commands.ex lib/aveline/chat/agent_commands.ex lib/aveline/chat/uploads.ex
    lib/aveline/chat/facts.ex lib/aveline/chat/forms/rules.ex lib/aveline/chat/forms/store.ex
    lib/aveline/chat/grids/rules.ex lib/aveline/chat/grids/store.ex lib/aveline/cards/rules.ex
    lib/aveline/cards/commands.ex lib/aveline/releases.ex lib/aveline/releases/rules.ex
    lib/aveline/releases/commands.ex lib/aveline_web/controllers/api/chat_controller.ex
    lib/aveline_web/controllers/api/agent_controller.ex lib/aveline_web/plugs/agent_door.ex
    lib/aveline_web/plugs/chat_uploads.ex lib/aveline/chat/forms/form.ex lib/aveline/chat/grids/grid.ex
    lib/aveline/chat/live_rules.ex lib/aveline_web/channels/workspace_channel.ex
    lib/aveline/chat/reviews/review.ex lib/aveline/chat/reviews/rules.ex lib/aveline/chat/reviews/store.ex
  ) ++ Path.wildcard("lib/aveline/chat/store/*.ex")

  test "the area's lib holds no refusal sentence but its renderer's" do
    for file <- @area do
      text = File.read!(file)
      refute text =~ ~r/\{:(conflict|limited|invalid|not_found|forbidden), "/, file
      refute text =~ ~r/\{:error, "[A-Z]/, file
      refute text =~ ~r/(invalid|over_budget)\("/, file
    end
  end

  # The forms', grids' and releases' rules give each reason for the input
  # the snapshot was generated from: the reason is the rules' answer.
  test "the rules answer each input with its reason" do
    for {:invalid, area, _} = reason <- reasons(), area in [:form, :answers, :grid, :review] do
      assert input_answer(reason) == {:error, reason}, inspect(reason)
    end

    for {:invalid, :release, r} = reason <- reasons(), r not in [:shape, :no_thread] do
      assert release_answer(reason) == {:error, reason}, inspect(reason)
    end
  end

  defp input_answer({:invalid, :form, _} = r), do: FormRules.check(form_input(r))
  defp input_answer({:invalid, :answers, _} = r), do: FormRules.check_answers(form(), answers_input(r))
  defp input_answer({:invalid, :grid, _} = r), do: grid_answer(r)

  defp input_answer({:invalid, :review, look} = r)
       when look in [:nothing_said, {:item, 2, :no_pick}, {:item, 2, :unnoted}],
       do: ReviewRules.check(review_input(r), 40, Map.put(review_grid(), :ask, :look))

  defp input_answer({:invalid, :review, _} = r), do: ReviewRules.check(review_input(r), 40, review_grid())

  # ---------- Forms ----------

  defp o(label), do: %{"label" => label}

  defp q(fields \\ %{}),
    do: Map.merge(%{"header" => "Pick", "question" => "Which?", "options" => [o("A"), o("B")]}, fields)

  defp qs(n, bad), do: %{"questions" => List.duplicate(q(), n - 1) ++ [bad]}

  defp form_input({:invalid, :form, :shape}), do: "nope"
  defp form_input({:invalid, :form, {:intro, :not_words}}), do: %{"intro" => 3, "questions" => [q()]}
  defp form_input({:invalid, :form, {:intro, line}}), do: %{"intro" => line_input(line, 280), "questions" => [q()]}
  defp form_input({:invalid, :form, :count}), do: %{"questions" => []}
  defp form_input({:invalid, :form, {:question, n, :shape}}), do: qs(n, "nope")
  defp form_input({:invalid, :form, {:question, n, :header, l}}), do: qs(n, q(%{"header" => line_input(l, 16)}))
  defp form_input({:invalid, :form, {:question, n, :question, l}}), do: qs(n, q(%{"question" => line_input(l, 280)}))
  defp form_input({:invalid, :form, {:question, n, :options}}), do: qs(n, q(%{"options" => [o("A")]}))
  defp form_input({:invalid, :form, {:question, n, :labels}}), do: qs(n, q(%{"options" => [o("A"), o("a")]}))
  defp form_input({:invalid, :form, {:question, n, :multi}}), do: qs(n, q(%{"multi" => "yes"}))
  defp form_input({:invalid, :form, {:option, n, :shape}}), do: qs(n, q(%{"options" => [o("A"), "B"]}))

  defp form_input({:invalid, :form, {:option, n, :label, l}}),
    do: qs(n, q(%{"options" => [o("A"), o(line_input(l, 60))]}))

  defp form_input({:invalid, :form, {:option, n, {:card_word, w}}}), do: qs(n, q(%{"options" => [o("A"), o(w)]}))

  defp form_input({:invalid, :form, {:option, n, :description, l}}),
    do: qs(n, q(%{"options" => [o("A"), %{"label" => "B", "description" => line_input(l, 140)}]}))

  defp form_input({:invalid, :form, {:option, n, :recommended_first}}),
    do: qs(n, q(%{"options" => [o("A"), %{"label" => "B", "recommended" => true}]}))

  defp form_input({:invalid, :form, {:option, n, :recommended}}),
    do: qs(n, q(%{"options" => [%{"label" => "A", "recommended" => "yes"}, o("B")]}))

  defp line_input(:not_words, _max), do: 3
  defp line_input(:empty, _max), do: " "
  defp line_input(:multiline, _max), do: "a\nb"
  defp line_input(:nul, _max), do: "a\0b"
  defp line_input(:controls, _max), do: "a\tb"
  defp line_input({:too_long, max}, max), do: String.duplicate("x", max + 1)

  defp form do
    {:ok, form} = FormRules.check(%{"questions" => [q(), q(), q(%{"multi" => true})]})
    form
  end

  defp skip, do: %{"skipped" => true}
  defp pick(a, n), do: List.replace_at([skip(), skip(), skip()], n - 1, a)

  defp answers_input({:invalid, :answers, :shape}), do: "nope"
  defp answers_input({:invalid, :answers, :count}), do: [skip()]
  defp answers_input({:invalid, :answers, :none}), do: [skip(), skip(), skip()]
  defp answers_input({:invalid, :answers, {n, :shape}}), do: pick("nope", n)
  defp answers_input({:invalid, :answers, {n, :choices}}), do: pick(%{"choices" => "A"}, n)
  defp answers_input({:invalid, :answers, {n, :unknown_choice}}), do: pick(%{"choices" => ["Z"]}, n)
  defp answers_input({:invalid, :answers, {n, :one}}), do: pick(%{"choices" => ["A", "B"]}, n)
  defp answers_input({:invalid, :answers, {n, :other, l}}), do: pick(%{"other" => line_input(l, 500)}, n)

  # ---------- Grids ----------

  defp grid(fields \\ %{}),
    do:
      Map.merge(
        %{
          "variants" => ["One"],
          "pages" => ["Home"],
          "cells" => [%{"variant" => "One", "page" => "Home", "image" => 0}]
        },
        fields
      )

  defp grid_answer({:invalid, :grid, :not_json}), do: GridRules.check("{", 1)
  defp grid_answer({:invalid, :grid, :shape}), do: GridRules.check(3, 1)

  defp grid_answer({:invalid, :grid, {:names, what, :count}}),
    do: GridRules.check(grid(%{names_key(what) => []}), 1)

  defp grid_answer({:invalid, :grid, {:name, what, {:twice, name}}}),
    do: GridRules.check(grid(%{names_key(what) => [name, name]}), 1)

  defp grid_answer({:invalid, :grid, {:name, what, l}}),
    do: GridRules.check(grid(%{names_key(what) => [line_input(l, 40)]}), 1)

  defp grid_answer({:invalid, :grid, :cell_unknown}),
    do: GridRules.check(grid(%{"cells" => [%{"variant" => "Two", "page" => "Home", "image" => 0}]}), 1)

  defp grid_answer({:invalid, :grid, {:cell_image, count}}),
    do: GridRules.check(grid(%{"cells" => [%{"variant" => "One", "page" => "Home", "image" => count}]}), count)

  defp grid_answer({:invalid, :grid, {:cell_twice, v, p}}),
    do:
      GridRules.check(
        grid(%{
          "variants" => [v],
          "pages" => [p],
          "cells" => [%{"variant" => v, "page" => p, "image" => 0}, %{"variant" => v, "page" => p, "image" => 1}]
        }),
        2
      )

  defp grid_answer({:invalid, :grid, :image_twice}),
    do:
      GridRules.check(
        grid(%{
          "pages" => ["Home", "About"],
          "cells" => [
            %{"variant" => "One", "page" => "Home", "image" => 0},
            %{"variant" => "One", "page" => "About", "image" => 0}
          ]
        }),
        2
      )

  defp grid_answer({:invalid, :grid, :cell_shape}), do: GridRules.check(grid(%{"cells" => ["x"]}), 1)
  defp grid_answer({:invalid, :grid, :uncovered}), do: GridRules.check(grid(), 2)
  defp grid_answer({:invalid, :grid, :cells_shape}), do: GridRules.check(grid(%{"cells" => "x"}), 1)
  defp grid_answer({:invalid, :grid, :ask}), do: GridRules.check(grid(%{"ask" => "choose"}), 1)

  defp names_key(:variant), do: "variants"
  defp names_key(:page), do: "pages"

  # ---------- A grid's reviews ----------

  # Six variants by four pages, every cell: the files 100 to 123.
  defp review_grid do
    %{
      variants: for(v <- 0..5, do: "V#{v}"),
      pages: for(p <- 0..3, do: "P#{p}"),
      cells: for(v <- 0..5, p <- 0..3, do: %{variant: v, page: p, file_id: 100 + v * 4 + p})
    }
  end

  defp picks(ids), do: %{"items" => for(id <- ids, do: %{"image_id" => id, "picked" => true})}
  defp second(item), do: %{"items" => [%{"image_id" => 100, "picked" => true}, item]}
  defp noted(item), do: %{"items" => [%{"image_id" => 100, "note" => "This"}, item]}

  defp review_input({:invalid, :review, :shape}), do: "nope"
  defp review_input({:invalid, :review, :empty}), do: %{"items" => []}
  defp review_input({:invalid, :review, :nothing_said}), do: %{"items" => []}

  defp review_input({:invalid, :review, {:item, 2, :no_pick}}),
    do: noted(%{"image_id" => 101, "picked" => true, "note" => "And this"})

  defp review_input({:invalid, :review, {:item, 2, :unnoted}}), do: noted(%{"image_id" => 101})
  defp review_input({:invalid, :review, {:count, 24}}), do: picks(Enum.to_list(100..123) ++ [100])

  defp review_input({:invalid, :review, :too_long}),
    do: %{"items" => for(id <- 100..123, do: %{"image_id" => id, "note" => String.duplicate("x", 500)})}

  defp review_input({:invalid, :review, :draft_id}), do: Map.put(picks([100]), "draft_id", "no")
  defp review_input({:invalid, :review, {:item, 2, :shape}}), do: second(%{"picked" => true})
  defp review_input({:invalid, :review, {:item, 2, :not_a_cell}}), do: second(%{"image_id" => 99, "picked" => true})
  defp review_input({:invalid, :review, {:item, 2, :twice}}), do: second(%{"image_id" => 100, "note" => "again"})
  defp review_input({:invalid, :review, {:item, 2, :unmarked}}), do: second(%{"image_id" => 101})

  defp review_input({:invalid, :review, {:item, 2, :note, l}}),
    do: second(%{"image_id" => 101, "note" => line_input(l, 500)})

  defp review_input({:invalid, :review, {:comment, :not_words}}), do: %{"comment" => 3}
  defp review_input({:invalid, :review, {:comment, :nul}}), do: %{"comment" => "a\0b"}
  defp review_input({:invalid, :review, {:comment, :controls}}), do: %{"comment" => "a\u2028b"}

  defp review_input({:invalid, :review, {:comment, {:too_long, max}}}),
    do: %{"comment" => String.duplicate("x", max + 1)}

  # ---------- Releases ----------

  @now 1_800_000_000_000

  defp release_answer({:invalid, :release, :version}), do: ReleaseRules.check_version("553")
  defp release_answer({:invalid, :release, :sha}), do: ReleaseRules.check_sha("abc")
  defp release_answer({:invalid, :release, :body_empty}), do: ReleaseRules.check_body(" ")
  defp release_answer({:invalid, :release, :body_char}), do: ReleaseRules.check_body("a\0b")
  defp release_answer({:invalid, :release, :body_long}), do: ReleaseRules.check_body(String.duplicate("x", 2001))

  defp release_answer({:invalid, :release, :too_many_threads}),
    do: ReleaseRules.check_thread_ids(Enum.to_list(1..11))

  defp release_answer({:invalid, :release, :thread_id}), do: ReleaseRules.check_thread_ids([0])
  defp release_answer({:invalid, :release, :future}), do: ReleaseRules.check_time("2040-01-01T00:00:00Z", @now)
  defp release_answer({:invalid, :release, :too_early}), do: ReleaseRules.check_time("2025-01-01T00:00:00Z", @now)
  defp release_answer({:invalid, :release, :time_format}), do: ReleaseRules.check_time("soon", @now)

  @lines [:not_words, :empty, :multiline, :nul, :controls]

  defp reasons do
    [
      :not_found,
      :not_a_request,
      {:rate_limited, 7},
      {:invalid, :text, :empty},
      {:invalid, :text, :too_long},
      {:invalid, :images, {:too_many, 4}},
      {:invalid, :images, {:too_many, 10}},
      {:invalid, :images, {:too_many_in_grid, 24}},
      {:invalid, :images, :too_big},
      {:invalid, :images, :too_heavy},
      {:invalid, :images, :not_an_image},
      {:invalid, :images, :stray},
      {:invalid, :title, :reserved},
      {:invalid, :title, :empty},
      {:invalid, :title, :fixed},
      {:invalid, :replies, :too_many},
      {:invalid, :replies, :length},
      {:invalid, :ref, :shape},
      {:invalid, :handover_ref, :shape},
      {:invalid, :state, :unknown},
      {:invalid, :kind, :unknown},
      {:invalid, :card_title, :missing},
      {:invalid, :answer, :unknown},
      {:invalid, :reaction, :unknown},
      {:invalid, :handover, :shape},
      {:invalid, :form, :shape},
      {:invalid, :form, :count}
    ] ++
      for(l <- @lines ++ [{:too_long, 280}], do: {:invalid, :form, {:intro, l}}) ++
      [{:invalid, :form, {:question, 2, :shape}}] ++
      for(l <- @lines ++ [{:too_long, 16}], do: {:invalid, :form, {:question, 2, :header, l}}) ++
      for(l <- @lines ++ [{:too_long, 280}], do: {:invalid, :form, {:question, 3, :question, l}}) ++
      [
        {:invalid, :form, {:question, 1, :options}},
        {:invalid, :form, {:question, 1, :labels}},
        {:invalid, :form, {:question, 1, :multi}},
        {:invalid, :form, {:option, 2, :shape}}
      ] ++
      for(l <- @lines ++ [{:too_long, 60}], do: {:invalid, :form, {:option, 1, :label, l}}) ++
      [{:invalid, :form, {:option, 1, {:card_word, "Ship it"}}}] ++
      for(l <- @lines ++ [{:too_long, 140}], do: {:invalid, :form, {:option, 2, :description, l}}) ++
      [
        {:invalid, :form, {:option, 1, :recommended_first}},
        {:invalid, :form, {:option, 1, :recommended}},
        {:invalid, :answers, :shape},
        {:invalid, :answers, :count},
        {:invalid, :answers, :none},
        {:invalid, :answers, {2, :shape}},
        {:invalid, :answers, {2, :choices}},
        {:invalid, :answers, {2, :unknown_choice}},
        {:invalid, :answers, {1, :one}}
      ] ++
      for(l <- (@lines -- [:empty]) ++ [{:too_long, 500}], do: {:invalid, :answers, {2, :other, l}}) ++
      [
        {:invalid, :grid, :not_json},
        {:invalid, :grid, :shape},
        {:invalid, :grid, {:names, :variant, :count}},
        {:invalid, :grid, {:names, :page, :count}}
      ] ++
      for(what <- [:variant, :page], l <- @lines ++ [{:too_long, 40}], do: {:invalid, :grid, {:name, what, l}}) ++
      [
        {:invalid, :grid, {:name, :page, {:twice, "Home"}}},
        {:invalid, :grid, :cell_unknown},
        {:invalid, :grid, {:cell_image, 1}},
        {:invalid, :grid, {:cell_twice, "One", "Home"}},
        {:invalid, :grid, :image_twice},
        {:invalid, :grid, :cell_shape},
        {:invalid, :grid, :uncovered},
        {:invalid, :grid, :cells_shape},
        {:invalid, :grid, :ask},
        {:invalid, :review, :nothing_said},
        {:invalid, :review, {:item, 2, :no_pick}},
        {:invalid, :review, {:item, 2, :unnoted}},
        {:invalid, :review, :shape},
        {:invalid, :review, :empty},
        {:invalid, :review, {:count, 24}},
        {:invalid, :review, :too_long},
        {:invalid, :review, :draft_id},
        {:invalid, :review, {:item, 2, :shape}},
        {:invalid, :review, {:item, 2, :not_a_cell}},
        {:invalid, :review, {:item, 2, :twice}},
        {:invalid, :review, {:item, 2, :unmarked}}
      ] ++
      for(l <- (@lines -- [:empty]) ++ [{:too_long, 500}], do: {:invalid, :review, {:item, 2, :note, l}}) ++
      [
        {:invalid, :review, {:comment, :not_words}},
        {:invalid, :review, {:comment, :nul}},
        {:invalid, :review, {:comment, :controls}},
        {:invalid, :review, {:comment, {:too_long, 2000}}},
        {:invalid, :release, :shape},
        {:invalid, :release, :version},
        {:invalid, :release, :sha},
        {:invalid, :release, :body_empty},
        {:invalid, :release, :body_char},
        {:invalid, :release, :body_long},
        {:invalid, :release, :too_many_threads},
        {:invalid, :release, :thread_id},
        {:invalid, :release, :future},
        {:invalid, :release, :too_early},
        {:invalid, :release, :time_format},
        {:invalid, :release, :no_thread},
        {:over_budget, :day},
        {:over_budget, :store},
        {:card, :answered},
        {:card, :withdrawn},
        {:card, :not_pending},
        {:card, :not_approved},
        {:card, :spent},
        {:card, :ref_taken},
        :deployer_only,
        :builder_only,
        :not_your_thread,
        {:conflict, :named},
        {:conflict, :answers_closed},
        {:conflict, :form_closed},
        {:conflict, :draft_sent},
        {:conflict, {:forms_open, 3}},
        {:forms_limited, 20},
        {:invalid, :archive, :shape},
        {:invalid, :archive, :both},
        {:invalid, :archive, :edit_shape},
        {:invalid, :archive, {:summary, :empty}},
        {:invalid, :archive, {:summary, :not_words}},
        {:invalid, :archive, {:summary, {:too_long, 600}}},
        {:invalid, :archive, :questions},
        {:invalid, :archive, {:question, 2, :twice}},
        {:invalid, :archive, {:question, 3, :multiline}},
        {:invalid, :archive, :open},
        {:invalid, :archive, {:open, 1, {:too_long, 160}}},
        {:invalid, :archive, :answer},
        {:archive, {:live, 7, 91}},
        {:archive, :closed},
        {:archive, :changed},
        {:archive, :checking},
        {:archive, :thread_archived},
        {:archive, :not_archived},
        {:archive, :record_changed},
        {:archive_limited, 30},
        {:search, :empty},
        {:search, :too_long},
        {:search, :not_text},
        {:search, :nul},
        {:search_limited, 7},
        {:search, :unreadable},
        :search_slow,
        :search_busy,
        :upload_busy,
        :images_unavailable,
        {:agent_limited, 240, 9}
      ]
  end
end
