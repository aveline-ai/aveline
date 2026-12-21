defmodule Aveline.Chat.Reviews.Store do
  @moduledoc """
  The rows of a person's review of a mock grid (the rules are
  `Aveline.Chat.Reviews.Rules`): `grid_reviews` (the message that carries
  it, the grid's message, the comment) and `grid_review_items` (each cell
  marked). Every statement is scoped to the workspace.

  The write names the grid's message and each cell's file only if they
  are this workspace's, and a file only if it is that message's: the
  statement says so itself, whatever the decision was made on. A message
  or a file gone by the time of the write (or deleted later: the
  migration's `ON DELETE SET NULL`) leaves the review naming none, with
  its names and notes kept as text.
  """

  alias Aveline.Chat.Reviews.Review
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Repo

  @doc """
  The message of the review `user_id` already sent from draft `draft_id`
  in this workspace, or nil (always nil for no draft id).
  """
  @spec sent(Scope.t(), String.t(), String.t() | nil) :: integer() | nil
  def sent(_scope, _user_id, nil), do: nil

  def sent(scope, user_id, draft_id) do
    case Store.run!(
           scope,
           "SELECT r.message_id FROM grid_reviews r WHERE r.workspace_id = $W AND r.user_id = $1::text::uuid AND r.draft_id = $2",
           [user_id, draft_id]
         ).rows do
      [[message_id]] -> message_id
      [] -> nil
    end
  end

  @doc """
  Post a review's message and its rows in one transaction: `post`
  (answering `{:ok, message}`), then the review (sent by `user_id`) and
  each item, in order. `{:ok, message}`, or `post`'s error with nothing
  written. A review this sender already sent from the same draft
  (`draft_id`; a retry racing the first) writes nothing either:
  `{:error, :repeat}`, and `sent/3` names the one that stands.
  """
  @spec record(Scope.t(), String.t(), Review.t(), (-> {:ok, map()} | {:error, term()})) ::
          {:ok, map()} | {:error, term()}
  def record(scope, user_id, %Review{} = review, post) do
    Repo.transaction(fn ->
      with {:ok, message} <- post.(),
           {:ok, id} <- insert(scope, user_id, review, message.id) do
        items(scope, id, review)
        message
      else
        {:error, e} -> Repo.rollback(e)
      end
    end)
  end

  # The unique key on (workspace, sender, draft) decides a race: the
  # second writer waits for the first, then inserts nothing.
  defp insert(scope, user_id, review, message_id) do
    case Store.run!(
           scope,
           "INSERT INTO grid_reviews (workspace_id, message_id, grid_message_id, comment, user_id, draft_id, inserted_at) " <>
             "VALUES ($W, $1, (SELECT g.message_id FROM grids g WHERE g.workspace_id = $W AND g.message_id = $2), " <>
             "$3, $4::text::uuid, $5, (now() AT TIME ZONE 'UTC')) " <>
             "ON CONFLICT (workspace_id, user_id, draft_id) DO NOTHING RETURNING id",
           [message_id, review.grid_message_id, review.comment, user_id, review.draft_id]
         ).rows do
      [[id]] -> {:ok, id}
      [] -> {:error, :repeat}
    end
  end

  defp items(scope, id, review) do
    review.items
    |> Enum.with_index()
    |> Enum.each(fn {item, position} ->
      Store.run!(
        scope,
        "INSERT INTO grid_review_items (workspace_id, review_id, position, variant, page, variant_name, " <>
          "page_name, file_id, picked, note) VALUES ($W, $1, $2, $3, $4, $5, $6, " <>
          "(SELECT f.id FROM files f WHERE f.workspace_id = $W AND f.id = $7 AND f.message_id = $10), $8, $9)",
        [
          id,
          position,
          item.variant,
          item.page,
          item.variant_name,
          item.page_name,
          item.file_id,
          item.picked,
          item.note,
          review.grid_message_id
        ]
      )
    end)
  end

  @doc """
  The reviews these messages carry: `%{message_id => %{grid_message_id,
  comment, ask, items: [%{variant, page, variant_name, page_name, file_id,
  picked, note, image}]}}`. `grid_message_id` and an item's `file_id` are
  nil once what they named is gone (`ask`, the grid's, is then `:pick`); `image` is the file's facts (`%{id,
  content_type, size, width, height, url}`, no bytes), nil with it.
  """
  @spec of_messages(Scope.t(), [integer()]) :: %{integer() => map()}
  def of_messages(_scope, []), do: %{}

  def of_messages(scope, ids) do
    base = Scope.api_base(scope) <> "/files/"

    rows =
      Store.run!(
        scope,
        "SELECT r.message_id, r.grid_message_id, r.comment, g.ask, i.variant, i.page, i.variant_name, i.page_name, " <>
          "i.file_id, i.picked, i.note, f.content_type, f.size, f.width, f.height " <>
          "FROM grid_reviews r " <>
          "LEFT JOIN grids g ON g.workspace_id = r.workspace_id AND g.message_id = r.grid_message_id " <>
          "LEFT JOIN grid_review_items i ON i.workspace_id = r.workspace_id AND i.review_id = r.id " <>
          "LEFT JOIN files f ON f.workspace_id = i.workspace_id AND f.id = i.file_id " <>
          "WHERE r.workspace_id = $W AND r.message_id = ANY($1) ORDER BY r.message_id, i.position",
        [ids]
      ).rows

    rows
    |> Enum.group_by(&hd/1)
    |> Map.new(fn {message_id, [[_, grid_message_id, comment, ask | _] | _] = group} ->
      {message_id,
       %{
         grid_message_id: grid_message_id,
         comment: comment,
         ask: Aveline.Chat.Grids.Rules.ask(ask),
         items: Enum.flat_map(group, &item(&1, base))
       }}
    end)
  end

  # A review with no item joins to one row of nulls.
  defp item([_, _, _, _, nil | _], _base), do: []

  defp item(
         [_, _, _, _, variant, page, variant_name, page_name, file_id, picked, note, type, size, width, height],
         base
       ) do
    image =
      file_id &&
        %{id: file_id, content_type: type, size: size, width: width, height: height, url: base <> to_string(file_id)}

    [
      %{
        variant: variant,
        page: page,
        variant_name: variant_name,
        page_name: page_name,
        file_id: file_id,
        picked: picked,
        note: note,
        image: image
      }
    ]
  end
end
