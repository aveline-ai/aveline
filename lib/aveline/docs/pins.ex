defmodule Aveline.Docs.Pins do
  @moduledoc """
  A person's own pinned docs and views: the rows of `doc_pins` and
  `view_pins` (docs/api.md, "Pins of docs and views"), as
  `Aveline.Chat.Store.Threads` keeps their pinned threads. Whether a press
  changes anything is `Aveline.Docs.PinRules`'.

  Both are read in the order they were pinned, the first first, so a
  pinned doc that is edited keeps its place and a new pin moves none of
  the others. A deleted doc's pin stays, but is not read: it neither shows
  nor counts until the doc is brought back.
  """

  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Docs.{PinRules, Version}
  alias Aveline.Docs.Store, as: Docs
  alias Aveline.Repo

  @type full :: {:error, {:conflict, {:pins_full, PinRules.thing()}}}

  # The clock's own time, not the transaction's: the order of the presses.
  @now "(clock_timestamp() AT TIME ZONE 'UTC')"

  @doc "The docs the person pinned, as they are now."
  @spec docs(Scope.t(), String.t()) :: [Version.t()]
  def docs(scope, user_id), do: Docs.pinned(scope, user_id)

  @doc "Whether the person pinned the doc whose first version is `base_id`."
  @spec doc?(Scope.t(), String.t(), integer()) :: boolean()
  def doc?(scope, user_id, base_id) do
    Store.run!(
      scope,
      "SELECT 1 FROM doc_pins p JOIN docs d ON d.workspace_id = p.workspace_id AND d.base_id = p.doc_base_id " <>
        "AND NOT d.superseded AND d.deleted_at IS NULL " <>
        "WHERE p.workspace_id = $W AND p.user_id = $1::text::uuid AND p.doc_base_id = $2",
      [user_id, base_id]
    ).num_rows > 0
  end

  @doc "The slugs of the views the person pinned."
  @spec views(Scope.t(), String.t()) :: [String.t()]
  def views(scope, user_id) do
    Store.run!(
      scope,
      "SELECT v.slug FROM view_pins p JOIN doc_views v ON v.workspace_id = p.workspace_id AND v.id = p.view_id " <>
        "WHERE p.workspace_id = $W AND p.user_id = $1::text::uuid ORDER BY p.pinned_at, p.view_id",
      [user_id]
    ).rows
    |> List.flatten()
  end

  @doc "The doc (by its first version's id) pinned for the person, or not."
  @spec set_doc(Scope.t(), String.t(), integer(), boolean()) :: :ok | full()
  def set_doc(scope, user_id, base_id, pin?) do
    set(scope, user_id, :docs, pin?, %{
      count:
        {"SELECT count(*) FROM doc_pins p JOIN docs d ON d.workspace_id = p.workspace_id " <>
           "AND d.base_id = p.doc_base_id AND NOT d.superseded AND d.deleted_at IS NULL " <>
           "WHERE p.workspace_id = $W AND p.user_id = $1::text::uuid", [user_id]},
      pinned: {
        "SELECT count(*) FROM doc_pins WHERE workspace_id = $W AND user_id = $1::text::uuid AND doc_base_id = $2",
        [user_id, base_id]
      },
      pin: {
        "INSERT INTO doc_pins (workspace_id, user_id, doc_base_id, pinned_at) VALUES ($W, $1::text::uuid, $2, #{@now})",
        [user_id, base_id]
      },
      unpin: {
        "DELETE FROM doc_pins WHERE workspace_id = $W AND user_id = $1::text::uuid AND doc_base_id = $2",
        [user_id, base_id]
      }
    })
  end

  @doc "The view pinned for the person, or not; `:not_found` when it is gone by now."
  @spec set_view(Scope.t(), String.t(), String.t(), boolean()) :: :ok | {:error, :not_found} | full()
  def set_view(scope, user_id, slug, pin?) do
    view = "(SELECT v.id FROM doc_views v WHERE v.workspace_id = $W AND v.slug = $2)"

    set(scope, user_id, :views, pin?, %{
      count: {"SELECT count(*) FROM view_pins WHERE workspace_id = $W AND user_id = $1::text::uuid", [user_id]},
      pinned: {
        "SELECT count(*) FROM view_pins WHERE workspace_id = $W AND user_id = $1::text::uuid AND view_id = #{view}",
        [user_id, slug]
      },
      pin: {
        "INSERT INTO view_pins (workspace_id, user_id, view_id, pinned_at) SELECT $W, $1::text::uuid, v.id, #{@now} " <>
          "FROM doc_views v WHERE v.workspace_id = $W AND v.slug = $2",
        [user_id, slug]
      },
      unpin: {
        "DELETE FROM view_pins WHERE workspace_id = $W AND user_id = $1::text::uuid AND view_id = #{view}",
        [user_id, slug]
      }
    })
  end

  # One press at a time for a person, so two tabs never pass the most
  # there can be: what is so, what to do about it (`PinRules`), done.
  defp set(scope, user_id, thing, pin?, sql) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_doc_pins, scope.workspace_id, user_id})])

      facts = %{count: one(scope, sql.count), pinned: one(scope, sql.pinned) > 0}

      with {:ok, act} <- PinRules.decide(thing, pin?, facts),
           :ok <- act(scope, act, sql) do
        :ok
      else
        {:error, reason} -> Repo.rollback(reason)
      end
    end)
    |> case do
      {:ok, :ok} -> :ok
      {:error, reason} -> {:error, reason}
    end
  end

  defp act(_scope, :nothing, _sql), do: :ok
  defp act(scope, :pin, %{pin: {sql, params}}), do: pinned(Store.run!(scope, sql, params))

  defp act(scope, :unpin, %{unpin: {sql, params}}) do
    Store.run!(scope, sql, params)
    :ok
  end

  # Nothing pinned: the view was deleted between the look and the press.
  defp pinned(%{num_rows: 1}), do: :ok
  defp pinned(%{num_rows: 0}), do: {:error, :not_found}

  defp one(scope, {sql, params}) do
    [[n]] = Store.run!(scope, sql, params).rows
    n
  end
end
