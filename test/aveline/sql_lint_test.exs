defmodule Aveline.SqlLintTest do
  @moduledoc """
  The tenancy proof's lint (the v2 brief, "Tenancy and its proof"): every
  SQL statement in `lib/` that names a workspace table (`FROM`, `JOIN`,
  `INTO` or `UPDATE` one) says `workspace_id`. A statement is a string
  literal, or a chain of them joined with `<>` (the stores build their SQL
  so), with interpolations left out. The allowlist names each exception
  and why.
  """
  use ExUnit.Case, async: true

  @scoped ~w(agents threads messages files reads aside_tags reactions pins presence releases forms grids
             invites membership_events workspace_logos agent_prefs agent_requests agent_events agent_event_reads
             skills skill_syncs skill_sync_requests grid_reviews grid_review_items doc_pins view_pins
             archive_cards thread_records agent_searches thread_search message_search)
  @names Enum.join(@scoped, "|")
  @names_table ~r/\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:#{@names})\b/i

  # {file, a fragment of the statement}: why it may name a workspace table
  # without workspace_id.
  @allowlist [
    # "Revoke my agent keys": a person's own builders, in every workspace
    # they are in, by their own account (POST /papi/me/agents/revoke).
    {"lib/aveline/agents/builders.ex", "UPDATE agents SET revoked_at = $2 WHERE kind = 'builder' AND user_id"},
    # An invite link is found by its token alone: the token names its
    # workspace, which every following statement then carries.
    {"lib/aveline/workspaces/members.ex", "WHERE i.token_hash = $1 AND w.deleted_at IS NULL"},
    # A sign-in's held invite, checked by its id alone at redemption: the
    # id came from a row this instance wrote from a valid token.
    {"lib/aveline/workspaces/members.ex", "WHERE i.id = $1::text::uuid AND w.deleted_at IS NULL"}
  ]

  defp statements(ast) do
    {_, found} =
      Macro.prewalk(ast, [], fn
        {:<>, _, _} = node, acc -> {:skip, [text(node) | acc]}
        {:<<>>, _, _} = node, acc -> {:skip, [text(node) | acc]}
        node, acc when is_binary(node) -> {node, [node | acc]}
        node, acc -> {node, acc}
      end)

    found
  end

  defp text({:<>, _, [l, r]}), do: text(l) <> text(r)
  defp text({:<<>>, _, parts}), do: Enum.map_join(parts, &text/1)
  defp text(s) when is_binary(s), do: s
  defp text(_other), do: " ? "

  test "the lint sees what it guards" do
    bad = ~S'''
    def a, do: q("SELECT 1 FROM messages m " <> "WHERE m.id = $1")
    def b, do: q("UPDATE threads SET title = $1 WHERE id = #{x}")
    def c, do: q("SELECT 1 FROM messages WHERE workspace_id = $W")
    '''

    found = bad |> Code.string_to_quoted!() |> statements() |> Enum.filter(&Regex.match?(@names_table, &1))
    assert length(found) == 3
    assert Enum.count(found, &(not String.contains?(&1, "workspace_id"))) == 2
  end

  test "every statement naming a workspace table carries workspace_id" do
    offences =
      for file <- Path.wildcard("lib/**/*.ex"),
          statement <- file |> File.read!() |> Code.string_to_quoted!() |> statements(),
          Regex.match?(@names_table, statement),
          not String.contains?(statement, "workspace_id"),
          not Enum.any?(@allowlist, fn {f, fragment} -> f == file and String.contains?(statement, fragment) end),
          do: {file, statement}

    assert offences == []
  end
end
