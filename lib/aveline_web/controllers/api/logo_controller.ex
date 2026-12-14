defmodule AvelineWeb.Api.LogoController do
  @moduledoc """
  A workspace's logo (docs/api.md, "A workspace's logo"), behind the
  workspace door: every action is one door of
  `Aveline.Workspaces.LogoDoors`, answered by `AvelineWeb.Chat.Reply`. A
  set is an upload as a chat image is: its minute and slot spent before
  its body is read (`AvelineWeb.Plugs.ChatUploads`), its size judged on
  disk before a byte is read into memory. Before either, a member at an
  owner's door has had the unknown answer
  (`AvelineWeb.Plugs.OwnersOnly`), and the body is read no further than a
  logo's own length (`AvelineWeb.Plugs.ChatBody`).
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2, send_image: 2, upload_list: 1]

  alias Aveline.Workspaces.{LogoDoors, LogoRefusal}
  alias AvelineWeb.Chat.Conn

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, LogoRefusal.answer(result))

  @spec facts(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def facts(conn, _params), do: answer(conn, LogoDoors.facts_json(Conn.scope(conn), Conn.member(conn)))

  @spec set(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def set(conn, params) do
    files = upload_list(params["logo"])
    sizes = Enum.map(files, &File.stat!(&1.path).size)

    # Called only once the sizes have passed: exactly one file.
    read = fn ->
      [%Plug.Upload{path: path}] = files
      File.read!(path)
    end

    answer(
      conn,
      LogoDoors.set_json(Conn.scope(conn), Conn.member(conn), sizes, read, Aveline.Settings.files(), DateTime.utc_now())
    )
  end

  @spec remove(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def remove(conn, _params) do
    answer(
      conn,
      LogoDoors.remove_json(Conn.scope(conn), Conn.member(conn), Aveline.Settings.files(), DateTime.utc_now())
    )
  end

  @spec image(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def image(conn, %{"version" => version}) do
    case LogoDoors.image(Conn.scope(conn), Conn.member(conn), version, Aveline.Settings.files()) do
      {:ok, stored} -> send_image(conn, {:ok, stored})
      {:error, reason} -> send_image(conn, {:error, LogoRefusal.render(reason)})
    end
  end
end
