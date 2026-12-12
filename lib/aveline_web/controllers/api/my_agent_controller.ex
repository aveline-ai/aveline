defmodule AvelineWeb.Api.MyAgentController do
  @moduledoc """
  "My agent": a workspace's builder agents for people (docs/agents.md,
  "Builder agents"), behind the workspace door: each action is one door of
  `Aveline.Agents.MyAgentDoors`. An answer that carries a key is
  `private, no-store` (every chat answer is). And, for the account,
  `revoke_all/2`: "Revoke my agent keys".
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2]

  alias Aveline.Agents.MyAgentDoors, as: Doors
  alias AvelineWeb.Chat.Conn

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, Aveline.Agents.Refusal.answer(result))

  @spec panel(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def panel(conn, _params), do: answer(conn, Doors.panel_json(Conn.scope(conn), Conn.member(conn), now_ms()))

  @spec mine(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mine(conn, _params), do: answer(conn, Doors.mine_json(Conn.scope(conn), Conn.member(conn), now()))

  @spec ask(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def ask(conn, _params), do: answer(conn, Doors.ask_json(Conn.scope(conn), Conn.member(conn), now()))

  @spec approve(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def approve(conn, %{"id" => id}),
    do: answer(conn, Doors.answer_json(Conn.scope(conn), Conn.member(conn), id, :approved, now()))

  @spec decline(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def decline(conn, %{"id" => id}),
    do: answer(conn, Doors.answer_json(Conn.scope(conn), Conn.member(conn), id, :declined, now()))

  @spec reveal(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def reveal(conn, _params), do: answer(conn, Doors.reveal_json(Conn.scope(conn), Conn.member(conn), now()))

  @spec revoke_mine(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke_mine(conn, _params), do: answer(conn, Doors.revoke_mine_json(Conn.scope(conn), Conn.member(conn), now()))

  @spec revoke(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke(conn, %{"id" => id}), do: answer(conn, Doors.revoke_json(Conn.scope(conn), Conn.member(conn), id, now()))

  @spec route(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def route(conn, params), do: answer(conn, Doors.route_json(Conn.scope(conn), Conn.member(conn), params, now()))

  @spec move(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def move(conn, %{"id" => id} = params),
    do: answer(conn, Doors.move_json(Conn.scope(conn), Conn.member(conn), id, params, now_ms()))

  @doc "`POST /papi/me/agents/revoke`: every builder key of the reader's, in every workspace."
  @spec revoke_all(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def revoke_all(conn, _params) do
    case conn.assigns.reader do
      nil -> AvelineWeb.Doors.send_envelope(conn, {:error, :signed_out})
      reader -> answer(conn, Doors.revoke_all_json(reader.user_id, now()))
    end
  end

  defp now, do: DateTime.utc_now()
  defp now_ms, do: System.system_time(:millisecond)
end
