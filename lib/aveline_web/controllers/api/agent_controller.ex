defmodule AvelineWeb.Api.AgentController do
  @moduledoc """
  A workspace's agent API (docs/api.md, docs/agents.md; lifted from the
  Workshop's `Workshop.Web.AgentController`), behind
  `AvelineWeb.Plugs.AgentDoor` (a key of this workspace, else the unknown
  answer). Every rule is `Aveline.Chat.AgentDoors`' (and
  `Aveline.Releases`'), given the workspace and the agent the door named.
  There is no door here that answers an approval card.

  `inbox` may hold the request up to 25 s: it subscribes to this
  workspace's inbox wake-ups and waits in this request's own process,
  which holds no database connection while it waits.
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply

  alias Aveline.Chat.{AgentDoors, Refusal, Store}
  alias AvelineWeb.Chat.Conn

  # The render step: a door's refusal (a reason) said by the chat's renderer.
  defp said(conn, result), do: reply(conn, Refusal.answer(result))
  defp image(conn, {:error, reason}), do: send_image(conn, {:error, Refusal.render(reason)})
  defp image(conn, stored), do: send_image(conn, stored)

  @spec whoami(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def whoami(conn, _params), do: said(conn, AgentDoors.whoami_json(Conn.scope(conn), Conn.agent(conn)))

  @spec inbox(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def inbox(conn, params) do
    scope = Conn.scope(conn)

    result =
      AgentDoors.inbox_json(
        scope,
        Conn.agent(conn),
        opt_string(params["after"]),
        opt_string(params["wait"]),
        System.system_time(:second)
      )

    # A kept-alive connection's process serves the next request too: it
    # stops listening, and nothing heard is left in its mailbox.
    Store.Broadcasts.unsubscribe_inbox(scope)
    said(conn, result)
  end

  @doc "A message: JSON, or a multipart form of the same fields with up to ten `images[]`."
  @spec post_message(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def post_message(conn, params) do
    files = upload_list(params["images"]) ++ upload_list(params["image"])
    fields = Map.drop(conn.body_params, ["images", "image"])

    with_files(
      conn,
      files,
      fields,
      fn bytes -> AgentDoors.post_json(Conn.scope(conn), Conn.agent(conn), fields, bytes, now_ms()) end,
      fields["grid"] not in [nil, ""]
    )
  end

  @doc "A card, with up to ten `images[]` (or the older single `image`)."
  @spec approval(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def approval(conn, params) do
    files = upload_list(params["images"]) ++ upload_list(params["image"])
    fields = Map.drop(conn.body_params, ["images", "image"])

    with_files(conn, files, fields, fn bytes ->
      AgentDoors.approval_json(
        Conn.scope(conn),
        Conn.agent(conn),
        opt_string(to_s(params["thread_id"])),
        opt_string(params["title"]),
        opt_string(params["body"]),
        opt_string(params["ref"]),
        bytes
      )
    end)
  end

  # A file under any other name is refused; then the sizes on disk are
  # judged before a byte is read into memory; only then are the files read.
  defp with_files(conn, files, fields, door, grid? \\ false) do
    sizes = AgentDoors.sizes(Enum.map(files, &File.stat!(&1.path).size), grid?)

    cond do
      holds_upload?(fields) -> said(conn, {:error, {:invalid, :images, :stray}})
      sizes == :ok -> said(conn, door.(Enum.map(files, &File.read!(&1.path))))
      true -> said(conn, sizes)
    end
  end

  defp holds_upload?(%Plug.Upload{}), do: true
  defp holds_upload?(%{} = map), do: Enum.any?(map, fn {_, v} -> holds_upload?(v) end)
  defp holds_upload?(list) when is_list(list), do: Enum.any?(list, &holds_upload?/1)
  defp holds_upload?(_), do: false

  @spec status(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def status(conn, _params),
    do: said(conn, AgentDoors.status_json(Conn.scope(conn), Conn.agent(conn), conn.body_params, now_ms()))

  @spec threads(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def threads(conn, params),
    do:
      search_reply(conn, :threads, params, fn ->
        Refusal.answer(AgentDoors.threads_json(Conn.scope(conn), Conn.agent(conn), params, now_ms()))
      end)

  @spec thread(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def thread(conn, %{"id" => id} = params),
    do:
      said(conn, AgentDoors.thread_json(Conn.scope(conn), Conn.agent(conn), id, opt_string(params["before"]), now_ms()))

  @spec handover(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def handover(conn, _params),
    do: said(conn, AgentDoors.handover_json(Conn.scope(conn), Conn.agent(conn), conn.body_params, now_ms()))

  @spec rename(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def rename(conn, %{"id" => id}),
    do: said(conn, AgentDoors.rename_json(Conn.scope(conn), Conn.agent(conn), id, conn.body_params, now_ms()))

  @doc "A card's facts by its id: the only approval there is."
  @spec card(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def card(conn, %{"id" => id}), do: said(conn, AgentDoors.card_json(Conn.scope(conn), Conn.agent(conn), id))

  @spec ask(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def ask(conn, _params), do: said(conn, AgentDoors.ask_json(Conn.scope(conn), Conn.agent(conn), conn.body_params))

  @spec archive_card(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def archive_card(conn, _params),
    do: said(conn, AgentDoors.archive_card_json(Conn.scope(conn), Conn.agent(conn), conn.body_params))

  @spec withdraw_archive_card(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def withdraw_archive_card(conn, _params),
    do: said(conn, AgentDoors.withdraw_archive_card_json(Conn.scope(conn), Conn.agent(conn), conn.body_params))

  @spec withdraw_form(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def withdraw_form(conn, %{"id" => id}),
    do: said(conn, AgentDoors.withdraw_form_json(Conn.scope(conn), Conn.agent(conn), id))

  @spec spend(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def spend(conn, %{"id" => id}), do: said(conn, AgentDoors.spend_json(Conn.scope(conn), Conn.agent(conn), id))

  @spec withdraw(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def withdraw(conn, %{"id" => id}), do: said(conn, AgentDoors.withdraw_json(Conn.scope(conn), Conn.agent(conn), id))

  @spec file(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def file(conn, %{"id" => id}), do: image(conn, AgentDoors.file(Conn.scope(conn), Conn.agent(conn), id))

  @spec releases(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def releases(conn, params),
    do: said(conn, Aveline.Releases.agent_list_json(Conn.scope(conn), opt_string(params["before"])))

  @spec post_release(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def post_release(conn, _params),
    do: said(conn, Aveline.Releases.post_json(Conn.scope(conn), Conn.agent(conn), conn.body_params, now_ms()))

  defp to_s(value) when is_integer(value), do: Integer.to_string(value)
  defp to_s(value), do: value
end
