defmodule AvelineWeb.Plugs.ChatBody do
  @moduledoc """
  A workspace's chat bodies, read only once its door has let the caller
  in (the endpoint leaves them unread: `AvelineWeb.Plugs.Parsers`;
  lifted from the Workshop's `Workshop.Web.Body`).
  The doors that take images (a new thread, a message, the agent's message
  and card; their routes carry `private: %{chat_files: true}`) read
  multipart up to 25 MB (24 MB of images, a message's most, and their
  words), JSON and forms; every other door reads JSON alone, and a form or
  multipart body sent to one is a 415 before anything decodes it. A body
  that cannot be read is a 400. Both in the API's envelope.
  """

  @behaviour Plug

  import Plug.Conn

  # A message's images (24 MB at most together) and their words: a margin, no more.
  @multipart_length 25_000_000

  @spec multipart_length() :: pos_integer()
  def multipart_length, do: @multipart_length

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    cond do
      conn.private[:chat_files] == true ->
        parse(conn, parsers())

      form?(conn) ->
        # An upload in `body_params` is no JSON field: refused before
        # anything decodes it.
        refuse(conn, 415, "unsupported_media_type", "Send JSON.")

      true ->
        parse(conn, json_only())
    end
  end

  @parsers Plug.Parsers.init(
             parsers: [:urlencoded, {:multipart, length: @multipart_length}, :json],
             pass: ["*/*"],
             json_decoder: Jason
           )

  @json_only Plug.Parsers.init(parsers: [:json], pass: ["*/*"], json_decoder: Jason)

  defp parsers, do: @parsers
  defp json_only, do: @json_only

  # A body that cannot be read is a 400 (its answer gives the upload slot
  # back and removes its files, `Workshop.Web.Uploads`). Any other
  # exception would leave the slot held until the connection closed: it is
  # given back, and the files removed, before the exception goes on.
  defp parse(conn, parsers) do
    Plug.Parsers.call(conn, parsers)
  rescue
    _ in [
      Plug.Parsers.ParseError,
      Plug.Parsers.RequestTooLargeError,
      Plug.Parsers.BadEncodingError
    ] ->
      refuse(conn, 400, "bad_request", "That is not a request.")

    e ->
      AvelineWeb.Plugs.ChatUploads.abandon(conn)
      reraise e, __STACKTRACE__
  catch
    kind, reason ->
      AvelineWeb.Plugs.ChatUploads.abandon(conn)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp form?(conn) do
    Enum.any?(get_req_header(conn, "content-type"), fn type ->
      String.starts_with?(type, "multipart/") or
        String.starts_with?(type, "application/x-www-form-urlencoded")
    end)
  end

  defp refuse(conn, status, code, message) do
    body =
      Aveline.Chat.Json.object([
        {"ok", false},
        {"error", Aveline.Chat.Json.object([{"code", code}, {"message", message}])}
      ])

    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_content_type("application/json")
    |> send_resp(status, Jason.encode!(body))
    |> halt()
  end
end
