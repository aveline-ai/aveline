defmodule AvelineWeb.Api.QueriesController do
  @moduledoc """
  A workspace's connections and saved queries (docs/api.md, "Queries";
  lifted from the Workshop's `Workshop.Web.QueriesController`): people's
  under `/papi/workspaces/<slug>`, agents' under
  `/api/workspaces/<slug>/agent`. Every decision is `Aveline.Queries`'.
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply

  alias Aveline.Queries
  alias AvelineWeb.Chat.Conn

  defp who(%Plug.Conn{assigns: %{agent: agent}}), do: {:agent, agent}

  defp who(conn) do
    %Aveline.Chat.Member{user_id: user_id, role: role} = Conn.member(conn)
    {:person, user_id, role}
  end

  defp s(conn), do: Conn.scope(conn)

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, Aveline.Queries.Refusal.answer(result))

  @spec connections(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def connections(conn, _p), do: answer(conn, Queries.connections_json(s(conn), who(conn)))

  @spec create_connection(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create_connection(conn, _p),
    do: answer(conn, Queries.create_connection_json(s(conn), who(conn), conn.body_params))

  @spec update_connection(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def update_connection(conn, %{"name" => n}),
    do: answer(conn, Queries.update_connection_json(s(conn), who(conn), n, conn.body_params))

  @spec rotate(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def rotate(conn, %{"name" => n}), do: answer(conn, Queries.rotate_json(s(conn), who(conn), n, conn.body_params))

  @spec delete_connection(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete_connection(conn, %{"name" => n}),
    do: answer(conn, Queries.delete_connection_json(s(conn), who(conn), n, conn.body_params))

  @spec test_connection(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def test_connection(conn, %{"name" => n}), do: answer(conn, Queries.test_connection_json(s(conn), who(conn), n))

  @spec list(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def list(conn, _p), do: answer(conn, Queries.list_json(s(conn), who(conn)))

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"name" => n} = p), do: answer(conn, Queries.get_json(s(conn), who(conn), n, p["v"]))

  @spec history(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def history(conn, %{"name" => n} = p), do: answer(conn, Queries.history_json(s(conn), who(conn), n, p["before"]))

  @spec docs(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def docs(conn, %{"name" => n}), do: answer(conn, Queries.docs_json(s(conn), who(conn), n))

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, _p), do: answer(conn, Queries.create_json(s(conn), who(conn), conn.body_params))

  @spec save(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def save(conn, %{"name" => n}), do: answer(conn, Queries.save_json(s(conn), who(conn), n, conn.body_params))

  @spec restore(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def restore(conn, %{"name" => n}), do: answer(conn, Queries.restore_json(s(conn), who(conn), n, conn.body_params))

  @spec delete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def delete(conn, %{"name" => n}), do: answer(conn, Queries.delete_json(s(conn), who(conn), n, conn.body_params, true))

  @spec undelete(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def undelete(conn, %{"name" => n}),
    do: answer(conn, Queries.delete_json(s(conn), who(conn), n, conn.body_params, false))

  @spec run(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def run(conn, %{"name" => n}), do: answer(conn, Queries.run_json(s(conn), who(conn), n, conn.body_params))
end
