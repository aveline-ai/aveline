defmodule Aveline.Chat.Store.Files do
  @moduledoc """
  The images messages hold. Rows only (IO); scope first, every statement carries
  `workspace_id` (`Aveline.Chat.Store.query!/3`). Split from
  `Aveline.Chat.Store` by concern; the SQL is as it was.
  """

  import Aveline.Chat.Store, only: [query!: 3]

  alias Aveline.Chat.Scope

  @type scope :: Scope.t()

  @doc """
  An image a message of the workspace holds, with its bytes. With `agent:
  true`, never one an aside holds.
  """
  @spec image(scope(), integer(), keyword()) :: map() | nil
  def image(scope, id, opts \\ []) when is_integer(id) do
    hide =
      if opts[:agent],
        do:
          " AND NOT EXISTS (SELECT 1 FROM messages m WHERE m.workspace_id = f.workspace_id AND m.id = f.message_id AND m.aside)",
        else: ""

    case query!(
           scope,
           "SELECT f.id, f.content_type, f.size, f.width, f.height, f.bytes, " <>
             "(SELECT m.thread_id FROM messages m WHERE m.workspace_id = f.workspace_id AND m.id = f.message_id) " <>
             "FROM files f WHERE f.workspace_id = $W AND f.id = $1" <> hide,
           [id]
         ).rows do
      [[id, type, size, w, h, bytes, thread_id]] ->
        %{id: id, content_type: type, size: size, width: w, height: h, bytes: bytes, thread_id: thread_id}

      _ ->
        nil
    end
  end
end
