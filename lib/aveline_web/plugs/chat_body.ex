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
  why). After either the connection is closed
  (`AvelineWeb.Plugs.BodyEnd`). All in the API's envelope.
  """

  @behaviour Plug

  import Plug.Conn

  alias AvelineWeb.BodyClock
  alias AvelineWeb.BodyLimits
  alias AvelineWeb.Plugs.BodyEnd

  @impl true
  def init(opts), do: opts

  @impl true
  def call(conn, _opts) do
    cond do
      conn.private[:chat_files] == true ->
        conn |> parse(parsers(), most(conn, BodyLimits.message_file_bytes())) |> read_or_not_json()

      conn.private[:chat_files] == :logo ->
        conn |> parse(logo_parsers(), most(conn, Aveline.Workspaces.LogoRules.max_body_bytes())) |> read_or_not_json()

      form?(conn) ->
        # An upload in `body_params` is no JSON field: refused before
        # anything decodes it.
        not_json(conn)

      conn.private[:chat_files] == :skills and not match?(%Plug.Conn.Unfetched{}, conn.body_params) ->
        # Already read (a test's connection hands its params over as a
        # map): nothing to parse, as `Plug.Parsers` has it.
        conn

      conn.private[:chat_files] == :skills ->
        conn |> parse(skills_parsers(), Aveline.Skills.Rules.max_sync_bytes()) |> a_json_body()

      true ->
        conn |> parse(json_only(), BodyLimits.json_bytes()) |> read_or_not_json()
    end
  end

  @doc """
  A body of a type no parser here reads (`application/octet-stream`, an
  image, text) is passed over unread, its params never set: at a door
  that takes JSON that is the 415 a form gets, not a controller reading
  params that are not there.
  """
  @spec read_or_not_json(Plug.Conn.t()) :: Plug.Conn.t()
  def read_or_not_json(%Plug.Conn{halted: false, body_params: %Plug.Conn.Unfetched{}} = conn), do: not_json(conn)
  def read_or_not_json(conn), do: conn

  defp not_json(conn), do: refuse(conn, 415, "unsupported_media_type", "Send JSON.")

  @parsers Plug.Parsers.init(
             parsers: [
               {:urlencoded, [length: BodyLimits.json_bytes()] ++ BodyLimits.json_read()},
               {:multipart,
                [length: BodyLimits.field_bytes(), file_length: BodyLimits.message_file_bytes()] ++
                  BodyLimits.upload_read()},
               {:json, [length: BodyLimits.json_bytes()] ++ BodyLimits.json_read()}
             ],
             pass: ["*/*"],
             json_decoder: Jason
           )

  @logo_parsers Plug.Parsers.init(
                  parsers: [
                    {:urlencoded, [length: BodyLimits.json_bytes()] ++ BodyLimits.json_read()},
                    {:multipart,
                     [length: BodyLimits.field_bytes(), file_length: Aveline.Workspaces.LogoRules.max_body_bytes()] ++
                       BodyLimits.upload_read()},
                    {:json, [length: BodyLimits.json_bytes()] ++ BodyLimits.json_read()}
                  ],
                  pass: ["*/*"],
                  json_decoder: Jason
                )

  @json_only Plug.Parsers.init(
               parsers: [{:json, [length: BodyLimits.json_bytes()] ++ BodyLimits.json_read()}],
               pass: ["*/*"],
               json_decoder: Jason
             )

  @skills_parsers Plug.Parsers.init(
                    parsers: [
                      {:json,
                       [
                         length: Aveline.Skills.Rules.max_sync_bytes(),
                         nest_all_json: true,
                         max_parse_heap_size: AvelineWeb.Plugs.SyncJson.max_heap_words()
                       ] ++ BodyLimits.json_read()}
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

  @between_parts 64_000

  # The most a body at a door that takes files may be: a multipart's
  # fields and files, and the lines between its parts (which neither
  # length counts); JSON's own length otherwise.
  defp most(conn, files) do
    if multipart?(conn), do: BodyLimits.field_bytes() + files + @between_parts, else: BodyLimits.json_bytes()
  end

  defp parse(conn, parsers, most) do
    slot? = conn.private[:chat_upload_slot] != nil
    read(conn, parsers, most, if(slot?, do: BodyLimits.upload_floor(), else: BodyLimits.json_floor()))
  end

  @doc """
  The connection with its body read by `parsers` (`Plug.Parsers.init/1`'s
  answer), or refused, halted:

    * a body that says it is longer than `most` is the door's 413 at
      once, unread;
    * the rest is read under a clock on the whole of it
      (`AvelineWeb.BodyClock`: a minute and its declared length at
      `floor` bytes a second), and one that is too slow, by the piece or
      over all, is the 408 (`too_slow/1`);
    * a body that cannot be read is a 400, one longer than it said the
      413 (`too_large/2`).

  Each answer gives the upload slot back and removes its files
  (`AvelineWeb.Plugs.ChatUploads`). Any other exception would leave the
  slot held until the connection closed: it is given back, and the files
  removed, before the exception goes on.
  """
  @with_a_body ~w(POST PUT PATCH DELETE)

  @spec read(Plug.Conn.t(), tuple(), pos_integer(), pos_integer()) :: Plug.Conn.t()
  def read(conn, parsers, most, floor) do
    declared = BodyLimits.declared(conn)

    # (A method that carries no body is not read, whatever length it says.)
    if conn.method in @with_a_body and is_integer(declared) and declared > most,
      do: too_long(conn),
      else: read_until(conn, parsers, BodyClock.now() + BodyClock.whole_ms(conn, most, floor))
  end

  defp read_until(conn, parsers, until) do
    BodyClock.run(conn, until, &Plug.Parsers.call(&1, parsers))
  rescue
    e in Plug.Parsers.RequestTooLargeError ->
      too_large(conn, e)

    e in [Plug.Parsers.ParseError, Plug.Parsers.BadEncodingError] ->
      if too_slow?(e) or late?(until), do: too_slow(conn), else: unreadable(conn)

    e ->
      # A read the clock's watch ended fails as a sender that hung up would.
      if too_slow?(e) or late?(until) do
        too_slow(conn)
      else
        AvelineWeb.Plugs.ChatUploads.abandon(conn)
        reraise e, __STACKTRACE__
      end
  catch
    kind, reason ->
      AvelineWeb.Plugs.ChatUploads.abandon(conn)
      :erlang.raise(kind, reason, __STACKTRACE__)
  end

  defp late?(until), do: BodyClock.now() >= until

  @doc """
  Whether `e` is the server's own error for a body that did not come in
  the time its reads are given (`AvelineWeb.BodyLimits`).
  """
  @spec too_slow?(Exception.t()) :: boolean()
  def too_slow?(%Bandit.HTTPError{} = e), do: Plug.Exception.status(e) == 408
  def too_slow?(%BodyClock.TooSlow{}), do: true
  # A multipart's parser wraps whatever stopped it.
  def too_slow?(%Plug.Parsers.ParseError{exception: e}), do: too_slow?(e)
  def too_slow?(_e), do: false

  @doc """
  The answer to a body that came too slowly, or stopped: the 408 in the
  API's envelope, halted, and the connection closed (what is left of the
  body is not waited for). Not the server's own 408, which is an error
  page and an error in the log for what is only a poor line.
  """
  @spec too_slow(Plug.Conn.t()) :: Plug.Conn.t()
  def too_slow(conn), do: conn |> BodyEnd.partly_read() |> refuse(408, "too_slow", BodyLimits.too_slow())

  @doc """
  The answer to a body `Plug.Parsers` would not read (`e`), halted. Plug
  raises the one error for two things, and says which in its message
  (test/aveline_web/body_limits_test.exs and skills_test.exs pin that):

    * JSON within the length and too dense to decode in the memory a
      decode may take (millions of small values): read whole, and not a
      request (a sync: its own refusal, `AvelineWeb.Plugs.SyncJson`);
    * a body longer than its door reads: the door's sentence
      (`AvelineWeb.BodyLimits`; a logo's and a sync's own), the rest of
      the body still on its way.

  A body that comes slowly is read a piece at a time, each given its
  time (`AvelineWeb.BodyLimits.json_read/0`, `upload_read/0`), and the
  whole has a clock from its declared length (`AvelineWeb.BodyClock`);
  one that stops, or comes slower than either, is the 408 `too_slow` in
  the envelope (`too_slow/1`), not the server's own.

  Either way the parser raised, and what the connection knew of its own
  reading went with it: `AvelineWeb.Plugs.BodyEnd` is told which, and
  the answer closes the connection.
  """
  @spec too_large(Plug.Conn.t(), Plug.Parsers.RequestTooLargeError.t()) :: Plug.Conn.t()
  def too_large(conn, %Plug.Parsers.RequestTooLargeError{} = e) do
    if String.contains?(Exception.message(e), "max_parse_heap_size"),
      do: conn |> BodyEnd.read() |> too_dense(),
      else: conn |> BodyEnd.partly_read() |> too_long()
  end

  defp too_dense(%Plug.Conn{private: %{chat_files: :skills}} = conn),
    do: AvelineWeb.Chat.Reply.refuse(conn, Aveline.Skills.Refusal.render({:invalid, :sync, :too_dense}))

  defp too_dense(conn), do: refuse(conn, 400, "bad_request", "That is not a request.")

  defp too_long(%Plug.Conn{private: %{chat_files: :skills}} = conn) do
    reason = {:invalid, :sync, {:too_big, Aveline.Skills.Rules.max_sync_bytes()}}
    AvelineWeb.Chat.Reply.refuse(conn, Aveline.Skills.Refusal.render(reason))
  end

  # A logo: a body no longer than a logo's file may be was too long in
  # what it sent beside the file; any other is too long to be a logo,
  # said as the logo's door says it.
  defp too_long(%Plug.Conn{private: %{chat_files: :logo}} = conn) do
    cond do
      not multipart?(conn) ->
        too_long(conn, :json)

      declared_length(conn) <= Aveline.Workspaces.LogoRules.max_body_bytes() ->
        too_long(conn, :logo_fields)

      true ->
        AvelineWeb.Chat.Reply.refuse(conn, Aveline.Workspaces.LogoRefusal.render({:invalid, :logo, :too_big}))
    end
  end

  defp too_long(%Plug.Conn{private: %{chat_files: true}} = conn),
    do: too_long(conn, if(multipart?(conn), do: :message, else: :json))

  defp too_long(%Plug.Conn{private: %{chat_files: :outside}} = conn), do: too_long(conn, :outside)
  defp too_long(conn), do: too_long(conn, :json)

  defp too_long(conn, kind), do: refuse(conn, 413, "too_large", BodyLimits.sentence(kind))

  @doc """
  The answer to a body that is not what its type says (JSON that is not
  JSON, bytes that are not UTF-8, a multipart that is not one): 400,
  halted. JSON was read to its end to find that out; a multipart's parser
  stops where it breaks.
  """
  @spec unreadable(Plug.Conn.t()) :: Plug.Conn.t()
  def unreadable(conn) do
    conn = if multipart?(conn), do: BodyEnd.partly_read(conn), else: BodyEnd.read(conn)
    refuse(conn, 400, "bad_request", "That is not a request.")
  end

  defp multipart?(conn),
    do: Enum.any?(get_req_header(conn, "content-type"), &String.starts_with?(&1, "multipart/"))

  # The length the request says it has; one that says none is taken for long.
  defp declared_length(conn) do
    with [value] <- get_req_header(conn, "content-length"),
         {n, ""} <- Integer.parse(value) do
      n
    else
      _ -> :infinity
    end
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
