defmodule AvelineWeb.Workshop.DocsRefusalsTest do
  @moduledoc """
  Every refusal of the docs' doors (`Aveline.Docs`: docs, versions,
  questions, search, tags, views and boards), its status and body byte for
  byte: the wire the doors spoke before their refusals became data
  (docs/api.md, "Docs"). `@rendered` names each by the reason it is now
  (`Aveline.Docs.Refusal`); the doors are driven to say every one a request
  can reach, and the renderer says every one (some only a race or a day's
  budget reaches). A new reason gets a row here; `PRINT_REFUSALS=1`
  prints what the doors say now, as rows.
  """
  use AvelineWeb.WorkshopCase, async: false

  @rendered [
    {{:invalid, :title, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A doc needs a title.\"}}"},
    {{:invalid, :title, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A title cannot be empty.\"}}"},
    {{:invalid, :title, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A title is one line.\"}}"},
    {{:invalid, :title, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :title, :controls}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A title is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :title, {:too_long, 200}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A title is 200 characters at most.\"}}"},
    {{:invalid, :summary, :not_text}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a summary.\"}}"},
    {{:invalid, :summary, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A summary is one line.\"}}"},
    {{:invalid, :summary, {:too_long, 255}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A summary is 255 characters at most.\"}}"},
    {{:invalid, :body, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A doc needs a body (it may be empty).\"}}"},
    {{:invalid, :body, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :body, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A doc is 100,000 characters at most: split it.\"}}"},
    {{:invalid, :why, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Say why, in a line: it is kept in the doc's history.\"}}"},
    {{:invalid, :why, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A why is one line.\"}}"},
    {{:invalid, :why, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :why, :controls}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A why is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :why, {:too_long, 500}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A why is 500 characters at most.\"}}"},
    {{:invalid, :questions, :not_list}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Questions are a list of words.\"}}"},
    {{:invalid, :questions, :too_many}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A doc answers at most 20 questions.\"}}"},
    {{:invalid, :question, :not_text}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A question is words.\"}}"},
    {{:invalid, :question, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A question cannot be empty.\"}}"},
    {{:invalid, :question, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A question is one line.\"}}"},
    {{:invalid, :question, :controls}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A question is plain text on one line: no tabs or control characters.\"}}"},
    {{:invalid, :question, {:too_long, 140}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A question is 140 characters at most.\"}}"},
    {{:invalid, :tags, :not_list}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Tags are a list of tag names.\"}}"},
    {{:invalid, :tags, :too_many}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Sixteen tags at most.\"}}"},
    {{:invalid, :tags, :twice}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A tag is named twice.\"}}"},
    {{:invalid, :tags, {:unknown, ["nope", "gone"]}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"No tag named nope, gone: make it under Tags first.\"}}"},
    {{:invalid, :tags, {:scope_twice, ["status:"]}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"One tag a scope: status: is named twice.\"}}"},
    {{:invalid, :thread, :people}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Only an agent records a doc's change in a thread.\"}}"},
    {{:invalid, :thread, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A thread is its id.\"}}"},
    {{:forbidden, :not_your_thread}, 403,
     "{\"ok\":false,\"error\":{\"code\":\"not_your_thread\",\"message\":\"That thread is another agent's: read it, but do not write in it.\"}}"},
    {{:invalid, :base, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name the version you read (`base`).\"}}"},
    {{:conflict, {:changed, 1, 2}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"changed\",\"message\":\"This doc changed since version 1: it is at version 2 now. Read it again.\",\"current\":2}}"},
    {{:conflict, :deleted}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"deleted\",\"message\":\"That doc is deleted: undelete it first.\"}}"},
    {{:invalid, :edits, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name the edits: [{replace, with}].\"}}"},
    {{:invalid, :edits, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Each edit is {replace, with}: the exact old text and the new.\"}}"},
    {{:invalid, :edits, :none}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name at least one edit.\"}}"},
    {{:invalid, :edits, :too_many}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Twenty edits at most; send the whole body instead.\"}}"},
    {{:invalid, :edits, {:matches, 1, 2}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Edit 1 matches 2 times; it must match exactly once: add more of the text around it.\"}}"},
    {{:invalid, :edits, {:matches, 1, 0}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Edit 1 matches 0 times; it must match exactly once.\"}}"},
    {{:invalid, :edits, {:shape, 1}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Edit 1 needs the exact text to replace and its replacement.\"}}"},
    {{:invalid, :question_change, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name a question to `add` or to `remove`.\"}}"},
    {{:invalid, :question, :not_listed}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That doc does not list that question.\"}}"},
    {{:invalid, :question, :listed}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That doc lists that question already.\"}}"},
    {{:invalid, :version, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Name the version to restore.\"}}"},
    {{:invalid, :version, :current}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is the current version already.\"}}"},
    {{:conflict, :orientation}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"orientation\",\"message\":\"The orientation cannot be deleted: every app has one, and the agents read it first.\"}}"},
    {{:conflict, :already_deleted}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"unchanged\",\"message\":\"That doc is deleted already.\"}}"},
    {{:conflict, :not_deleted}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"unchanged\",\"message\":\"That doc is not deleted.\"}}"},
    {{:invalid, :search, :too_long}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"200 characters at most.\"}}"},
    {{:invalid, :search, :not_text}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a search.\"}}"},
    {{:invalid, :search, :nul}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Plain text only.\"}}"},
    {{:invalid, :tag_filter, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A tag filter is tag names, separated by commas.\"}}"},
    {{:invalid, :tag_filter, :too_many}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Sixteen tags at most.\"}}"},
    {{:invalid, :move, :shape}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A move is from one tag to another of its scope, or to or from none (null).\"}}"},
    {{:conflict, {:moved, "status", "status:todo"}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"moved\",\"message\":\"Someone moved it to status:todo meanwhile.\"}}"},
    {{:conflict, {:moved, "status", nil}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"moved\",\"message\":\"Someone took its status tag off meanwhile.\"}}"},
    {{:invalid, :cursor, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a cursor.\"}}"},
    {{:invalid, :offset, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not an offset.\"}}"},
    {{:invalid, :rows, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Rows are a column and how many, as in status:todo:70.\"}}"},
    {{:invalid, :column, :no_group}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"This view groups by nothing: it has no columns.\"}}"},
    {{:invalid, :column, {:not_of, "status"}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A column is a tag of status, or none.\"}}"},
    {{:invalid, :board, :no_group}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"This view groups by nothing: it has no board.\"}}"},
    {{:invalid, :section, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A section is named by its heading, 200 characters at most.\"}}"},
    {{:invalid, :section, :no_headings}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"This doc has no headings: read it whole.\"}}"},
    {{:invalid, :section, {:none, ["One", "Two"]}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"No one section of this doc is headed that. Its headings: One; Two\"}}"},
    {{:invalid, :tag_slug, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A tag needs a name.\"}}"},
    {{:invalid, :tag_slug, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A tag is lowercase letters, digits and hyphens, with one colon for a scope (status:todo).\"}}"},
    {{:invalid, :tag_description, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A tag needs a description: what it means.\"}}"},
    {{:invalid, :tag_description, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A description is one line.\"}}"},
    {{:invalid, :tag_description, {:too_long, 280}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A description is 280 characters at most.\"}}"},
    {{:invalid, :color, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A colour is one of grey, blue, green, amber, red, pink, violet, ink.\"}}"},
    {{:invalid, :position, :range}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A position is a whole number from 0 to 999, or none.\"}}"},
    {{:conflict, {:tag_taken, "ops"}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"taken\",\"message\":\"A tag named ops exists already.\"}}"},
    {{:conflict, {:tag_taken, "status:todo"}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"taken\",\"message\":\"A tag named status:todo exists already.\"}}"},
    {{:conflict, :scope_clash}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"scope\",\"message\":\"A doc would then carry two tags of one scope: change those docs first.\"}}"},
    {{:invalid, :view_name, :missing}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A view needs a name.\"}}"},
    {{:invalid, :view_name, :empty}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A view's name cannot be empty.\"}}"},
    {{:invalid, :view_name, :multiline}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A view's name is one line.\"}}"},
    {{:invalid, :view_name, {:too_long, 60}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A view's name is 60 characters at most.\"}}"},
    {{:invalid, :view_name, {:too_long, 200}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A view's name is 200 characters at most.\"}}"},
    {{:invalid, :edited_days, :range}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Edited within is 1 to 365 days, or none.\"}}"},
    {{:invalid, :group_by, :format}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"Group by a tag scope, such as status.\"}}"},
    {{:invalid, :sort, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"An order is recent, oldest or title.\"}}"},
    {{:invalid, :layout, :unknown}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A layout is list or board.\"}}"},
    {{:invalid, :layout, :board_without_group}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A board groups by a scope: choose one to group by.\"}}"},
    # Only a race, a budget, a clock or a limit reaches these.
    {{:over_cap, 300}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"docs_budget\",\"message\":\"300 doc versions a day for each writer. Try again tomorrow.\",\"retry_after_s\":3600}}"},
    {{:invalid, :tags, {:gone, ["ops", "area:ci"]}}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"No tag is named ops, area:ci now: make it under Tags first.\"}}"},
    {{:conflict, :slug_full}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"slug_taken\",\"message\":\"Too many docs share that title: choose another.\"}}"},
    {{:invalid, :body, :too_many_bytes}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"A doc is 400,000 bytes at most: split it.\"}}"},
    {{:search_limited, 7}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_limited\",\"message\":\"60 searches a minute: wait a moment and search again.\",\"retry_after_s\":7}}"},
    {:search_slow, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_slow\",\"message\":\"That search took too long: try fewer or plainer words.\",\"retry_after_s\":2}}"},
    {:threads_slow, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_slow\",\"message\":\"That search took too long and was stopped: try again in a moment.\",\"retry_after_s\":2}}"},
    {{:invalid, :search, :unreadable}, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That search cannot be read: use plain words.\"}}"},
    {:search_busy, 429,
     "{\"ok\":false,\"error\":{\"code\":\"search_busy\",\"message\":\"Too many searches are running: try again in a moment.\",\"retry_after_s\":1}}"},
    {{:conflict, :views_full}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"views_full\",\"message\":\"50 views at most: delete one first.\"}}"},
    {{:conflict, {:pins_full, :docs}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"pins_full\",\"message\":\"You can pin 30 docs at most: unpin one first.\"}}"},
    {{:conflict, {:pins_full, :views}}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"pins_full\",\"message\":\"You can pin 30 views at most: unpin one first.\"}}"},
    {{:conflict, :tags_full}, 409,
     "{\"ok\":false,\"error\":{\"code\":\"tags_full\",\"message\":\"300 tags at most: delete one first.\"}}"},
    {:not_found, 404, "{\"ok\":false,\"error\":{\"code\":\"not_found\",\"message\":\"Not found\"}}"},
    {:not_a_request, 422,
     "{\"ok\":false,\"error\":{\"code\":\"validation_failed\",\"message\":\"That is not a request.\"}}"},
    {{:rate_limited, 7}, 429,
     "{\"ok\":false,\"error\":{\"code\":\"rate_limited\",\"message\":\"That's a lot at once. Try again in a minute.\",\"retry_after_s\":7}}"}
  ]

  test "every reason renders exactly as the doors said it" do
    for {reason, status, body} <- @rendered do
      assert Aveline.Chat.Json.error(Aveline.Docs.Refusal.render(reason)) == {status, body}, inspect(reason)
    end
  end

  test "the area's lib holds no refusal sentence but its renderer's" do
    files =
      ["lib/aveline/docs.ex" | Path.wildcard("lib/aveline/docs/**/*.ex")] --
        ["lib/aveline/docs/refusal.ex"]

    for file <- files do
      text = File.read!(file)
      refute text =~ ~r/\{:(conflict|limited|invalid|not_found|forbidden), "/, file
      refute text =~ ~r/\{:error, "[A-Z0-9]/, file
      refute text =~ ~r/invalid\("/, file
    end
  end

  defp bytes(conn), do: {conn.status, conn.resp_body}

  defp a(path, body, key \\ nil), do: bytes(agent_post(path, body, key || token()))
  defp g(path), do: bytes(agent_get(path))

  defp doc(fields),
    do: Map.merge(%{"title" => "T", "body" => "b", "why" => "w"}, fields)

  defp move(slug, from, to),
    do: bytes(person_post(account("member"), "/docs/#{slug}/move", %{"from" => from, "to" => to}))

  defp view(fields), do: Map.merge(%{"name" => "V"}, fields)

  # Every refusal a request reaches: {reason, the request}.
  defp driven do
    long = fn n -> String.duplicate("x", n) end
    q21 = for i <- 1..21, do: "Q#{i}?"
    t17 = for i <- 1..17, do: "t#{i}"

    [
      {{:invalid, :title, :missing}, fn -> a("/docs", %{"body" => "b", "why" => "w"}) end},
      {{:invalid, :title, :empty}, fn -> a("/docs", doc(%{"title" => " "})) end},
      {{:invalid, :title, :multiline}, fn -> a("/docs", doc(%{"title" => "a\nb"})) end},
      {{:invalid, :title, :nul}, fn -> a("/docs", doc(%{"title" => "a\u0000b"})) end},
      {{:invalid, :title, :controls}, fn -> a("/docs", doc(%{"title" => "a\tb"})) end},
      {{:invalid, :title, {:too_long, 200}}, fn -> a("/docs", doc(%{"title" => long.(201)})) end},
      {{:invalid, :summary, :not_text}, fn -> a("/docs", doc(%{"summary" => 5})) end},
      {{:invalid, :summary, :multiline}, fn -> a("/docs", doc(%{"summary" => "a\nb"})) end},
      {{:invalid, :summary, {:too_long, 255}}, fn -> a("/docs", doc(%{"summary" => long.(256)})) end},
      {{:invalid, :body, :missing}, fn -> a("/docs", doc(%{"body" => 5})) end},
      {{:invalid, :body, :nul}, fn -> a("/docs", doc(%{"body" => "a\u0000"})) end},
      {{:invalid, :body, :too_long}, fn -> a("/docs", doc(%{"body" => long.(100_001)})) end},
      {{:invalid, :why, :missing}, fn -> a("/docs", %{"title" => "T", "body" => "b"}) end},
      {{:invalid, :why, :multiline}, fn -> a("/docs", doc(%{"why" => "a\nb"})) end},
      {{:invalid, :why, :nul}, fn -> a("/docs", doc(%{"why" => "a\u0000"})) end},
      {{:invalid, :why, :controls}, fn -> a("/docs", doc(%{"why" => "a\tb"})) end},
      {{:invalid, :why, {:too_long, 500}}, fn -> a("/docs", doc(%{"why" => long.(501)})) end},
      {{:invalid, :questions, :not_list}, fn -> a("/docs", doc(%{"questions" => 5})) end},
      {{:invalid, :questions, :too_many}, fn -> a("/docs", doc(%{"questions" => q21})) end},
      {{:invalid, :question, :not_text}, fn -> a("/docs", doc(%{"questions" => [5]})) end},
      {{:invalid, :question, :empty}, fn -> a("/docs", doc(%{"questions" => [" "]})) end},
      {{:invalid, :question, :multiline}, fn -> a("/docs", doc(%{"questions" => ["a\nb"]})) end},
      {{:invalid, :question, :controls}, fn -> a("/docs", doc(%{"questions" => ["a\tb"]})) end},
      {{:invalid, :question, {:too_long, 140}}, fn -> a("/docs", doc(%{"questions" => [long.(141)]})) end},
      {{:invalid, :tags, :not_list}, fn -> a("/docs", doc(%{"tags" => 5})) end},
      {{:invalid, :tags, :too_many}, fn -> a("/docs", doc(%{"tags" => t17})) end},
      {{:invalid, :tags, :twice}, fn -> a("/docs", doc(%{"tags" => ["ops", "ops"]})) end},
      {{:invalid, :tags, {:unknown, ["nope", "gone"]}}, fn -> a("/docs", doc(%{"tags" => ["nope", "gone"]})) end},
      {{:invalid, :tags, {:scope_twice, ["status:"]}},
       fn -> a("/docs", doc(%{"tags" => ["status:todo", "status:done"]})) end},
      {{:invalid, :thread, :people}, fn -> bytes(person_post(account("owner"), "/docs", doc(%{"thread" => 1}))) end},
      {{:invalid, :thread, :format}, fn -> a("/docs", doc(%{"thread" => "x"})) end},
      {{:forbidden, :not_your_thread},
       fn ->
         id = thread()
         member = account("member")
         Repo.query!("UPDATE users SET username = 'Bo' WHERE id = $1::text::uuid", [member.id])
         {:ok, %{token: key}} = mint_builder("Bo")
         a("/docs", doc(%{"thread" => id}), key)
       end},
      {{:invalid, :base, :missing}, fn -> a("/docs/deploys", %{"body" => "b", "why" => "w"}) end},
      {{:conflict, {:changed, 1, 2}}, fn -> a("/docs/deploys", %{"base" => 1, "body" => "b", "why" => "w"}) end},
      {{:conflict, :deleted}, fn -> a("/docs/gone", %{"base" => 2, "body" => "b", "why" => "w"}) end},
      {{:invalid, :edits, :missing}, fn -> a("/docs/deploys/edit", %{"base" => 2, "why" => "w"}) end},
      {{:invalid, :edits, :shape}, fn -> a("/docs/deploys/edit", %{"base" => 2, "why" => "w", "edits" => [5]}) end},
      {{:invalid, :edits, :none}, fn -> a("/docs/deploys/edit", %{"base" => 2, "why" => "w", "edits" => []}) end},
      {{:invalid, :edits, :too_many},
       fn ->
         edits = List.duplicate(%{"replace" => "a", "with" => "b"}, 21)
         a("/docs/deploys/edit", %{"base" => 2, "why" => "w", "edits" => edits})
       end},
      {{:invalid, :edits, {:matches, 1, 2}},
       fn -> a("/docs/deploys/edit", %{"base" => 2, "why" => "w", "edits" => [%{"replace" => "x", "with" => "y"}]}) end},
      {{:invalid, :edits, {:matches, 1, 0}},
       fn -> a("/docs/deploys/edit", %{"base" => 2, "why" => "w", "edits" => [%{"replace" => "q", "with" => "y"}]}) end},
      {{:invalid, :edits, {:shape, 1}},
       fn -> a("/docs/deploys/edit", %{"base" => 2, "why" => "w", "edits" => [%{"replace" => "", "with" => "y"}]}) end},
      {{:invalid, :question_change, :missing}, fn -> a("/docs/deploys/questions", %{"why" => "w"}) end},
      {{:invalid, :question, :not_listed},
       fn -> a("/docs/deploys/questions", %{"why" => "w", "remove" => "Never asked?"}) end},
      {{:invalid, :question, :listed}, fn -> a("/docs/deploys/questions", %{"why" => "w", "add" => "How?"}) end},
      {{:invalid, :version, :missing}, fn -> a("/docs/deploys/restore", %{"why" => "w"}) end},
      {{:invalid, :version, :current}, fn -> a("/docs/deploys/restore", %{"why" => "w", "version" => 2}) end},
      {{:conflict, :orientation}, fn -> a("/docs/orientation/delete", %{"why" => "w"}) end},
      {{:conflict, :already_deleted}, fn -> a("/docs/gone/delete", %{"why" => "w"}) end},
      {{:conflict, :not_deleted}, fn -> a("/docs/deploys/undelete", %{"why" => "w"}) end},
      {{:invalid, :search, :too_long}, fn -> g("/docs?q=" <> long.(201)) end},
      {{:invalid, :search, :not_text}, fn -> g("/docs?q[]=a") end},
      {{:invalid, :search, :nul}, fn -> g("/docs?q=a%00b") end},
      {{:invalid, :tag_filter, :format}, fn -> g("/docs?tag=Bad") end},
      {{:invalid, :tag_filter, :too_many}, fn -> g("/docs?tag=" <> Enum.map_join(1..17, ",", &"t#{&1}")) end},
      {{:invalid, :move, :shape}, fn -> move("both", "status:todo", "ops") end},
      {{:conflict, {:moved, "status", "status:todo"}}, fn -> move("both", "status:done", nil) end},
      {{:conflict, {:moved, "status", nil}}, fn -> move("flat", "status:todo", "status:done") end},
      {{:invalid, :cursor, :format}, fn -> g("/docs?before=x") end},
      {{:invalid, :offset, :format}, fn -> g("/docs?view=plain&offset=x") end},
      {{:invalid, :rows, :format}, fn -> g("/docs-board?view=board&rows=x") end},
      {{:invalid, :column, :no_group}, fn -> g("/docs?view=plain&column=ops") end},
      {{:invalid, :column, {:not_of, "status"}}, fn -> g("/docs?view=board&column=ops") end},
      {{:invalid, :board, :no_group}, fn -> g("/docs-board?view=plain") end},
      {{:invalid, :section, :format}, fn -> g("/docs/deploys?section=" <> long.(201)) end},
      {{:invalid, :section, :no_headings}, fn -> g("/docs/flat?section=One") end},
      {{:invalid, :section, {:none, ["One", "Two"]}}, fn -> g("/docs/deploys?section=Three") end},
      {{:invalid, :tag_slug, :missing}, fn -> a("/doc-tags", %{"description" => "d"}) end},
      {{:invalid, :tag_slug, :format}, fn -> a("/doc-tags", %{"slug" => "Bad", "description" => "d"}) end},
      {{:invalid, :tag_description, :missing}, fn -> a("/doc-tags", %{"slug" => "new"}) end},
      {{:invalid, :tag_description, :multiline}, fn -> a("/doc-tags", %{"slug" => "new", "description" => "a\nb"}) end},
      {{:invalid, :tag_description, {:too_long, 280}},
       fn -> a("/doc-tags", %{"slug" => "new", "description" => long.(281)}) end},
      {{:invalid, :color, :unknown},
       fn -> a("/doc-tags", %{"slug" => "new", "description" => "d", "color" => "orange"}) end},
      {{:invalid, :position, :range},
       fn -> a("/doc-tags", %{"slug" => "new", "description" => "d", "position" => 1000}) end},
      {{:conflict, {:tag_taken, "ops"}}, fn -> a("/doc-tags", %{"slug" => "ops", "description" => "d"}) end},
      {{:conflict, {:tag_taken, "status:todo"}}, fn -> a("/doc-tags/ops", %{"slug" => "status:todo"}) end},
      {{:conflict, :scope_clash}, fn -> a("/doc-tags/ops", %{"slug" => "status:later"}) end},
      {{:invalid, :view_name, :missing}, fn -> a("/doc-views", %{}) end},
      {{:invalid, :view_name, :empty}, fn -> a("/doc-views", view(%{"name" => " "})) end},
      {{:invalid, :view_name, :multiline}, fn -> a("/doc-views", view(%{"name" => "a\nb"})) end},
      {{:invalid, :view_name, {:too_long, 60}}, fn -> a("/doc-views", view(%{"name" => long.(61)})) end},
      {{:invalid, :view_name, {:too_long, 200}}, fn -> a("/doc-views", view(%{"name" => long.(201)})) end},
      {{:invalid, :edited_days, :range}, fn -> a("/doc-views", view(%{"edited_days" => 366})) end},
      {{:invalid, :group_by, :format}, fn -> a("/doc-views", view(%{"group_by" => "Bad!"})) end},
      {{:invalid, :sort, :unknown}, fn -> a("/doc-views", view(%{"sort" => "x"})) end},
      {{:invalid, :layout, :unknown}, fn -> a("/doc-views", view(%{"layout" => "x"})) end},
      {{:invalid, :layout, :board_without_group}, fn -> a("/doc-views", view(%{"layout" => "board"})) end}
    ]
  end

  defp arrange do
    _ = agent_get("/orientation") |> ok!()

    for slug <- ~w(ops status:todo status:done) do
      _ = agent_post("/doc-tags", %{"slug" => slug, "description" => "d"}) |> ok!()
    end

    body = "# One\nA\n# Two\nB x x"
    _ = agent_post("/docs", doc(%{"title" => "Deploys", "body" => body, "questions" => ["How?"]})) |> ok!()
    _ = agent_post("/docs/deploys", %{"base" => 1, "body" => body, "why" => "again"}) |> ok!()
    _ = agent_post("/docs", doc(%{"title" => "Flat", "body" => "no headings"})) |> ok!()
    _ = agent_post("/docs", doc(%{"title" => "Gone", "tags" => ["ops", "status:todo"]})) |> ok!()
    _ = agent_post("/docs/gone/delete", %{"why" => "w"}) |> ok!()
    _ = agent_post("/docs", doc(%{"title" => "Both", "tags" => ["ops", "status:todo"]})) |> ok!()
    _ = agent_post("/doc-views", %{"name" => "Plain"}) |> ok!()
    _ = agent_post("/doc-views", %{"name" => "Board", "group_by" => "status", "layout" => "board"}) |> ok!()
    :ok
  end

  test "the doors say every refusal a request reaches, byte for byte" do
    arrange()
    rendered = Map.new(@rendered, fn {reason, status, body} -> {reason, {status, body}} end)

    seen =
      for {reason, request} <- driven() do
        Aveline.Chat.Limiter.reset()
        said = request.()

        if System.get_env("PRINT_REFUSALS") == "1" do
          {status, body} = said
          IO.puts("    {#{inspect(reason)}, #{status},\n     #{inspect(body, printable_limit: :infinity)}},")
        else
          assert Map.fetch(rendered, reason) == {:ok, said}, inspect(reason)
        end

        reason
      end

    assert length(Enum.uniq(seen)) == length(seen)
  end

  # Postgres holds no NUL byte: each is refused before a statement.
  test "a NUL byte in what a read is asked for is refused, whatever the parameter" do
    arrange()

    for {path, status} <- [
          {"/docs?q=a%00b", 422},
          {"/docs?q=%00&counts=1", 422},
          {"/docs?tag=a%00b", 422},
          {"/docs?tag=ops,%00", 422},
          {"/docs?before=1_%00", 422},
          {"/docs?view=a%00b", 404},
          {"/docs?view=board&q=a%00b", 422},
          {"/docs?view=board&tag=a%00b", 422},
          {"/docs?view=board&column=status:%00", 422},
          {"/docs?view=board&offset=%00", 422},
          {"/docs-board?view=a%00b", 404},
          {"/docs-board?view=board&q=a%00b", 422},
          {"/docs-board?view=board&tag=a%00b", 422},
          {"/doc-questions?q=a%00b", 422},
          {"/doc-questions?offset=%00", 422},
          {"/docs/a%00b", 404},
          {"/docs/deploys?v=%00", 404},
          {"/docs/deploys?section=a%00b", 422}
        ] do
      assert {path, elem(g(path), 0)} == {path, status}
    end
  end
end
