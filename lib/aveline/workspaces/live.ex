defmodule Aveline.Workspaces.Live do
  @moduledoc """
  Telling a person's open channels in a workspace that their role there
  changed (promoted, demoted, removed, left), at once, rather than at the
  channel's next minute: the Workshop's `tell_role_changed`, per
  workspace. Each channel of that person in that workspace asks its door
  again (`AvelineWeb.WorkspaceChannel.still_in?/1`): gone, it leaves;
  still in, it pushes `role` with the role now, so a page shows or hides
  the card buttons live.
  """

  @doc "The PubSub topic a person's channels in a workspace listen on."
  @spec topic(Ecto.UUID.t(), Ecto.UUID.t()) :: String.t()
  def topic(workspace_id, user_id), do: "member:" <> workspace_id <> ":" <> user_id

  @doc """
  Tell them. True when told; false (and nothing raised) when there is no
  PubSub to tell through (a release task with no running app).
  """
  @spec tell_role_changed(Ecto.UUID.t(), Ecto.UUID.t(), atom()) :: boolean()
  def tell_role_changed(workspace_id, user_id, pubsub \\ Aveline.PubSub) do
    Phoenix.PubSub.broadcast(pubsub, topic(workspace_id, user_id), {:aveline_role_changed, workspace_id}) == :ok
  rescue
    _ -> false
  catch
    _, _ -> false
  end
end
