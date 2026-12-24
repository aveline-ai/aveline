defmodule AvelineWeb.Plugs.PlainQuery do
  @moduledoc """
  A page asked for with a query that cannot be read (bytes that are not
  UTF-8, `?found=%00%ff`) is answered as the page without it, not the
  server's 400 page: a page's query only ever says where on the page
  (the search a thread, a doc or a skill was opened from, a view), and
  the client reads its own address. `GET` and `HEAD` of pages alone:
  the JSON doors (`/papi`, `/api`) keep their own refusal.
  """

  @behaviour Plug

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{method: method, query_string: query} = conn, _opts)
      when method in ["GET", "HEAD"] and query != "" do
    if page?(conn) and not readable?(query), do: %{conn | query_string: ""}, else: conn
  end

  def call(conn, _opts), do: conn

  # The segment as the router will read it: `%70api` is `papi`.
  defp page?(%Plug.Conn{path_info: [door | _]}), do: URI.decode(door) not in ["papi", "api", "socket"]
  defp page?(_conn), do: true

  @doc "Whether a query string decodes (as `Plug.Conn.fetch_query_params/2` would decode it)."
  @spec readable?(String.t()) :: boolean()
  def readable?(query) do
    _ = Plug.Conn.Query.decode(query, %{}, validate_utf8: true)
    true
  rescue
    Plug.Conn.InvalidQueryError -> false
  end
end
