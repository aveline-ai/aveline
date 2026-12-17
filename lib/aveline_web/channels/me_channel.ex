defmodule AvelineWeb.MeChannel do
  @moduledoc """
  An account's own channel (docs/api.md, "Live"), topic `me`: whose it is
  is the socket's session and nothing the page says, so there is no one
  else's to ask for. It listens to the lobby of every workspace its reader
  is in and says one thing: `look` `{workspaces: [slug]}`, where their bell
  may have changed; never what was said, by whom or where, since the page
  is in another workspace. The page asks `GET /papi/me/news?workspace=`.

  Nothing is looked up as a line is said: who hears it is who listens
  (`Aveline.Chat.Bell.Nudges` decides, pure), so with nobody connected it
  costs nothing. Lines are gathered, and before each hint the session and
  the memberships are asked again: a signed-out reader's channel ends, a
  workspace they are no longer in is named once more, for its badge to go,
  and never again. The same each minute, which
  is when a workspace joined since is listened to.

  One thing is sent up it: `here`, that the page is looked at, or when it
  last was. While the channel lives that page counts for its account being
  online (`Aveline.Online`); said again each minute, should that process
  have fallen.

  Nothing is ever broadcast on the topic `me` itself: every account's
  channel has it.
  """
  use Phoenix.Channel

  alias Aveline.Chat.Bell.Nudges
  alias Aveline.Chat.{Scope, Store.Broadcasts}
  alias Aveline.Online
  alias Aveline.Online.Rules
  alias Aveline.Workspaces.Live
  alias Phoenix.Socket.Broadcast

  @recheck_ms 60_000

  @impl true
  def join("me", _params, socket) do
    case AvelineWeb.UserSocket.reader_now(socket) do
      nil ->
        {:error, %{reason: "unmatched topic"}}

      reader ->
        Process.send_after(self(), :recheck, @recheck_ms)
        {:ok, socket |> assign(reader: reader, gathered: Nudges.start(), scopes: %{}, seen: nil) |> listen()}
    end
  end

  @impl true
  def handle_in("here", payload, socket) do
    case Rules.parse(payload) do
      {:ok, said} ->
        socket = assign(socket, :seen, Rules.heard(socket.assigns.seen, said, Online.now()))
        Online.here(socket.assigns.reader, socket.assigns.seen)
        {:noreply, socket}

      :error ->
        {:noreply, socket}
    end
  end

  def handle_in(_event, _payload, socket), do: {:noreply, socket}

  @impl true
  def handle_info(%Broadcast{topic: "w:" <> rest, event: "activity", payload: line}, socket) do
    with [id, "lobby"] <- String.split(rest, ":"),
         true <- Nudges.rings?(line, socket.assigns.reader) do
      {:noreply, heard(socket, id)}
    else
      _ -> {:noreply, socket}
    end
  end

  def handle_info({:aveline_reader, id, event, _payload}, socket),
    do: {:noreply, if(Nudges.own_rings?(event), do: heard(socket, id), else: socket)}

  # Their role changed somewhere: what their bell counts there did too.
  def handle_info({:aveline_role_changed, id}, socket), do: {:noreply, heard(socket, id)}

  def handle_info(:gathered, socket) do
    case Nudges.due(socket.assigns.gathered) do
      {:rest, gathered} ->
        {:noreply, assign(socket, :gathered, gathered)}

      {{:say, ids}, gathered} ->
        still(socket, fn socket, dropped ->
          look(socket, dropped ++ for(id <- ids, scope = socket.assigns.scopes[id], do: scope.slug))
          Process.send_after(self(), :gathered, Nudges.gather_ms())
          assign(socket, :gathered, gathered)
        end)
    end
  end

  def handle_info(:recheck, socket) do
    still(socket, fn socket, dropped ->
      look(socket, dropped)
      if socket.assigns.seen, do: Online.here(socket.assigns.reader, socket.assigns.seen)
      Process.send_after(self(), :recheck, @recheck_ms)
      socket
    end)
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  defp heard(socket, id) do
    {effect, gathered} = Nudges.hear(socket.assigns.gathered, id)
    if effect == :wait, do: Process.send_after(self(), :gathered, :rand.uniform(Nudges.first_ms()))
    assign(socket, :gathered, gathered)
  end

  defp look(_socket, []), do: :ok
  defp look(socket, slugs), do: push(socket, "look", %{"workspaces" => Enum.sort(slugs)})

  # While the session lives, with the workspaces as they are now, and the
  # slugs of those it was in until now: named this once, so the page drops
  # their number (the reader knew the slug; nothing is said of it after).
  defp still(socket, then) do
    if AvelineWeb.UserSocket.reader_now(socket) == socket.assigns.reader,
      do: socket |> listen() |> then(&{:noreply, then.(&1, dropped(socket, &1))}),
      else: {:stop, :normal, socket}
  end

  defp dropped(before, now),
    do: for({id, scope} <- before.assigns.scopes, not is_map_key(now.assigns.scopes, id), do: scope.slug)

  defp listen(%{assigns: %{reader: reader, scopes: before}} = socket) do
    now = Map.new(Aveline.Workspaces.places_of(reader), &{&1.id, Scope.from_place(&1)})
    for {id, scope} <- before, not is_map_key(now, id), topic <- topics(scope, reader), do: unsubscribe(topic)
    for {id, scope} <- now, not is_map_key(before, id), topic <- topics(scope, reader), do: subscribe(topic)
    assign(socket, :scopes, now)
  end

  defp topics(scope, reader),
    do: [
      Broadcasts.lobby_topic(scope),
      Broadcasts.reader_topic(scope, reader),
      Live.topic(scope.workspace_id, reader)
    ]

  defp subscribe(topic), do: Phoenix.PubSub.subscribe(Aveline.PubSub, topic)
  defp unsubscribe(topic), do: Phoenix.PubSub.unsubscribe(Aveline.PubSub, topic)
end
