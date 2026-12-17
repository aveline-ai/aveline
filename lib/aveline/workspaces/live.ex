defmodule Aveline.Workspaces.Live do
  @moduledoc """
  Telling a person's open channels in a workspace that their role there
  changed (promoted, demoted, removed, left), at once, rather than at the
  channel's next minute: the Workshop's `tell_role_changed`, per
  workspace. Each channel of that person in that workspace asks its door
  again (`AvelineWeb.WorkspaceChannel.still_in?/1`): gone, it leaves;
  still in, it pushes `role` with the role now, so a page shows or hides
  the card buttons live; and their own channel (`AvelineWeb.MeChannel`)
  that their bell there may have changed. And telling everyone there that
  who is in it changed, or what they are called.
  """

  import Aveline.Chat.Json, only: [object: 1]

  alias Aveline.Chat.{Limiter, Scope}
  alias Aveline.Chat.Store.Broadcasts
  alias Aveline.Workspaces.Place

  @doc "The PubSub topic a person's channels in a workspace listen on."
  @spec topic(Ecto.UUID.t(), Ecto.UUID.t()) :: String.t()
  def topic(workspace_id, user_id), do: "member:" <> workspace_id <> ":" <> user_id

  @doc """
  Tell them. True when told; false (and nothing raised) when there is no
  PubSub to tell through (a release task with no running app).
  """
  @spec tell_role_changed(Ecto.UUID.t(), Ecto.UUID.t(), atom()) :: boolean()
  def tell_role_changed(workspace_id, user_id, pubsub \\ Aveline.PubSub),
    do:
      told(fn ->
        Phoenix.PubSub.broadcast(pubsub, topic(workspace_id, user_id), {:aveline_role_changed, workspace_id})
      end)

  @doc """
  Tell every open page of the workspace that agents' entries may be new
  (`agents` on the lobby: each bell asks its count again). Said when
  somebody is gone: the key of their agent went with them if they had one.
  """
  @spec tell_agents(Scope.t()) :: boolean()
  def tell_agents(scope),
    do: told(fn -> Broadcasts.announce(scope, {:lobby, object([{"thread_id", 0}, {"kind", "agents"}])}) end)

  @doc """
  Tell every open page of the workspace that who is here changed
  (`members` on the lobby): each reads it again. After
  `tell_role_changed/3` when someone was put out, so that their own
  channels have left first. True when told, as there.
  """
  @spec tell_members(Scope.t()) :: boolean()
  def tell_members(scope),
    do: told(fn -> Broadcasts.announce(scope, {:lobby, object([{"thread_id", 0}, {"kind", "members"}])}) end)

  @doc """
  Tell every open page of the workspace which of its people are online now
  and which no longer (`online` on the lobby; `Aveline.Online`). An event of
  its own and no `activity`: nothing was said, and no bell asks for it.
  """
  @spec tell_online(Ecto.UUID.t(), Aveline.Online.Rules.line()) :: boolean()
  def tell_online(workspace_id, line),
    # A topic is named by the id; there is no slug in one.
    do: told(fn -> Broadcasts.announce(Scope.of(workspace_id, ""), {:online, online_json(line)}) end)

  @doc "That line as a page is given it."
  @spec online_json(Aveline.Online.Rules.line()) :: Jason.OrderedObject.t()
  def online_json(line), do: object([{"on", line.on}, {"off", line.off}, {"whole", line.whole}])

  @doc """
  An account has another name: everyone in the workspaces it is in (its
  places) is told as by `tell_members/1`, ten times a minute at most, as
  every open page there reads again. A name past that is seen at the next
  read.
  """
  @spec tell_renamed(Ecto.UUID.t(), [Place.t()]) :: :ok
  def tell_renamed(user_id, places) do
    if Limiter.allow([{"renamed:" <> user_id <> ":minute", 10, 60}]) == :ok,
      do: Enum.each(places, &tell_members(Scope.from_place(&1)))

    :ok
  end

  @doc """
  An account's clock is in another time zone: its workspaces are told, as
  by `tell_members/1`. How often an account may change it is its door's
  (`Aveline.SignIn.set_zone/2`).
  """
  @spec tell_zone([Place.t()]) :: :ok
  def tell_zone(places), do: Enum.each(places, &tell_members(Scope.from_place(&1)))

  defp told(tell) do
    tell.() == :ok
  rescue
    _ -> false
  catch
    _, _ -> false
  end
end
