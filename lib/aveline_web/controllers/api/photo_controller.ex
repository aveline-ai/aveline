defmodule AvelineWeb.Api.PhotoController do
  @moduledoc """
  A person's photo (docs/api.md, "A person's photo"): every action is one
  door of `Aveline.Photos`, answered by `AvelineWeb.Chat.Reply`. A set's
  body is the JPEG itself (`content-type: image/jpeg`), which no parser
  reads: it is read here, once the reader is someone, the page's token
  has passed and one of the account's minute is spent, and no further
  than a photo's own length (`AvelineWeb.SmallBody`). Signed out, a write is the 401 the account's
  other doors give; a read is the unknown answer.
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply, only: [reply: 2, refuse: 2, send_image: 2]

  alias Aveline.Photos
  alias Aveline.Photos.{Refusal, Rules}
  alias AvelineWeb.Chat.Conn

  @spec set(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def set(conn, _params) do
    with_reader(conn, fn reader ->
      with :ok <- Photos.admit(reader),
           {:ok, bytes, conn} <- body(conn) do
        answer(conn, Photos.set_json(reader, bytes, Aveline.Settings.files(), DateTime.utc_now()))
      else
        {:error, reason} -> refuse(conn, Refusal.render(reason))
        # Refused part of the way through the body: on the connection as it is now.
        {:error, reason, conn} -> refuse(conn, Refusal.render(reason))
      end
    end)
  end

  @spec remove(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def remove(conn, _params) do
    with_reader(conn, fn reader ->
      case Photos.admit(reader) do
        :ok -> answer(conn, Photos.remove_json(reader, Aveline.Settings.files()))
        {:error, reason} -> refuse(conn, Refusal.render(reason))
      end
    end)
  end

  @spec own(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def own(%Plug.Conn{assigns: %{reader: nil}} = conn, _params), do: AvelineWeb.Unknown.json(conn)

  def own(conn, %{"version" => version}),
    do: image(conn, Photos.own_image(conn.assigns.reader, version, Aveline.Settings.files()))

  @spec person(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def person(conn, %{"user" => user, "version" => version}),
    do: image(conn, Photos.image(Conn.scope(conn), Conn.member(conn), user, version, Aveline.Settings.files()))

  defp with_reader(%Plug.Conn{assigns: %{reader: nil}} = conn, _door),
    do: AvelineWeb.Doors.send_envelope(conn, {:error, :signed_out})

  defp with_reader(conn, door), do: door.(conn.assigns.reader)

  # The body, of a JPEG as the request calls it.
  defp body(conn) do
    with [type] <- get_req_header(conn, "content-type"),
         {:ok, "image", "jpeg", _params} <- Plug.Conn.Utils.content_type(type),
         {:ok, bytes, conn} <- AvelineWeb.SmallBody.read(conn, Rules.max_bytes()) do
      {:ok, bytes, conn}
    else
      {:error, :cut_off, conn} -> {:error, {:invalid, :photo, :missing}, conn}
      {:error, reason, conn} -> {:error, {:invalid, :photo, reason}, conn}
      _another_type -> {:error, {:invalid, :photo, :not_a_jpeg}}
    end
  end

  # The render step: a door's refusal (a reason) said by the area's renderer.
  defp answer(conn, result), do: reply(conn, Refusal.answer(result))

  defp image(conn, {:ok, stored}), do: send_image(conn, {:ok, stored})
  defp image(conn, {:error, reason}), do: send_image(conn, {:error, Refusal.render(reason)})
end
