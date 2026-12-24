defmodule AvelineWeb.Chat.Reply do
  @moduledoc """
  How every chat door writes its answer (lifted from the Workshop's
  `Workshop.Web.Reply`): JSON, `private, no-store`, the envelope's status;
  an image with the strict headers. A "not there" is the unknown answer
  itself (`AvelineWeb.Unknown.json/1`), byte for byte: another
  workspace's id, an id that names nothing and an address that names no
  workspace all read the same.
  """

  import Plug.Conn

  alias Aveline.Chat.Json

  @spec reply(Plug.Conn.t(), Json.answer()) :: Plug.Conn.t()
  def reply(conn, {:ok, json}) when is_binary(json) do
    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_content_type("application/json")
    |> send_resp(200, json)
  end

  def reply(conn, {:error, error}), do: error(conn, error)

  @doc """
  An agent's search door, answered: with `thread_id` the search is
  recorded against that thread for its people to see
  (`Aveline.Chat.SearchLines`), and a thread the agent may not write in
  is refused before the search runs. `door` answers as `reply/2` takes
  it. A person's call is the door alone.
  """
  @spec search_reply(Plug.Conn.t(), Aveline.Chat.SearchLines.Rules.place(), map(), (-> Json.answer())) ::
          Plug.Conn.t()
  def search_reply(conn, place, params, door) do
    scope = AvelineWeb.Chat.Conn.scope(conn)

    case Aveline.Chat.SearchLines.around(scope, conn.assigns[:agent], params, place, door) do
      {:refused, reason} -> reply(conn, Aveline.Chat.Refusal.answer({:error, reason}))
      answer -> reply(conn, answer)
    end
  end

  @spec error(Plug.Conn.t(), Json.error()) :: Plug.Conn.t()
  def error(conn, {:not_found, _}), do: AvelineWeb.Unknown.json(conn)

  def error(conn, error) do
    {status, body} = Json.error(error)

    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_content_type("application/json")
    |> send_resp(status, body)
  end

  @doc "A refusal before the controller (with `retry-after` when it says): written and halted."
  @spec refuse(Plug.Conn.t(), Json.error()) :: Plug.Conn.t()
  def refuse(conn, error) do
    conn =
      case Json.retry_after_s(error) do
        nil -> conn
        s -> put_resp_header(conn, "retry-after", Integer.to_string(s))
      end

    conn |> error(error) |> halt()
  end

  @doc """
  An image as the chat serves it: its sniffed type only, inline, kept by
  the reader's own browser alone (`private`) for good, since a file never
  changes under its id; never sniffed by the browser into something else.
  """
  @spec send_image(Plug.Conn.t(), {:ok, map()} | {:error, Json.error()}) :: Plug.Conn.t()
  def send_image(conn, {:ok, %{id: id, content_type: type, bytes: bytes}}) do
    conn
    |> put_resp_header("cache-control", "private, max-age=31536000, immutable")
    |> put_resp_header("x-content-type-options", "nosniff")
    |> put_resp_header("content-disposition", "inline; filename=\"image-#{id}\"")
    |> put_resp_header("content-security-policy", "default-src 'none'; sandbox")
    |> put_resp_content_type(type, nil)
    |> send_resp(200, bytes)
  end

  def send_image(conn, {:error, error}), do: error(conn, error)

  @doc "The uploads, in order; anything that is not an upload is dropped."
  @spec upload_list(term()) :: [Plug.Upload.t()]
  def upload_list(list) when is_list(list), do: for(%Plug.Upload{} = u <- list, do: u)
  def upload_list(%Plug.Upload{} = one), do: [one]

  def upload_list(%{} = indexed) do
    indexed |> Enum.sort_by(fn {k, _} -> k end) |> Enum.map(fn {_, v} -> v end) |> upload_list()
  end

  def upload_list(_), do: []

  @spec string(term()) :: String.t()
  def string(value) when is_binary(value), do: value
  def string(_), do: ""

  @doc "A non-empty string, else nil."
  @spec opt_string(term()) :: String.t() | nil
  def opt_string(value) when is_binary(value) and value != "", do: value
  def opt_string(_), do: nil

  @doc "Now, in epoch milliseconds: read at the edge, handed to the doors."
  @spec now_ms() :: integer()
  def now_ms, do: System.system_time(:millisecond)
end
