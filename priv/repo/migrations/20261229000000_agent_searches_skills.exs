defmodule Aveline.Repo.Migrations.AgentSearchesSkills do
  @moduledoc """
  **An agent's search of the skills is recorded as its other searches
  are** (docs/api.md, "An agent's searches in a thread"): `place` may be
  `skills` too. The table's one check listed the places, so it is
  replaced by one that lists four.

  **What this migration runs, and the locks** (all on `agent_searches`,
  a small table only an agent's search with `thread_id` writes):

  1. `ADD CONSTRAINT agent_searches_shape_2 CHECK (...) NOT VALID`:
     ACCESS EXCLUSIVE, brief, no scan; it checks new writes from here on.
  2. `DROP CONSTRAINT agent_searches_shape`: ACCESS EXCLUSIVE, brief,
     metadata only.

  The next migration validates the new check (a scan under SHARE UPDATE
  EXCLUSIVE, which blocks neither reads nor writes). Between the two
  every row is still one the old check admitted, and every new row one
  the new check admits.

  **The previous release on this schema**: it writes `threads`, `docs`
  and `questions` only, each of which the new check admits; it reads
  `place` as text and shows a place it does not know as it shows docs.
  Nothing it does is refused. Dropping the old check takes nothing from
  it: the new one admits every row the old one did.

  A short lock_timeout: a deploy that cannot take the lock fails rather
  than queueing every request behind it.
  """
  use Ecto.Migration

  def after_begin do
    repo().query!("SET LOCAL lock_timeout TO '5s'")
  end

  def up do
    create constraint(:agent_searches, :agent_searches_shape_2,
             check:
               "place IN ('threads', 'docs', 'questions', 'skills') AND found >= 0 " <>
                 "AND char_length(q) BETWEEN 1 AND 200 AND actor_kind IN ('deployer', 'builder')",
             validate: false
           )

    drop constraint(:agent_searches, :agent_searches_shape)
  end

  # A local database only (docs/deploy.md, "Rollback"): rows of the new
  # place are deleted, since the old check would refuse them.
  def down do
    execute "DELETE FROM agent_searches WHERE place = 'skills'"

    create constraint(:agent_searches, :agent_searches_shape,
             check:
               "place IN ('threads', 'docs', 'questions') AND found >= 0 " <>
                 "AND char_length(q) BETWEEN 1 AND 200 AND actor_kind IN ('deployer', 'builder')"
           )

    drop constraint(:agent_searches, :agent_searches_shape_2)
  end
end
