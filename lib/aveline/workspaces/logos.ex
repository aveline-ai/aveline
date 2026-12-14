defmodule Aveline.Workspaces.Logos do
  @moduledoc """
  The store of a workspace's logo (`workspace_logos`, and the logo's
  bytes: a `files` row no message holds). Rows only (IO); scope first,
  every statement carries `workspace_id`. It decides nothing but what
  must be decided under the workspace row's lock, with the facts read
  there: whether the actor may (`LogoRules.may/2`, on the role their
  membership holds at the write, not the one the door saw when the
  request began: an upload's body takes its time, and a person removed
  or demoted meanwhile changes nothing), and whether there is a logo to
  remove (`LogoRules.decide_remove/1`). So two owners at once leave one
  logo and one record each, and the record's role is the one read there.

  A change is one transaction: the new file (a set), the change's row,
  and every older logo file of the workspace deleted (which nulls the
  older rows' `file_id`: they stay as the record). The keys of deleted
  files that lived in the bucket are handed back, for the door to delete
  the objects (`Aveline.Files.forget/2`).
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope
  alias Aveline.Repo
  alias Aveline.Workspaces.{LogoChange, LogoRules}

  @typedoc "A change that landed, and the bucket keys of the files it deleted."
  @type changed :: {LogoChange.t(), [String.t()]}

  @doc "The newest change of the workspace's logo, or nil for none yet."
  @spec latest(Scope.t()) :: LogoChange.t() | nil
  def latest(%Scope{} = scope) do
    case query!(
           scope,
           "SELECT l.kind, l.file_id, l.actor_id::text, u.username, l.actor_role, l.inserted_at " <>
             "FROM workspace_logos l LEFT JOIN users u ON u.id = l.actor_id " <>
             "WHERE l.workspace_id = $W ORDER BY l.id DESC LIMIT 1",
           []
         ).rows do
      [[kind, file_id, actor_id, name, role, at]] ->
        %LogoChange{
          kind: kind(kind),
          file_id: file_id,
          actor: actor_id && %{id: actor_id, name: name},
          role: role(role),
          at: utc(at)
        }

      [] ->
        nil
    end
  end

  @doc """
  The logo's file with where its bytes are (as
  `Aveline.Chat.Store.Files.image/3` gives a chat image, for
  `Aveline.Files.load/2`): only the file `id` of this workspace that a
  logo change names. Whether it is the logo now is the door's question
  (`LogoRules.decide_read/2`).
  """
  @spec file(Scope.t(), pos_integer()) :: map() | nil
  def file(%Scope{} = scope, id) when is_integer(id) do
    case query!(
           scope,
           "SELECT f.id, f.content_type, f.size, f.width, f.height, f.bytes, f.store, f.object_key, f.sha256 " <>
             "FROM workspace_logos l JOIN files f ON f.workspace_id = l.workspace_id AND f.id = l.file_id " <>
             "WHERE l.workspace_id = $W AND l.file_id = $1 AND l.kind = 'set'",
           [id]
         ).rows do
      [[id, type, size, w, h, bytes, store, key, sha256] | _] ->
        %{
          id: id,
          content_type: type,
          size: size,
          width: w,
          height: h,
          bytes: bytes,
          store: store,
          object_key: key,
          sha256: sha256
        }

      [] ->
        nil
    end
  end

  @doc """
  The logo is `upload` now, set by `actor_id` at `now`:
  `{:error, :owners_only}`, and nothing written, unless they hold the
  owner role at this moment.
  """
  @spec set(Scope.t(), LogoRules.upload() | map(), Ecto.UUID.t(), DateTime.t()) ::
          {:ok, changed()} | {:error, :owners_only}
  def set(%Scope{} = scope, upload, actor_id, now) do
    Repo.transaction(fn ->
      lock(scope)
      role = may!(scope, actor_id, :set)

      [[file_id]] =
        query!(
          scope,
          "INSERT INTO files (workspace_id, message_id, content_type, size, width, height, bytes, store, " <>
            "object_key, sha256, inserted_at) VALUES ($W, NULL, $1, $2, $3, $4, $5, $6, $7, $8, $9) RETURNING id",
          [upload.content_type, byte_size(upload.bytes), upload.width, upload.height] ++
            held(upload) ++ [:crypto.hash(:sha256, upload.bytes), now]
        ).rows

      record(scope, "set", file_id, actor_id, role, now)
      {latest(scope), drop_files(scope, file_id)}
    end)
  end

  @doc """
  The logo is removed by `actor_id` at `now`; `:unchanged` when there is
  none. `{:error, :owners_only}` unless they hold the owner role at this
  moment.
  """
  @spec remove(Scope.t(), Ecto.UUID.t(), DateTime.t()) :: {:ok, changed() | :unchanged} | {:error, :owners_only}
  def remove(%Scope{} = scope, actor_id, now) do
    Repo.transaction(fn ->
      lock(scope)
      role = may!(scope, actor_id, :remove)

      case LogoRules.decide_remove(latest(scope)) do
        :unchanged ->
          :unchanged

        :remove ->
          record(scope, "removed", nil, actor_id, role, now)
          {latest(scope), drop_files(scope, 0)}
      end
    end)
  end

  # The actor's role in this workspace now (under the lock), or the
  # transaction rolled back with the rule's refusal: no membership is
  # nobody, refused as a member is.
  defp may!(scope, actor_id, action) do
    sql = "SELECT role FROM memberships WHERE workspace_id = $W AND user_id = $1::text::uuid"

    with [[held]] <- query!(scope, sql, [actor_id]).rows,
         role = role(held),
         :ok <- LogoRules.may(role, action) do
      role
    else
      [] -> Repo.rollback(:owners_only)
      {:error, reason} -> Repo.rollback(reason)
    end
  end

  defp record(scope, kind, file_id, actor_id, role, now) do
    query!(
      scope,
      "INSERT INTO workspace_logos (workspace_id, kind, file_id, actor_id, actor_role, inserted_at) " <>
        "VALUES ($W, $1, $2, $3::text::uuid, $4, $5)",
      [kind, file_id, actor_id, Atom.to_string(role), now]
    )
  end

  # Every logo file of the workspace but `keep`: deleted; their bucket keys.
  defp drop_files(scope, keep) do
    query!(
      scope,
      "DELETE FROM files WHERE workspace_id = $W AND message_id IS NULL AND id <> $1 AND id IN " <>
        "(SELECT l.file_id FROM workspace_logos l WHERE l.workspace_id = $W AND l.file_id IS NOT NULL) " <>
        "RETURNING object_key",
      [keep]
    ).rows
    |> List.flatten()
    |> Enum.filter(&is_binary/1)
  end

  # Where the bytes are: in the bucket when `Aveline.Files.keep/4` put
  # them there (the row names the object), else in the row.
  defp held(%{object_key: key}) when is_binary(key), do: [nil, "s3", key]
  defp held(%{bytes: bytes}), do: [bytes, "database", nil]

  # The workspace's row, locked for the transaction: logo changes in one
  # workspace take turns, and so do a logo change and a membership change
  # (`Aveline.Workspaces.Members` takes this row FOR UPDATE, which this
  # lock excludes), so the role read here is the role at the write. NO
  # KEY: the row's key is not changing, so an insert that references the
  # workspace (a message, a file: FOR KEY SHARE) does not wait while a
  # logo's bytes are written.
  defp lock(scope), do: query!(scope, "SELECT id FROM workspaces WHERE id = $W FOR NO KEY UPDATE", [])

  defp kind("set"), do: :set
  defp kind("removed"), do: :removed

  defp role("owner"), do: :owner
  defp role("member"), do: :member

  defp utc(%DateTime{} = at), do: at
  defp utc(%NaiveDateTime{} = at), do: DateTime.from_naive!(at, "Etc/UTC")
end
