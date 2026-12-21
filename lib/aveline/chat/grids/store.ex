defmodule Aveline.Chat.Grids.Store do
  @moduledoc """
  A mock grid's layout (lifted from the Workshop's `Workshop.Grids`; the
  rules are `Aveline.Chat.Grids.Rules`): the images are the message's own
  (`files`), `grids` holds only which image stands in which cell, and what
  the grid asks (`ask`: "look", or "pick"; null is a pick, as every grid
  was before the column). Every statement is scoped to the workspace.
  """

  alias Aveline.Chat.Grids.Rules
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Repo

  @doc """
  Post a grid's message and its layout in one transaction: `post`
  (answering `{:ok, message}`), then each cell's image index turned into
  its file's id (the message's images in the order sent). `{:ok, message}`.
  """
  @spec post(Scope.t(), map(), (-> {:ok, map()} | {:error, term()})) :: {:ok, map()} | {:error, term()}
  def post(scope, grid, post) do
    Repo.transaction(fn ->
      case post.() do
        {:ok, message} ->
          # The files' ids in the order the images were sent, as the insert
          # returned them (never inferred from the ids' order).
          files = Map.fetch!(message, :sent_file_ids)

          cells =
            Enum.map(grid.cells, fn c ->
              %{variant: c.variant, page: c.page, file_id: Enum.at(files, c.image)}
            end)

          Store.run!(
            scope,
            "INSERT INTO grids (workspace_id, message_id, variants, pages, cells, ask, inserted_at) " <>
              "VALUES ($W, $1, $2, $3, $4, $5, (now() AT TIME ZONE 'UTC'))",
            [message.id, grid.variants, grid.pages, cells, Rules.ask_word(grid.ask)]
          )

          message

        {:error, e} ->
          Repo.rollback(e)
      end
    end)
  end

  @doc "The grids on these messages: `%{message_id => %{variants, pages, cells: [%{variant, page, file_id}], ask}}`."
  @spec of_messages(Scope.t(), [integer()]) :: %{integer() => map()}
  def of_messages(_scope, []), do: %{}

  def of_messages(scope, ids) do
    Store.run!(
      scope,
      "SELECT message_id, variants, pages, cells, ask FROM grids WHERE workspace_id = $W AND message_id = ANY($1)",
      [ids]
    ).rows
    |> Map.new(fn [id, variants, pages, cells, ask] ->
      {id,
       %{
         variants: variants,
         pages: pages,
         cells: Enum.map(cells, fn c -> %{variant: c["variant"], page: c["page"], file_id: c["file_id"]} end),
         ask: Rules.ask(ask)
       }}
    end)
  end
end
