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
end
