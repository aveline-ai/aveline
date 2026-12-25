defmodule AvelineWeb.Api.SkillsController do
  @moduledoc """
  A workspace's skills (docs/api.md, "Skills"): people's doors under
  `/papi/workspaces/<slug>` (behind the workspace door, any member) and
  agents' under `/api/workspaces/<slug>/agent` (behind the agent door:
  the search and the read of one skill are both kinds', what is held
  and the sync the deployer's, which the handlers ask again). Every decision is
  `Aveline.Skills`'; this hands it the workspace, who is asking, the
  path's name and the body. A sync's body is read no further than a
  sync's own length, with an upload slot held (`AvelineWeb.Plugs.ChatUploads`,
  `AvelineWeb.Plugs.ChatBody`).
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2, search_reply: 4]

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

  # An agent's `GET skills`: with `q` a search (both kinds; with
  # `thread_id` recorded against that thread, as its other searches
  # are), without it what the instance holds (the deployer alone).
  @spec held(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def held(conn, params),
    do:
      search_reply(conn, :skills, params, fn ->
        Skills.Refusal.answer(Skills.search_json(Conn.scope(conn), Conn.agent(conn), params))
      end)

  @spec read(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def read(conn, %{"skill" => name} = params),
    do: answer(conn, Skills.read_json(Conn.scope(conn), Conn.agent(conn), name, params["section"]))

  @spec sync(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def sync(conn, _params),
    do: answer(conn, Skills.sync_json(Conn.scope(conn), Conn.agent(conn), conn.body_params, DateTime.utc_now()))
end
