defmodule AvelineWeb.Plugs.ChatBody do
  @moduledoc """
  A workspace's chat bodies, read only once its door has let the caller
  in (the endpoint leaves them unread: `AvelineWeb.Plugs.Parsers`;
  lifted from the Workshop's `Workshop.Web.Body`).
  The doors that take images (a new thread, a message, the agent's message
  and card; their routes carry `private: %{chat_files: true}`) read
  multipart (25 MB of files: 24 MB of images, a message's most, and a
  margin; 1 MB of fields beside them, the words), JSON and forms (1.5 MB
  each); a workspace's logo (`chat_files: :logo`) reads the same with a
  logo's own length of files
  (`Aveline.Workspaces.LogoRules.max_body_bytes/0`), and a longer body is
  the logo's own refusal, said without reading it to its end; a sync of
  the workspace's skills (`chat_files: :skills`) reads JSON alone up to a
  sync's own length (`Aveline.Skills.Rules.max_sync_bytes/0`) within a
  sync's own bound of memory (`AvelineWeb.Plugs.SyncJson`), and a
  longer body is the sync's own refusal, unread past that, and anything
  but a JSON object (another content type or none, an empty body, a JSON
  array, string or number) is the 400; every other
  door reads JSON alone (1.5 MB), and a form or multipart body sent to
  one is a 415 before anything decodes it. A body that cannot be read is a
  400; one longer than its door reads is a 413 `too_large` with the most
  it reads (`AvelineWeb.BodyLimits`, where every length here is, and
  why), unread past that. All in the API's envelope.
  """

  @behaviour Plug

  import Plug.Conn

  alias AvelineWeb.BodyLimits

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    cond do
      conn.private[:chat_files] == true ->
        parse(conn, parsers())

      conn.private[:chat_files] == :logo ->
        parse(conn, logo_parsers())

      form?(conn) ->
        # An upload in `body_params` is no JSON field: refused before
        # anything decodes it.
        refuse(conn, 415, "unsupported_media_type", "Send JSON.")

      conn.private[:chat_files] == :skills and not match?(%Plug.Conn.Unfetched{}, conn.body_params) ->
        # Already read (a test's connection hands its params over as a
        # map): nothing to parse, as `Plug.Parsers` has it.
        conn

      conn.private[:chat_files] == :skills ->
        conn |> parse(skills_parsers()) |> a_json_body()

      true ->
        parse(conn, json_only())
    end
  end

  @parsers Plug.Parsers.init(
             parsers: [
               {:urlencoded, length: BodyLimits.json_bytes()},
               {:multipart, length: BodyLimits.field_bytes(), file_length: BodyLimits.message_file_bytes()},
               {:json, length: BodyLimits.json_bytes()}
             ],
             pass: ["*/*"],
             json_decoder: Jason
           )

  @logo_parsers Plug.Parsers.init(
                  parsers: [
                    {:urlencoded, length: BodyLimits.json_bytes()},
                    {:multipart,
                     length: BodyLimits.field_bytes(), file_length: Aveline.Workspaces.LogoRules.max_body_bytes()},
                    {:json, length: BodyLimits.json_bytes()}
                  ],
                  pass: ["*/*"],
                  json_decoder: Jason
                )

  @json_only Plug.Parsers.init(
               parsers: [{:json, length: BodyLimits.json_bytes()}],
               pass: ["*/*"],
               json_decoder: Jason
             )

  @skills_parsers Plug.Parsers.init(
                    parsers: [
                      {:json,
                       length: Aveline.Skills.Rules.max_sync_bytes(),
                       nest_all_json: true,
                       max_parse_heap_size: AvelineWeb.Plugs.SyncJson.max_heap_words()}
                    ],
                    pass: ["*/*"],
                    json_decoder: {AvelineWeb.Plugs.SyncJson, :decode!, []}
                  )

  # A sync's body is a JSON object, or it is not a request. Its parser
  # nests whatever JSON it decoded under `_json` (`nest_all_json`), so an
  # object is told from an array, a string or a number, from a body of no
  # bytes (read as `%{}`) and from a body under another content type or
  # under none (passed over unread: `pass`). The object is then the
  # body's params, as at every other door.
  defp a_json_body(%Plug.Conn{halted: true} = conn), do: conn

  defp a_json_body(%Plug.Conn{body_params: %{"_json" => %{} = object} = params} = conn)
       when not is_struct(params),
       do: %{conn | body_params: object}

  defp a_json_body(conn), do: refuse(conn, 400, "bad_request", "That is not a request.")

  defp parsers, do: @parsers
  defp logo_parsers, do: @logo_parsers
  defp json_only, do: @json_only
  defp skills_parsers, do: @skills_parsers

  # A body that cannot be read is a 400 (its answer gives the upload slot
  # back and removes its files, `Workshop.Web.Uploads`). Any other
  # exception would leave the slot held until the connection closed: it is
  # given back, and the files removed, before the exception goes on.
  defp parse(conn, parsers) do
    Plug.Parsers.call(conn, parsers)
  rescue
    e in Plug.Parsers.RequestTooLargeError ->
      too_large(conn, e)

    _ in [Plug.Parsers.ParseError, Plug.Parsers.BadEncodingError] ->
      refuse(conn, 400, "bad_request", "That is not a request.")

    e ->
      AvelineWeb.Plugs.ChatUploads.abandon(conn)
      reraise e, __STACKTRACE__
  catch
    kind, reason ->
      AvelineWeb.Plugs.ChatUploads.abandon(conn)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  # Too long to be a logo: said as the logo's door says it.
  defp too_large(%Plug.Conn{private: %{chat_files: :logo}} = conn, _e) do
    AvelineWeb.Chat.Reply.refuse(conn, Aveline.Workspaces.LogoRefusal.render({:invalid, :logo, :too_big}))
  end

  # Too long to be a sync, or within the length and too dense to decode
  # in the memory a sync's decode may take (`AvelineWeb.Plugs.SyncJson`;
  # Plug raises the one error for both, and says which in its message:
  # test/aveline_web/skills_test.exs pins that): said as the sync's door
  # says each.
  defp too_large(%Plug.Conn{private: %{chat_files: :skills}} = conn, e) do
    reason =
      if String.contains?(Exception.message(e), "max_parse_heap_size"),
        do: {:invalid, :sync, :too_dense},
        else: {:invalid, :sync, {:too_big, Aveline.Skills.Rules.max_sync_bytes()}}

    AvelineWeb.Chat.Reply.refuse(conn, Aveline.Skills.Refusal.render(reason))
  end

  defp too_large(%Plug.Conn{private: %{chat_files: true}} = conn, _e) do
    multipart? = Enum.any?(get_req_header(conn, "content-type"), &String.starts_with?(&1, "multipart/"))
    refuse_too_large(conn, if(multipart?, do: :message, else: :json))
  end

  defp too_large(conn, _e), do: refuse_too_large(conn, :json)

  @doc "The answer to a body longer than its door reads: 413 `too_large`, halted."
  @spec refuse_too_large(Plug.Conn.t(), :json | :message) :: Plug.Conn.t()
  def refuse_too_large(conn, kind) when kind in [:json, :message],
    do: refuse(conn, 413, "too_large", BodyLimits.sentence(kind))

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
