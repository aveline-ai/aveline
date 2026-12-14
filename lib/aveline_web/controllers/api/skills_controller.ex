defmodule AvelineWeb.Api.SkillsController do
  @moduledoc """
  A workspace's skills (docs/api.md, "Skills"): people's doors under
  `/papi/workspaces/<slug>` (behind the workspace door, any member) and
  the deployer's under `/api/workspaces/<slug>/agent` (behind the agent
  door, which has turned a builder away already). Every decision is
  `Aveline.Skills`'; this hands it the workspace, who is asking, the
  path's name and the body. A sync's body is read no further than a
  sync's own length, with an upload slot held (`AvelineWeb.Plugs.ChatUploads`,
  `AvelineWeb.Plugs.ChatBody`).
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2]

  alias Aveline.Skills
  alias AvelineWeb.Chat.Conn

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, Skills.Refusal.answer(result))

  @spec list(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def list(conn, _params), do: answer(conn, Skills.list_json(Conn.scope(conn), Conn.member(conn)))

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"skill" => name}), do: answer(conn, Skills.get_json(Conn.scope(conn), Conn.member(conn), name))

  @spec ask(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def ask(conn, _params),
    do: answer(conn, Skills.ask_json(Conn.scope(conn), Conn.member(conn), DateTime.utc_now()))

  @spec held(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def held(conn, _params), do: answer(conn, Skills.held_json(Conn.scope(conn), Conn.agent(conn)))

  @spec sync(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sync(conn, _params),
    do: answer(conn, Skills.sync_json(Conn.scope(conn), Conn.agent(conn), conn.body_params, DateTime.utc_now()))
end
