defmodule Aveline.Online.Store do
  @moduledoc "Who is in which workspace, for telling who is online (`Aveline.Online`). Reads only: nothing of it is kept."

  alias Aveline.Repo

  @doc "The accounts in a workspace."
  @spec people(Ecto.UUID.t()) :: [Ecto.UUID.t()]
  def people(workspace_id) do
    %{rows: rows} =
      Repo.query!("SELECT user_id::text FROM memberships WHERE workspace_id = $1::text::uuid", [workspace_id])

    List.flatten(rows)
  end

  @doc "Where each of these accounts is: `{workspace, account}`, of workspaces not deleted."
  @spec places([Ecto.UUID.t()]) :: [{Ecto.UUID.t(), Ecto.UUID.t()}]
  def places([]), do: []

  def places(accounts) do
    %{rows: rows} =
      Repo.query!(
        "SELECT ms.workspace_id::text, ms.user_id::text FROM memberships ms " <>
          "JOIN workspaces w ON w.id = ms.workspace_id AND w.deleted_at IS NULL " <>
          "WHERE ms.user_id = ANY($1::text[]::uuid[])",
        [accounts]
      )

    Enum.map(rows, &List.to_tuple/1)
  end
end
