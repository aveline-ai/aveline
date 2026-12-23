defmodule AvelineWeb.Plugs.Parsers do
  @moduledoc """
  The endpoint's body parser, with a workspace's chat bodies left unread
  (lifted from the Workshop's `Workshop.Web.Parsers`): a request under
  `/papi/workspaces/<slug>/...` or `/api/...` passes unparsed, so its body
  is read only after its door has let the caller in
  (`AvelineWeb.Plugs.ChatBody`): nobody who may not see a workspace makes
  the server read an upload, and an upload's size says nothing about
  whether a workspace exists. Every other request is `Plug.Parsers` with
  the options given (a short length: nobody is known yet,
  `AvelineWeb.BodyLimits.outside_bytes/0`) and a clock on the whole body
  (`AvelineWeb.BodyClock`), and a body longer than they read is the API's
  own 413 (`AvelineWeb.BodyLimits`), one that cannot be read its 400: not an
  exception for the error page, which would answer on the connection as
  it was before the body was read (`AvelineWeb.Plugs.BodyEnd`).
  """

  @behaviour Plug

  alias AvelineWeb.BodyClock
  alias AvelineWeb.BodyLimits
  alias AvelineWeb.Plugs.ChatBody

  @impl true
  def init(opts), do: Plug.Parsers.init(opts)

  @impl true
  def call(conn, opts) do
    cond do
      behind_a_door?(conn) -> conn
      raw?(conn) -> Plug.Parsers.call(conn, opts)
      true -> conn |> clocked() |> Plug.Parsers.call(opts) |> BodyClock.stop() |> ChatBody.read_or_not_json()
    end
  rescue
    e in Plug.Parsers.RequestTooLargeError ->
      conn |> Plug.Conn.put_private(:chat_files, :outside) |> ChatBody.too_large(e)

    e in [Plug.Parsers.ParseError, Plug.Parsers.BadEncodingError] ->
      if ChatBody.too_slow?(e), do: ChatBody.too_slow(conn), else: ChatBody.unreadable(conn)

    e in [Bandit.HTTPError, BodyClock.TooSlow] ->
      if ChatBody.too_slow?(e), do: ChatBody.too_slow(conn), else: reraise(e, __STACKTRACE__)
  end

  defp clocked(conn), do: BodyClock.start(conn, BodyLimits.outside_bytes(), BodyLimits.json_floor())

  @doc "Whether the request's body waits for a workspace's door."
  @spec behind_a_door?(Plug.Conn.t()) :: boolean()
  def behind_a_door?(%Plug.Conn{path_info: ["papi", "workspaces", _slug | _]}), do: true
  def behind_a_door?(%Plug.Conn{path_info: ["api" | _]}), do: true
  def behind_a_door?(_conn), do: false

  # The one address whose body is a file as it is, read by its own door
  # (`AvelineWeb.SmallBody`). Everywhere else a body of a type no parser
  # reads is the 415.
  defp raw?(%Plug.Conn{path_info: ["papi", "me", "photo"]}), do: true
  defp raw?(_conn), do: false
end
