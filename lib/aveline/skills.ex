defmodule Aveline.Skills do
  @moduledoc """
  The doors of a workspace's skills (docs/api.md, "Skills";
  docs/agents.md, "Skills"). A skill lives in the project's own
  repository (`.claude/skills/<name>/SKILL.md`); the instance never
  fetches one and holds no credential for the repository: the workspace's
  deployer sends what its checkout holds, stamped with the commit, and
  people read it in the page. A skill here is data, as a doc is: it never
  instructs the instance or an agent and never approves anything.

  People's (`/papi/workspaces/<slug>`, any member; anybody else met the
  unknown answer at the workspace door):

      GET  skills               the list (no text), the last sync, the pending request
      GET  skills/<name>        one skill: SKILL.md's text, its frontmatter, manifest and sync
      POST skills/sync-request  ask the deployer to sync: a request, never an approval

  The deployer's (`/api/workspaces/<slug>/agent`; a builder is 403
  `deployer_only`):

      GET  skills               every skill's name, sha256 and manifest; the last sync; the pending request
      POST skills/sync          the workspace's skills become the set named, atomically

  Each door is `parse -> load -> decide -> write -> render`: the pure
  steps are `Aveline.Skills.Rules` (and `Aveline.Skills.Frontmatter`),
  the render `Aveline.Skills.Json`; a sync's decision runs inside the
  store's transaction on what is held at that moment
  (`Aveline.Skills.Store.sync/4`). A refusal is data
  (`Aveline.Skills.Refusal`, which the controller renders).

  A request reaches the deployer as a line of its inbox (`kind:
  skills_sync`, `inbox_lines/6`); it writes no message and rings no
  bell. A sync and a request are said on the lobby (`{kind: "skills",
  event: "synced" | "requested"}`) so an open page reads the list again.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1]

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{Limiter, Member, Scope}
  alias Aveline.Chat.Store.Broadcasts
  alias Aveline.Skills.{Json, Refusal, Rules, Store}

  @typedoc "A door's answer: the JSON, or a refusal as data (`Aveline.Skills.Refusal.render/1` says it)."
  @type answer :: {:ok, String.t()} | {:error, Refusal.t()}

  # ---------- People ----------

  @doc "`GET skills`: `{skills, last_sync, pending}`: the list by name (no text), the newest sync, the pending request."
  @spec list_json(Scope.t(), Member.t()) :: answer()
  def list_json(%Scope{} = scope, %Member{role: role}) do
    with :ok <- Rules.may(role, :read) do
      {:ok,
       ok([
         {"skills", scope |> Store.list() |> Enum.map(&Json.listed_json/1)},
         {"last_sync", Json.sync_json(Store.last_sync(scope))},
         {"pending", Json.pending_json(Store.pending(scope))}
       ])}
    end
  end

  @doc "`GET skills/<name>`: `{skill}`, whole. A name that is no skill's name, or names none here, is not there."
  @spec get_json(Scope.t(), Member.t(), term()) :: answer()
  def get_json(%Scope{} = scope, %Member{role: role}, raw_name) do
    with :ok <- Rules.may(role, :read),
         {:ok, name} <- a_name(raw_name),
         %{} = skill <- Store.get(scope, name) || {:error, :not_found} do
      {:ok, ok([{"skill", Json.skill_json(skill)}])}
    end
  end

  defp a_name(raw) do
    case Rules.check_name(raw) do
      {:ok, name} -> {:ok, name}
      {:error, :name} -> {:error, :not_found}
    end
  end

  @doc """
  `POST skills/sync-request`: a member asks the deployer to send the
  skills again. `{pending, asked}`: the request pending now, and whether
  this call made it (false: one was already pending, and nothing
  changed). It only asks: the deployer decides, and syncs what its own
  checkout of the trunk holds.
  """
  @spec ask_json(Scope.t(), Member.t(), DateTime.t()) :: answer()
  def ask_json(%Scope{} = scope, %Member{user_id: user_id, role: role}, %DateTime{} = now) do
    with :ok <- Rules.may(role, :ask),
         :ok <- allow("skills_ask:" <> user_id <> ":minute", Rules.asks_per_minute()),
         {:ok, request, asked?} <- Store.ask(scope, user_id, now) do
      if asked? do
        Broadcasts.announce(scope, :inbox)
        tell(scope, "requested")
      end

      {:ok, ok([{"pending", Json.pending_json(request)}, {"asked", asked?}])}
    end
  end

  # ---------- The deployer ----------

  @doc """
  `GET agent/skills`: `{skills: [{name, sha256, files}], last_sync,
  pending, caps}`: what the instance holds, for a checkout to be compared
  with in one call. No text: the deployer has the files.
  """
  @spec held_json(Scope.t(), Agent.t()) :: answer()
  def held_json(%Scope{} = scope, %Agent{kind: kind}) do
    with :ok <- Rules.may_sync(kind) do
      {:ok,
       ok([
         {"skills", scope |> Store.held() |> Enum.sort() |> Enum.map(&Json.held_json/1)},
         {"last_sync", Json.sync_json(Store.last_sync(scope))},
         {"pending", Json.pending_json(Store.pending(scope))},
         {"caps", Json.caps_json()}
       ])}
    end
  end

  @doc """
  `POST agent/skills/sync {commit, skills: [{name, sha256, body?,
  files?}]}`: the workspace's skills become exactly the set named, in one
  transaction: `{sync, added, changed, removed}` (names), or a refusal
  and nothing written. A sync that changes nothing still records itself
  and clears the pending request.
  """
  @spec sync_json(Scope.t(), Agent.t(), term(), DateTime.t()) :: answer()
  def sync_json(%Scope{} = scope, %Agent{id: agent_id, kind: kind}, body, %DateTime{} = now) do
    with :ok <- Rules.may_sync(kind),
         :ok <- allow("skills_sync:" <> Integer.to_string(agent_id) <> ":minute", Rules.syncs_per_minute()),
         {:ok, command} <- Rules.parse_sync(body),
         {:ok, sync, plan} <- Store.sync(scope, agent_id, command, now) do
      tell(scope, "synced")

      {:ok,
       ok([
         {"sync", Json.sync_json(sync)},
         {"added", Enum.map(plan.added, & &1.name)},
         {"changed", Enum.map(plan.changed, & &1.name)},
         {"removed", plan.removed}
       ])}
    end
  end

  @doc """
  An agent's inbox lines after `cursor`: its `messages` (already read,
  `limit` at most) and, for the deployer alone, the pending request for a
  sync, in the order of their ids. The request is a line while its id is
  after the cursor or no read has returned it yet
  (`Aveline.Skills.Rules.delivers?/2`); the read that returns it for the
  first time marks it heard at `now`, before it answers. Only this door
  marks, so only this workspace's deployer can: a builder's read and
  another workspace's never load the request.
  """
  @spec inbox_lines(Scope.t(), Agent.t(), [map()], integer(), pos_integer(), DateTime.t()) :: [Rules.line()]
  def inbox_lines(%Scope{} = scope, %Agent{kind: kind}, messages, cursor, limit, %DateTime{} = now) do
    lines = Rules.inbox_lines(messages, deliverable(scope, kind, cursor), limit)
    for {:skills_sync, %{id: id, heard_at: nil}} <- lines, do: Store.mark_heard(scope, id, now)
    lines
  end

  defp deliverable(scope, kind, cursor) do
    with true <- Rules.hears_requests?(kind),
         %{} = request <- Store.pending(scope),
         true <- Rules.delivers?(request, cursor) do
      request
    else
      _ -> nil
    end
  end

  # ---------- Plumbing ----------

  # Every open page of the workspace learns that the skills moved (no skill's words).
  defp tell(scope, event), do: Broadcasts.announce(scope, {:lobby, object([{"kind", "skills"}, {"event", event}])})

  defp allow(key, per_minute) do
    case Limiter.allow([{key, per_minute, 60}]) do
      :ok -> :ok
      {:refused, _key, retry_after_s} -> {:error, {:rate_limited, max(retry_after_s, 1)}}
    end
  end
end
