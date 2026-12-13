defmodule Aveline.Queries.Commands do
  @moduledoc """
  Pure: data in, data out. The parse and decide steps of the saved
  queries' doors, as typed commands (docs/api.md, "Queries"): a door's
  body becomes a command struct here or a refusal (`Aveline.Queries.Refusal`),
  and no map with string keys goes past the parse. The door
  (`Aveline.Queries`) loads what a decision reads and writes what it
  decides.

  The worked example (AGENTS.md, "Architecture"), `POST queries`:

      parse_create(body)           -> %CreateQuery{} | refusal      pure
      connection id by its name    -> integer() | nil               load (IO)
      decide_create(cmd, id)       -> %NewQuery{} | refusal          pure
      Store.create(...)            -> query | :taken | over cap      write (one transaction)
      the query as JSON            -> the answer                     render (pure)
  """

  alias Aveline.Queries.Rules

  defmodule CreateQuery do
    @moduledoc "A `POST queries` body, checked: every field present and in shape."
    @enforce_keys [:name, :description, :connection, :sql, :why]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            name: String.t(),
            description: String.t(),
            connection: String.t() | nil,
            sql: String.t(),
            why: String.t()
          }
  end

  defmodule NewQuery do
    @moduledoc "What a create writes: version 1 of a query on a connection of the workspace."
    @enforce_keys [:name, :description, :connection_id, :sql, :why]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            name: String.t(),
            description: String.t(),
            connection_id: integer(),
            sql: String.t(),
            why: String.t()
          }
  end

  @doc """
  Parse a `POST queries` body (an object). Fields are checked in the
  order the door always answered them: name, description, the
  connection's name, SQL, why. A connection named in no valid shape is
  `{:invalid, :connection, :unknown}` here; one in shape is looked up.
  """
  @spec parse_create(map()) :: {:ok, CreateQuery.t()} | {:error, Rules.refusal()}
  def parse_create(%{} = body) do
    with {:ok, name} <- Rules.check_name(body["name"]),
         {:ok, description} <- Rules.check_description(body["description"]),
         {:ok, connection} <- connection_name(body["connection"]),
         {:ok, sql} <- Rules.check_sql(body["sql"]),
         {:ok, why} <- Rules.check_why(body["why"]) do
      {:ok, %CreateQuery{name: name, description: description, connection: connection, sql: sql, why: why}}
    end
  end

  defp connection_name(raw) do
    if Rules.name?(raw), do: {:ok, raw}, else: {:error, {:invalid, :connection, :unknown}}
  end

  @doc "Decide a create from the command and the connection's id the load found (nil: none of that name)."
  @spec decide_create(CreateQuery.t(), integer() | nil) :: {:ok, NewQuery.t()} | {:error, Rules.refusal()}
  def decide_create(%CreateQuery{}, nil), do: {:error, {:invalid, :connection, :unknown}}

  def decide_create(%CreateQuery{} = c, connection_id) when is_integer(connection_id),
    do: {:ok, %NewQuery{name: c.name, description: c.description, connection_id: connection_id, sql: c.sql, why: c.why}}

  # A connection's edit (`POST connections/:name`):
  #
  #     parse_edit_connection(body)          -> %EditConnection{} | refusal    pure
  #     the connection by its name           -> %{url, description} | nil      load (IO)
  #     decide_edit_connection(cmd, current) -> %ConnectionEdit{} | refusal    pure
  #     Connections.update(...)              -> connection                      write
  #
  # A saved password goes only to the address it was entered for: an edit
  # that changes where or as whom the connection dials (host, port,
  # database, user) or weakens its TLS needs the password again in the
  # same request (`{:invalid, :password, :readdress}` without it).

  @typedoc "Where and as whom a connection dials (`Rules.check_template/1`)."
  @type address :: %{
          user: String.t(),
          host: String.t(),
          port: pos_integer(),
          database: String.t(),
          tls: :off | :on | :verify
        }

  defmodule EditConnection do
    @moduledoc """
    A `POST connections/:name` body, checked. `nil` is a field the body
    left out (kept as it is); `url` is the trimmed template and its parts.
    """
    @enforce_keys [:description, :url, :password, :why]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            description: String.t() | nil,
            url: {String.t(), Aveline.Queries.Commands.address()} | nil,
            password: String.t() | nil,
            why: String.t()
          }
  end

  defmodule ConnectionEdit do
    @moduledoc "What an edit writes: the row's editable fields, and a new password or nil (the stored one kept)."
    @enforce_keys [:description, :url, :host, :port, :database, :password, :why]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            description: String.t(),
            url: String.t(),
            host: String.t(),
            port: pos_integer(),
            database: String.t(),
            password: String.t() | nil,
            why: String.t()
          }
  end

  @doc """
  Parse a `POST connections/:name` body (an object): `description?`,
  `url?`, `password?`, `why?`. A field left out is kept; a password left
  out or empty is not given.
  """
  @spec parse_edit_connection(map()) :: {:ok, EditConnection.t()} | {:error, Rules.refusal()}
  def parse_edit_connection(%{} = body) do
    with {:ok, description} <- given(body, "description", &Rules.check_description/1),
         {:ok, url} <- given(body, "url", &template/1),
         {:ok, password} <- password(body["password"]),
         {:ok, why} <- Rules.check_why(body["why"] || "Changed.") do
      {:ok, %EditConnection{description: description, url: url, password: password, why: why}}
    end
  end

  defp given(body, key, check) do
    case Map.fetch(body, key) do
      :error -> {:ok, nil}
      {:ok, raw} -> check.(raw)
    end
  end

  defp template(raw) do
    with {:ok, address} <- Rules.check_template(raw), do: {:ok, {String.trim(raw), address}}
  end

  defp password(raw) when raw in [nil, ""], do: {:ok, nil}
  defp password(raw), do: Rules.check_password(raw)

  @doc """
  Decide an edit from the command and the connection as it is
  (`%{url, description}`). An edit that readdresses the connection
  (`readdressed?/2`) without a password is `{:invalid, :password,
  :readdress}`; a rename of nothing else, or a stronger TLS, keeps the
  stored password.
  """
  @spec decide_edit_connection(EditConnection.t(), %{url: String.t(), description: String.t()}) ::
          {:ok, ConnectionEdit.t()} | {:error, Rules.refusal()}
  def decide_edit_connection(%EditConnection{} = cmd, %{url: old_url, description: old_description}) do
    old = Rules.check_template(old_url)

    with {:ok, {url, new}} <- new_address(cmd.url, old_url, old),
         :ok <- password_for(cmd.password, readdressed?(old, new)) do
      {:ok,
       %ConnectionEdit{
         description: cmd.description || old_description,
         url: url,
         host: new.host,
         port: new.port,
         database: new.database,
         password: cmd.password,
         why: cmd.why
       }}
    end
  end

  defp new_address(nil, old_url, {:ok, old}), do: {:ok, {old_url, old}}
  defp new_address(nil, _old_url, {:error, _} = refused), do: refused
  defp new_address({url, address}, _old_url, _old), do: {:ok, {url, address}}

  defp password_for(nil, true), do: {:error, {:invalid, :password, :readdress}}
  defp password_for(nil, false), do: :ok
  defp password_for(password, _readdressed) when is_binary(password), do: :ok

  @doc """
  Whether a connection now dials elsewhere, or as someone else, than the
  address its password was entered for: another user, host, port or
  database, or a weaker TLS (`:verify` > `:on` > `:off`). A stored
  template that no longer parses counts as readdressed.
  """
  @spec readdressed?({:ok, address()} | {:error, term()}, address()) :: boolean()
  def readdressed?({:error, _}, _new), do: true

  def readdressed?({:ok, old}, new) do
    {old.user, old.host, old.port, old.database} != {new.user, new.host, new.port, new.database} or
      tls_rank(new.tls) < tls_rank(old.tls)
  end

  defp tls_rank(:off), do: 0
  defp tls_rank(:on), do: 1
  defp tls_rank(:verify), do: 2
end
