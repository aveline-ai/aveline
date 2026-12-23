defmodule AvelineWeb.Plugs.ChatUploads do
  @moduledoc """
  Before a chat upload's body is read (after the door, before
  `AvelineWeb.Plugs.ChatBody`; lifted from the Workshop's
  `Workshop.Web.Uploads`): a multipart request takes one of the node's
  upload slots and then spends one of the member's minute of uploads
  (429 past it; one refused for want of a slot spends none). The slots
  are `Aveline.Chat.UploadSlots`: two per account, four per node; 429
  when none is free. The slot is given back when the answer is sent,
  whatever it is, and by the slot's monitor if the request dies first.
  Anything that is not multipart passes untouched.

  With `agent: true` (the agent's pipeline, after the key's door): each
  agent takes its slots under its own key (`"agent:<id>"`) and under the
  account that minted the key, the name that person's own uploads are
  held under: a person and every key they minted are two at a time
  together, half of the node's. A sync of the
  workspace's skills (`chat_files: :skills`: JSON, up to 8 MB read into
  memory and decoded) takes a slot as an upload does, whatever its type
  says: the deployer's key reads two at a time at most.
  """

  @behaviour Plug

  import Plug.Conn

  alias Aveline.Chat.{People, UploadSlots}
  alias AvelineWeb.Chat.{Conn, Reply}

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, opts) do
    cond do
      skills_sync?(conn, opts) -> hold(conn, agent_names(conn))
      not multipart?(conn) -> conn
      Keyword.get(opts, :agent, false) -> hold(conn, agent_names(conn))
      true -> gate(conn)
    end
  end

  defp skills_sync?(conn, opts), do: Keyword.get(opts, :agent, false) and conn.private[:chat_files] == :skills

  defp multipart?(conn) do
    conn.method in ["POST", "PUT", "PATCH"] and
      Enum.any?(get_req_header(conn, "content-type"), &String.starts_with?(&1, "multipart/"))
  end

  # The slot first, then the minute: an upload refused because the slots
  # were taken spends none of the member's minute (the page sends it
  # again by itself, docs/client.md).
  defp gate(conn) do
    member = Conn.member(conn)

    with {:ok, ref} <- UploadSlots.acquire(member.user_id),
         {:admit, _ref, {:ok, _user_id}} <- {:admit, ref, People.upload_admit(member)} do
      held(conn, ref)
    else
      {:busy, _} ->
        Reply.refuse(conn, Aveline.Chat.Refusal.render(:upload_busy))

      {:admit, ref, {:error, reason}} ->
        UploadSlots.release(ref)
        Reply.refuse(conn, Aveline.Chat.Refusal.render(reason))
    end
  end

  # The names an agent's upload is held under: its key, and the account
  # that minted it (the person it works for, if none did), which is the
  # name that person's own uploads are held under.
  defp agent_names(conn) do
    agent = Conn.agent(conn)
    ["agent:" <> Integer.to_string(agent.id) | List.wrap(agent.minted_by || agent.user_id)]
  end

  defp hold(conn, holder) do
    case UploadSlots.acquire(holder) do
      {:ok, ref} -> held(conn, ref)
      {:busy, _} -> Reply.refuse(conn, Aveline.Chat.Refusal.render(:upload_busy))
    end
  end

  defp held(conn, ref) do
    conn
    |> put_private(:chat_upload_slot, ref)
    |> register_before_send(fn conn ->
      drop_uploads(conn)
      UploadSlots.release(ref)
      conn
    end)
  end

  @doc """
  A request that will not reach its answer through this plug's callback
  (its body's parse raised): its slot back and its files gone, now.
  """
  @spec abandon(Plug.Conn.t()) :: :ok
  def abandon(conn) do
    drop_uploads(conn)

    case conn.private[:chat_upload_slot] do
      nil -> :ok
      ref -> UploadSlots.release(ref)
    end
  end

  @doc """
  Removes the request's upload temp files: every file found in the params,
  and every file this process still owns (a parse that failed halfway
  leaves files no param names).
  """
  @spec drop_uploads(Plug.Conn.t()) :: :ok
  def drop_uploads(conn) do
    owned_upload_paths() |> Enum.each(&Plug.Upload.delete/1)

    [conn.body_params, conn.params]
    |> Enum.flat_map(&uploads/1)
    |> Enum.uniq()
    |> Enum.each(&File.rm/1)

    :ok
  end

  defp uploads(%Plug.Upload{path: path}) when is_binary(path), do: [path]
  defp uploads(%Plug.Conn.Unfetched{}), do: []
  defp uploads(%_{}), do: []
  defp uploads(map) when is_map(map), do: Enum.flat_map(map, fn {_, v} -> uploads(v) end)
  defp uploads(list) when is_list(list), do: Enum.flat_map(list, &uploads/1)
  defp uploads(_), do: []

  defp owned_upload_paths do
    Plug.Upload.Path
    |> :ets.lookup(self())
    |> Enum.map(fn {_pid, path} -> path end)
  rescue
    ArgumentError -> []
  end
end
