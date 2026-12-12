defmodule Aveline.Queries.Rules do
  @moduledoc """
  Pure: data in, data out. Saved queries' rules (lifted from the
  Workshop's `Workshop.Queries`; docs/queries.md): a name (immutable,
  `^[a-z][a-z0-9-]{0,39}$`), a one-line description, the SQL (10,000
  characters at most), a why on every version; and how a run is bounded.
  Versions, whys and actors work as docs' do (`Aveline.Docs.Rules`).
  Also what a connection may hold (`check_connection/1`).
  """

  alias Aveline.Docs.Rules, as: Docs

  @name ~r/^[a-z][a-z0-9-]{0,39}$/

  @spec max_sql() :: pos_integer()
  def max_sql, do: 10_000
  @spec max_description() :: pos_integer()
  def max_description, do: 280
  @spec page() :: pos_integer()
  def page, do: 100
  @spec history_page() :: pos_integer()
  def history_page, do: 50

  @doc "Rows a run answers at most (one more is fetched, to know it was cut)."
  @spec max_rows() :: pos_integer()
  def max_rows, do: 1_000

  @doc "The encoded result's size at most, in bytes."
  @spec max_result_bytes() :: pos_integer()
  def max_result_bytes, do: 1_000_000

  @doc "One cell's text at most, in characters (cut with an ellipsis past it)."
  @spec max_cell() :: pos_integer()
  def max_cell, do: 2_000

  @doc "How long a result, and an error, is kept and shared (ms)."
  @spec ok_ttl_ms() :: pos_integer()
  def ok_ttl_ms, do: 60_000
  @spec error_ttl_ms() :: pos_integer()
  def error_ttl_ms, do: 10_000

  @doc """
  A caller's budget a minute, for runs that really run (a cached answer
  costs nothing): 60 runs and 20 s of running time; and fresh runs (Run
  again) 10 a minute.
  """
  @spec runs_per_minute() :: pos_integer()
  def runs_per_minute, do: 60
  @spec run_ms_per_minute() :: pos_integer()
  def run_ms_per_minute, do: 20_000
  @spec fresh_per_minute() :: pos_integer()
  def fresh_per_minute, do: 10

  @doc "The note on every agent answer that carries a query's text or rows: docs' own."
  @spec note() :: String.t()
  def note, do: Docs.note()

  @spec name?(term()) :: boolean()
  def name?(name), do: is_binary(name) and Regex.match?(@name, name)

  @spec check_name(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_name(name) when is_binary(name) do
    if name?(name),
      do: {:ok, name},
      else: {:error, "A name is lowercase letters, digits and hyphens, starting with a letter, 40 at most."}
  end

  def check_name(_), do: {:error, "A query needs a name."}

  @spec check_description(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_description(raw) when is_binary(raw),
    do: Docs.check_tag_description(raw) |> relabel()

  def check_description(_), do: {:error, "A query needs a description: what it answers."}

  defp relabel({:error, sentence}),
    do: {:error, String.replace(sentence, "A description", "A query's description")}

  defp relabel(ok), do: ok

  @spec check_sql(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_sql(raw) when is_binary(raw) do
    sql = raw |> String.replace("\r\n", "\n") |> String.replace("\r", "\n") |> String.trim()

    cond do
      sql == "" -> {:error, "A query needs its SQL."}
      not String.valid?(sql) or String.contains?(sql, <<0>>) -> {:error, "Plain text only."}
      String.length(sql) > max_sql() -> {:error, "A query is 10,000 characters at most."}
      not query_start?(sql) -> {:error, not_a_query()}
      true -> {:ok, sql}
    end
  end

  def check_sql(_), do: {:error, "A query needs its SQL."}

  @doc "What a saved SQL that does not start as a query is told."
  @spec not_a_query() :: String.t()
  def not_a_query,
    do: "A saved query reads: it starts with SELECT, WITH, VALUES, TABLE or a parenthesis."

  @doc """
  Whether SQL starts as a query: its first word, after whitespace and
  comments (`--` lines, `/* */` blocks, nested as Postgres nests them),
  is SELECT, WITH, VALUES or TABLE, or it starts with a parenthesis.
  Checked before anything reaches the database, so a write is never even
  prepared (analysing one locks its table).
  """
  @spec query_start?(String.t()) :: boolean()
  def query_start?(sql) when is_binary(sql) do
    rest = skip_comments(sql)
    Regex.match?(~r/\A(\(|(select|with|values|table)(?![a-z0-9_$]))/i, rest)
  end

  defp skip_comments(sql) do
    case String.trim_leading(sql) do
      # Postgres ends a line comment at a newline or a carriage return.
      "--" <> rest ->
        case String.split(rest, ["\n", "\r"], parts: 2) do
          [_, after_line] -> skip_comments(after_line)
          _ -> ""
        end

      "/*" <> rest ->
        rest |> skip_block(1) |> skip_comments()

      other ->
        other
    end
  end

  defp skip_block(rest, 0), do: rest
  defp skip_block("", _), do: ""
  defp skip_block("*/" <> rest, depth), do: skip_block(rest, depth - 1)
  defp skip_block("/*" <> rest, depth), do: skip_block(rest, depth + 1)
  defp skip_block(<<_::utf8, rest::binary>>, depth), do: skip_block(rest, depth)
  defp skip_block(<<_, rest::binary>>, depth), do: skip_block(rest, depth)

  @spec check_why(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_why(raw), do: Docs.check_why(raw)

  @doc "The saved SQL as it is sent: trimmed, a trailing semicolon dropped."
  @spec body(String.t()) :: String.t()
  def body(sql), do: sql |> String.trim() |> String.trim_trailing(";") |> String.trim_trailing()

  @doc """
  The statement a run sends, after the saved SQL has been prepared on its
  own (`Aveline.Queries.Runner`): SQL that parses alone as one statement
  has its parentheses balanced outside literals and comments, so it cannot
  close the wrapper; and every name the wrapper uses carries `tag`, fresh
  each run, so nothing inside can name them.

  The saved SQL is a subquery (any query: `SELECT`, `WITH`, `VALUES`,
  `TABLE`; anything else, a write, DDL, `COPY`, is a syntax error), at
  most one row past the cap, each row turned into its JSON text by the
  database (`row_to_json`: names and order kept, duplicates too; one text
  column, so no type the driver cannot read ever reaches it). The database
  then counts the bytes: a running total of the rows' text, and only rows
  while it is within `max_result_bytes/0` are sent; the first row past it
  is sent as null with the cut column true, so the app knows the result
  was cut and never receives more than the cap. The newline before the
  closing parenthesis ends a trailing `--` comment.

  The remote server is not trusted to keep its catalogue honest: every
  function, operator, cast and type the wrapper names is written with its
  schema (`pg_catalog.octet_length`, `OPERATOR(pg_catalog.<=)`,
  `CAST(... AS pg_catalog.text)`), so a role that creates
  `public.octet_length` or puts `public` before `pg_catalog` in its
  `search_path` cannot change what is counted. (The numbers are literals:
  bigint compared with an integer literal resolves to pg_catalog's
  operators.) A server that lies anyway (a hand-written one) is bounded by
  the instance itself: `Aveline.Queries.Runner` runs with a heap limit.
  """
  @spec wrapped(String.t(), String.t()) :: String.t()
  def wrapped(sql, tag) do
    cap = max_result_bytes()

    wrapper_prefix(tag) <>
      body(sql) <>
      "\n) AS q_#{tag} LIMIT #{max_rows() + 1}) x_#{tag}) w_#{tag} " <>
      "WHERE (w_#{tag}.n_#{tag} OPERATOR(pg_catalog.-) w_#{tag}.l_#{tag}) OPERATOR(pg_catalog.<=) #{cap}"
  end

  @doc "The part of the wrapper before the saved SQL (positions in errors count from after it)."
  @spec wrapper_prefix(String.t()) :: String.t()
  def wrapper_prefix(tag) do
    cap = max_result_bytes()
    {w, x, j, n, l} = {"w_" <> tag, "x_" <> tag, "j_" <> tag, "n_" <> tag, "l_" <> tag}

    "SELECT CASE WHEN #{w}.#{n} OPERATOR(pg_catalog.<=) #{cap} THEN #{w}.#{j} END, " <>
      "#{w}.#{n} OPERATOR(pg_catalog.>) #{cap} FROM (" <>
      "SELECT #{x}.#{j}, pg_catalog.sum(pg_catalog.octet_length(#{x}.#{j})) OVER (ROWS UNBOUNDED PRECEDING) AS #{n}, " <>
      "pg_catalog.octet_length(#{x}.#{j}) AS #{l} FROM (" <>
      "SELECT CAST(pg_catalog.row_to_json(q_#{tag}) AS pg_catalog.text) AS #{j} FROM (\n"
  end

  @doc "The statement timeout a run gets, in ms."
  @spec timeout_ms() :: pos_integer()
  def timeout_ms, do: 5_000

  @doc "How many runs this node holds at once."
  @spec concurrency() :: pos_integer()
  def concurrency, do: 2

  @doc "How many runs one workspace holds at once (so no workspace holds every slot)."
  @spec workspace_concurrency() :: pos_integer()
  def workspace_concurrency, do: 1

  @doc """
  The most a run's processes (its task, its connection) may hold, in
  bytes, binaries they reference included: past it the process is killed,
  never the node. The database is asked to send ~1 MB at most; a server
  that lies (or a flood of notices or a huge error) meets this instead. A
  legitimate run at the cap peaks far below it (docs/queries.md).
  """
  @spec run_heap_bytes() :: pos_integer()
  def run_heap_bytes, do: 64_000_000

  @doc "The heap limit as `Process.flag(:max_heap_size, ...)` takes it."
  @spec max_heap() :: map()
  def max_heap,
    do: %{size: div(run_heap_bytes(), 8), kill: true, error_logger: false, include_shared_binaries: true}

  @doc "What a run killed at the heap limit is told."
  @spec too_large() :: String.t()
  def too_large, do: "That result was too large: the run was stopped."

  # ---------- Connections ----------

  @doc "What a connection's URL template must hold where the password goes."
  @spec placeholder() :: String.t()
  def placeholder, do: "<password>"

  @doc """
  A connection's URL template, parsed: `postgres://` or `postgresql://`,
  a user, a literal `<password>` where the password goes (never the
  password itself), a host, an optional port (5432), a database, and at
  most an `sslmode` in the query string (`disable`, `require`,
  `verify-full`; `prefer`, `allow` and `verify-ca` read as `require`).
  `{:ok, %{user, host, port, database, tls}}` (`tls`: `:off`, `:on`,
  `:verify`; none given is `:on`) or `{:error, sentence}`.
  """
  @spec check_template(term()) :: {:ok, map()} | {:error, String.t()}
  def check_template(raw) when is_binary(raw) do
    url = String.trim(raw)
    uri = URI.parse(url)

    with true <- String.length(url) <= 2000 || {:error, "A URL is 2,000 characters at most."},
         true <-
           uri.scheme in ["postgres", "postgresql"] ||
             {:error, "A connection is postgres://user:<password>@host:5432/database."},
         [user, "<password>"] <-
           String.split(uri.userinfo || "", ":", parts: 2) |> pad_userinfo() ||
             {:error, "Write the password as <password>: it is kept apart, encrypted."},
         true <-
           (user != "" and not String.contains?(url, ["\n", "\r", <<0>>])) || {:error, "A connection names its user."},
         true <- (is_binary(uri.host) and uri.host != "") || {:error, "A connection names its host."},
         database when database != "" <- String.trim_leading(uri.path || "", "/") || "",
         true <- Regex.match?(~r/^[A-Za-z0-9_.-]{1,63}$/, database) || {:error, "A connection names its database."},
         {:ok, tls} <- tls_of(uri.query) do
      {:ok,
       %{user: URI.decode(user), host: String.downcase(uri.host), port: uri.port || 5432, database: database, tls: tls}}
    else
      {:error, sentence} -> {:error, sentence}
      "" -> {:error, "A connection names its database."}
      _ -> {:error, "Write the password as <password>: it is kept apart, encrypted."}
    end
  end

  def check_template(_), do: {:error, "A connection needs its URL."}

  defp pad_userinfo([user, pass]), do: [user, pass]
  defp pad_userinfo(_), do: nil

  defp tls_of(nil), do: {:ok, :on}

  defp tls_of(query) do
    case URI.decode_query(query) do
      params when map_size(params) == 0 -> {:ok, :on}
      %{"sslmode" => mode} = params when map_size(params) == 1 -> tls_mode(String.downcase(mode))
      _ -> {:error, "A connection's URL takes sslmode alone after the ?."}
    end
  end

  defp tls_mode("disable"), do: {:ok, :off}
  defp tls_mode(m) when m in ["allow", "prefer", "require", "verify-ca"], do: {:ok, :on}
  defp tls_mode("verify-full"), do: {:ok, :verify}
  defp tls_mode(_), do: {:error, "sslmode is disable, require or verify-full."}

  @doc "A password: 1 to 1,000 characters, no line break or NUL."
  @spec check_password(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_password(raw) when is_binary(raw) do
    cond do
      raw == "" -> {:error, "A connection needs its password."}
      String.length(raw) > 1000 -> {:error, "A password is 1,000 characters at most."}
      String.contains?(raw, ["\n", "\r", <<0>>]) -> {:error, "A password is one line."}
      true -> {:ok, raw}
    end
  end

  def check_password(_), do: {:error, "A connection needs its password."}

  @doc "A connection's fields as a create gives them."
  @spec check_connection(term()) :: {:ok, map()} | {:error, String.t()}
  def check_connection(body) when is_map(body) do
    with {:ok, name} <- check_name(body["name"]) |> relabel_name(),
         {:ok, description} <- check_description(body["description"]),
         {:ok, parsed} <- check_template(body["url"]),
         {:ok, password} <- check_password(body["password"]),
         {:ok, why} <- check_why(body["why"] || "Connected.") do
      {:ok,
       Map.merge(parsed, %{
         name: name,
         description: description,
         url: String.trim(body["url"]),
         password: password,
         why: why
       })}
    end
  end

  def check_connection(_), do: {:error, "A connection is {name, description, url, password}."}

  defp relabel_name({:error, _}),
    do: {:error, "A connection's name is lowercase letters, digits and hyphens, starting with a letter, 40 at most."}

  defp relabel_name(ok), do: ok
end
