defmodule Aveline.Skills.Store do
  @moduledoc """
  The store of a workspace's skills (`skills`, `skill_syncs`,
  `skill_sync_requests`). Rows only (IO); scope first, every statement
  carries `workspace_id`. It decides nothing but what must be decided
  under the workspace row's lock, with the facts read there: what a sync
  does to what the instance holds at that moment
  (`Aveline.Skills.Rules.plan/2`), and what asking does to the request
  pending at that moment (`Rules.decide_ask/2`).

  **A sync is one transaction** holding the workspace's row (`FOR NO KEY
  UPDATE`, as a logo's change does): it reads what is held, plans, and
  either writes everything (the sync's row, the skills added, changed and
  removed, the pending request deleted and recorded on the sync) or
  nothing. So two syncs of one workspace take turns, the second judged
  against what the first left; a refused sync leaves no row.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope
  alias Aveline.Repo
  alias Aveline.Skills.{Command, Entry, Frontmatter, Listed, Plan, Request, Rules, Skill, Sync}

  @sync_cols """
  y.id, y.commit_sha, y.inserted_at, y.added, y.changed, y.removed, y.unchanged, y.agent_id, a.kind,
  a.minted_by::text, (SELECT u.username FROM users u WHERE u.id = a.minted_by),
  y.requested_by_id::text, (SELECT u.username FROM users u WHERE u.id = y.requested_by_id),
  y.requested_role, y.requested_at
  """

  @sync_from "skill_syncs y JOIN agents a ON a.workspace_id = y.workspace_id AND a.id = y.agent_id"

  @doc "How many skills the workspace holds."
  @spec count(Scope.t()) :: non_neg_integer()
  def count(%Scope{} = scope) do
    [[n]] = query!(scope, "SELECT count(*) FROM skills WHERE workspace_id = $W", []).rows
    n
  end

  @doc "The workspace's skills by name, without their text."
  @spec list(Scope.t()) :: [Listed.t()]
  def list(%Scope{} = scope) do
    query!(
      scope,
      "SELECT s.name, s.description, s.sha256, octet_length(s.body), jsonb_array_length(s.files), " <>
        "y.id, y.commit_sha, y.inserted_at " <>
        "FROM skills s JOIN skill_syncs y ON y.workspace_id = s.workspace_id AND y.id = s.sync_id " <>
        "WHERE s.workspace_id = $W ORDER BY s.name",
      []
    ).rows
    |> Enum.map(fn [name, description, sha256, bytes, files, sync_id, commit, at] ->
      %Listed{
        name: name,
        description: description,
        sha256: sha256,
        bytes: bytes,
        files: files,
        synced: %{id: sync_id, commit: commit, at: utc(at)}
      }
    end)
  end

  @doc "What the workspace holds, as a sync is judged against it: each name's sha256 and manifest."
  @spec held(Scope.t()) :: Rules.held()
  def held(%Scope{} = scope) do
    query!(scope, "SELECT name, sha256, files FROM skills WHERE workspace_id = $W", []).rows
    |> Map.new(fn [name, sha256, files] -> {name, %{sha256: sha256, files: files(files)}} end)
  end

  @doc "One skill of the workspace by its name, whole, or nil."
  @spec get(Scope.t(), String.t()) :: Skill.t() | nil
  def get(%Scope{} = scope, name) when is_binary(name) do
    case query!(
           scope,
           "SELECT s.name, s.body, s.sha256, s.title, s.description, s.files, #{@sync_cols} " <>
             "FROM skills s JOIN skill_syncs y ON y.workspace_id = s.workspace_id AND y.id = s.sync_id " <>
             "JOIN agents a ON a.workspace_id = y.workspace_id AND a.id = y.agent_id " <>
             "WHERE s.workspace_id = $W AND s.name = $1",
           [name]
         ).rows do
      [[name, body, sha256, title, description, files | sync]] ->
        %Skill{
          name: name,
          body: body,
          sha256: sha256,
          title: title,
          description: description,
          files: files(files),
          sync: sync(sync)
        }

      [] ->
        nil
    end
  end

  @doc "The workspace's newest sync, or nil for none yet."
  @spec last_sync(Scope.t()) :: Sync.t() | nil
  def last_sync(%Scope{} = scope) do
    case query!(
           scope,
           "SELECT #{@sync_cols} FROM #{@sync_from} WHERE y.workspace_id = $W ORDER BY y.id DESC LIMIT 1",
           []
         ).rows do
      [row] -> sync(row)
      [] -> nil
    end
  end

  @doc "The workspace's pending request for a sync, or nil."
  @spec pending(Scope.t()) :: Request.t() | nil
  def pending(%Scope{} = scope) do
    case query!(
           scope,
           "SELECT r.id, r.user_id::text, (SELECT u.username FROM users u WHERE u.id = r.user_id), r.role, " <>
             "r.inserted_at, r.heard_at FROM skill_sync_requests r WHERE r.workspace_id = $W",
           []
         ).rows do
      [[id, user_id, name, role, at, heard_at]] ->
        %Request{
          id: id,
          user_id: user_id,
          name: name,
          role: role(role),
          at: utc(at),
          heard_at: heard_at && utc(heard_at)
        }

      [] ->
        nil
    end
  end

  @doc """
  The pending request `id` of this workspace is heard at `now`: a read of
  the deployer's inbox is about to return its line. The first mark stays
  (a later read changes nothing), and a request already cleared or made
  anew (another id) is left alone. It raises if the write fails: the read
  that called it then answers nothing, so no line is ever returned
  without its mark.
  """
  @spec mark_heard(Scope.t(), pos_integer(), DateTime.t()) :: :ok
  def mark_heard(%Scope{} = scope, id, %DateTime{} = now) when is_integer(id) do
    query!(
      scope,
      "UPDATE skill_sync_requests SET heard_at = $2 WHERE workspace_id = $W AND id = $1 AND heard_at IS NULL",
      [id, now]
    )

    :ok
  end

  @doc """
  `user_id` asks for a sync at `now`. Their role is read here, under the
  workspace row's lock (a membership change takes the same row):
  `{:error, :not_found}` for whoever holds none now. `{:ok, request,
  asked?}`: the request pending now, and whether this call made it (a
  fresh one already pending is left as it is: `asked?` false).
  """
  @spec ask(Scope.t(), Ecto.UUID.t(), DateTime.t()) :: {:ok, Request.t(), boolean()} | {:error, :not_found}
  def ask(%Scope{} = scope, user_id, %DateTime{} = now) do
    Repo.transaction(fn ->
      lock(scope)

      role =
        case query!(scope, "SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $1::text::uuid", [
               user_id
             ]).rows do
          [[held]] -> held
          [] -> Repo.rollback(:not_found)
        end

      case Rules.decide_ask(pending(scope), now) do
        :pending ->
          {pending(scope), false}

        made when made in [:ask, :ask_again] ->
          query!(scope, "DELETE FROM skill_sync_requests WHERE workspace_id = $W", [])

          query!(
            scope,
            "INSERT INTO skill_sync_requests (workspace_id, user_id, role, inserted_at) " <>
              "VALUES ($W, $1::text::uuid, $2, $3)",
            [user_id, role, now]
          )

          {pending(scope), true}
      end
    end)
    |> case do
      {:ok, {request, asked?}} -> {:ok, request, asked?}
      {:error, :not_found} -> {:error, :not_found}
    end
  end

  @doc """
  The workspace's skills become the set `command` names, by agent
  `agent_id` at `now`, in one transaction under the workspace row's lock:
  `{:ok, sync, plan}` with everything written (a sync that changes
  nothing still records itself and clears the pending request), or a
  refusal and nothing written. `{:error, :not_found}` when the key is no
  longer this workspace's live deployer at the write; and the key's row
  is held (`FOR SHARE`) until the transaction ends, so a rotation, which
  updates that row, waits for the sync: no sync is written by a key whose
  rotation had already committed.
  """
  @spec sync(Scope.t(), pos_integer(), Command.t(), DateTime.t()) ::
          {:ok, Sync.t(), Plan.t()} | {:error, :not_found | Rules.stale() | Rules.too_many_files()}
  def sync(%Scope{} = scope, agent_id, %Command{} = command, %DateTime{} = now) when is_integer(agent_id) do
    Repo.transaction(fn ->
      lock(scope)
      live_deployer!(scope, agent_id)

      plan =
        case Rules.plan(held(scope), command.entries) do
          {:ok, plan} -> plan
          {:error, reason} -> Repo.rollback(reason)
        end

      id = record(scope, agent_id, command.commit, plan, pending(scope), now)
      query!(scope, "DELETE FROM skill_sync_requests WHERE workspace_id = $W", [])
      if plan.removed != [], do: remove(scope, plan.removed)
      Enum.each(plan.added ++ plan.changed, &put(scope, &1, id, now))
      {a_sync(scope, id), plan}
    end)
    |> case do
      {:ok, {sync, plan}} -> {:ok, sync, plan}
      {:error, reason} -> {:error, reason}
    end
  end

  # The key is this workspace's deployer and not revoked, read at the
  # write: a key rotated while its body arrived writes nothing. FOR
  # SHARE: the row is held until this transaction ends, so a rotation
  # (`Aveline.Agents.mint_deployer/3`: an UPDATE of this row) that starts
  # now waits for it; one that already holds the row is waited for here,
  # and the row is then read again, revoked. No deadlock: a rotation
  # takes its advisory lock and then agents' rows, never the workspace's
  # row, so it holds nothing a sync waits for while it waits for a sync.
  defp live_deployer!(scope, agent_id) do
    live =
      query!(
        scope,
        "SELECT 1 FROM agents WHERE workspace_id = $W AND id = $1 AND kind = 'deployer' AND revoked_at IS NULL " <>
          "FOR SHARE",
        [agent_id]
      ).num_rows == 1

    if not live, do: Repo.rollback(:not_found)
    :ok
  end

  defp record(scope, agent_id, commit, %Plan{} = plan, pending, now) do
    [[id]] =
      query!(
        scope,
        "INSERT INTO skill_syncs (workspace_id, agent_id, commit_sha, added, changed, removed, unchanged, " <>
          "requested_by_id, requested_role, requested_at, inserted_at) " <>
          "VALUES ($W, $1, $2, $3, $4, $5, $6, $7::text::uuid, $8, $9, $10) RETURNING id",
        [agent_id, commit, length(plan.added), length(plan.changed), length(plan.removed), length(plan.unchanged)] ++
          requested(pending) ++ [now]
      ).rows

    id
  end

  defp requested(nil), do: [nil, nil, nil]
  defp requested(%Request{} = r), do: [r.user_id, Atom.to_string(r.role), r.at]

  defp remove(scope, names),
    do: query!(scope, "DELETE FROM skills WHERE workspace_id = $W AND name = ANY($1)", [names])

  defp put(scope, %Entry{name: name, sha256: sha256, content: {:sent, body, files}}, sync_id, now) do
    front = Frontmatter.parse(body)

    query!(
      scope,
      "INSERT INTO skills (workspace_id, name, body, sha256, title, description, files, sync_id, inserted_at, " <>
        "updated_at) VALUES ($W, $1, $2, $3, $4, $5, $6, $7, $8, $8) " <>
        "ON CONFLICT (workspace_id, name) DO UPDATE SET body = EXCLUDED.body, sha256 = EXCLUDED.sha256, " <>
        "title = EXCLUDED.title, description = EXCLUDED.description, files = EXCLUDED.files, " <>
        "sync_id = EXCLUDED.sync_id, updated_at = EXCLUDED.updated_at",
      [
        name,
        body,
        sha256,
        front.name,
        front.description,
        Enum.map(files, &%{"path" => &1.path, "size" => &1.size}),
        sync_id,
        now
      ]
    )
  end

  defp a_sync(scope, id) do
    [row] = query!(scope, "SELECT #{@sync_cols} FROM #{@sync_from} WHERE y.workspace_id = $W AND y.id = $1", [id]).rows
    sync(row)
  end

  defp sync([
         id,
         commit,
         at,
         added,
         changed,
         removed,
         unchanged,
         agent_id,
         kind,
         minted_by,
         minted_name,
         by_id,
         by_name,
         role,
         asked_at
       ]) do
    %Sync{
      id: id,
      commit: commit,
      at: utc(at),
      added: added,
      changed: changed,
      removed: removed,
      unchanged: unchanged,
      agent: %{id: agent_id, kind: kind, minted_by_id: minted_by, minted_by_name: minted_name},
      requested:
        asked_at &&
          %Request{id: nil, user_id: by_id, name: by_name, role: role(role), at: utc(asked_at), heard_at: nil}
    }
  end

  defp files(list) when is_list(list),
    do: Enum.map(list, fn %{"path" => path, "size" => size} -> %{path: path, size: size} end)

  # The workspace's row, locked for the transaction: syncs of one
  # workspace take turns, and so do a sync and an ask (so a request is
  # either recorded on the sync that cleared it or pending after it).
  # NO KEY: the row's key is not changing, so an insert that references
  # the workspace (a message: FOR KEY SHARE) does not wait on a sync.
  defp lock(scope), do: query!(scope, "SELECT id FROM workspaces WHERE id = $W FOR NO KEY UPDATE", [])

  defp role("owner"), do: :owner
  defp role("member"), do: :member

  defp utc(%DateTime{} = at), do: at
  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
end
