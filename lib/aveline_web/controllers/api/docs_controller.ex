defmodule AvelineWeb.Api.DocsController do
  @moduledoc """
  A workspace's docs (docs/api.md, "Docs"; lifted from the Workshop's
  `Workshop.Web.DocsController`): people's under `/papi/workspaces/<slug>`
  (behind the workspace door) and agents' under
  `/api/workspaces/<slug>/agent` (behind the agent door, both kinds).
  Every decision is `Aveline.Docs`'; this hands it the workspace, who is
  asking, the path's slug, the query and the body.
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply

  alias Aveline.Docs
  alias AvelineWeb.Chat.Conn

  defp who(%Plug.Conn{assigns: %{agent: agent}}), do: {:agent, agent}

  defp who(conn) do
    %Aveline.Chat.Member{user_id: user_id, role: role} = Conn.member(conn)
    {:person, user_id, role}
  end

  defp s(conn), do: Conn.scope(conn)

  @spec list(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def list(conn, params), do: reply(conn, Docs.list_json(s(conn), who(conn), params))

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"doc" => slug} = p), do: reply(conn, Docs.get_json(s(conn), who(conn), slug, p["v"], p["section"]))

  @spec question_search(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def question_search(conn, params), do: reply(conn, Docs.question_search_json(s(conn), who(conn), params))

  @spec history(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def history(conn, %{"doc" => slug} = p), do: reply(conn, Docs.history_json(s(conn), who(conn), slug, p["before"]))

  @spec orientation(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def orientation(conn, _params), do: reply(conn, Docs.orientation_json(s(conn), who(conn)))

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, _params), do: reply(conn, Docs.create_json(s(conn), who(conn), conn.body_params))

  @spec save(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def save(conn, %{"doc" => slug}), do: reply(conn, Docs.save_json(s(conn), who(conn), slug, conn.body_params))

  @spec edit(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def edit(conn, %{"doc" => slug}), do: reply(conn, Docs.edit_json(s(conn), who(conn), slug, conn.body_params))

  @spec questions(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def questions(conn, %{"doc" => slug}),
    do: reply(conn, Docs.questions_json(s(conn), who(conn), slug, conn.body_params))

  @spec links(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def links(conn, _params), do: reply(conn, Docs.links_json(s(conn), who(conn)))

  @spec restore(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def restore(conn, %{"doc" => slug}),
    do: reply(conn, Docs.restore_json(s(conn), who(conn), slug, conn.body_params))

  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"doc" => slug}),
    do: reply(conn, Docs.delete_json(s(conn), who(conn), slug, conn.body_params, true))

  @spec undelete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def undelete(conn, %{"doc" => slug}),
    do: reply(conn, Docs.delete_json(s(conn), who(conn), slug, conn.body_params, false))

  @spec tags(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def tags(conn, _params), do: reply(conn, Docs.tags_json(s(conn), who(conn)))

  @spec create_tag(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create_tag(conn, _params), do: reply(conn, Docs.create_tag_json(s(conn), who(conn), conn.body_params))

  @spec update_tag(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update_tag(conn, %{"doc" => slug}),
    do: reply(conn, Docs.update_tag_json(s(conn), who(conn), slug, conn.body_params))

  @spec delete_tag(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete_tag(conn, %{"doc" => slug}), do: reply(conn, Docs.delete_tag_json(s(conn), who(conn), slug))

  @spec board(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def board(conn, params), do: reply(conn, Docs.board_json(s(conn), who(conn), params))

  @spec views(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def views(conn, _params), do: reply(conn, Docs.views_json(s(conn), who(conn)))

  @spec create_view(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create_view(conn, _params), do: reply(conn, Docs.create_view_json(s(conn), who(conn), conn.body_params))

  @spec update_view(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update_view(conn, %{"doc" => slug}),
    do: reply(conn, Docs.update_view_json(s(conn), who(conn), slug, conn.body_params))

  @spec delete_view(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete_view(conn, %{"doc" => slug}), do: reply(conn, Docs.delete_view_json(s(conn), who(conn), slug))
end
