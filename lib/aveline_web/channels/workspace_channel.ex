defmodule AvelineWeb.WorkspaceChannel do
  @moduledoc """
  A workspace live (lifted from the Workshop's `Workshop.Channel`;
  docs/api.md, "Live"): `w:<workspace id>:t:<thread id>` pushes a
  thread's new messages (`message`), its cards' answers and withdrawals
  (`card`), the agent's status (`status`), a rename (`thread`), reactions
  and typing; `w:<workspace id>:lobby` pushes `activity`, one line per
  message anywhere in the workspace (and per archive, status, withdrawal
  and release), and to the reader's own lobby channels `read`, `pinned`, `doc_pinned`
  and `note` (`reader:<workspace id>:<user id>` on the PubSub). Every
  broadcast names its workspace, so one workspace never reaches
  another's page.

  Joining asks: a live session (`AvelineWeb.UserSocket.reader_now/1`), a
  membership in that workspace, and for a thread, a thread of that
  workspace. Anybody else is answered what a topic with no channel is
  answered (`unmatched topic`). The same is asked again every minute and
  before every push, and the channel leaves when it no longer holds; and at once when the
  reader's role in the workspace changes (`Aveline.Workspaces.Live`): a
  removed member's channels leave, a promoted or demoted one hears `role`.
  As it comes a lobby is given who is online (`Aveline.Online`), and told as that changes.
  The one thing sent up is `typing` on a thread's topic.

  What a topic names and when typing is relayed or pushed are decided by
  `Aveline.Chat.LiveRules` (pure); this module is the process plumbing.
  """
  use Phoenix.Channel

  alias Aveline.Chat.{Limiter, LiveRules, Scope, Store}
  alias Aveline.Workspaces.Live

  @recheck_ms 60_000

  @doc "Typing relays one account may send a minute, over all its sockets."
  @spec typing_per_minute() :: pos_integer()
  def typing_per_minute, do: 40

  intercept ["message", "card", "status", "thread", "record", "activity", "reactions", "typing", "online"]

  @impl true
  def join("w:" <> rest, _params, socket) do
    with {:ok, workspace_id, topic} <- parse_topic(rest),
         reader when is_binary(reader) <- AvelineWeb.UserSocket.reader_now(socket),
         {:ok, scope} <- allowed(workspace_id, reader, topic) do
      if topic == :lobby do
        Phoenix.PubSub.subscribe(Aveline.PubSub, Store.Broadcasts.reader_topic(scope, reader))
        # Once it is listening, so no line falls between the two.
        send(self(), :online)
      end

      # A change of this person's role here reaches every channel of theirs
      # at once (`Aveline.Workspaces.Live.tell_role_changed/3`).
      Phoenix.PubSub.subscribe(Aveline.PubSub, Aveline.Workspaces.Live.topic(scope.workspace_id, reader))

      Process.send_after(self(), :recheck, @recheck_ms)

      {:ok,
       socket
       |> assign(:chat_scope, scope)
       |> assign(:chat_topic, topic)
       |> assign(:chat_reader, reader)}
    else
      _ -> {:error, %{reason: "unmatched topic"}}
    end
  end

  @doc "A topic's parts (`Aveline.Chat.LiveRules.parse_topic/1`)."
  @spec parse_topic(String.t()) :: {:ok, Ecto.UUID.t(), LiveRules.topic()} | :error
  def parse_topic(rest), do: LiveRules.parse_topic(rest)

  # A member of the workspace, and for a thread, one of its threads.
  defp allowed(workspace_id, reader, topic) do
    case Aveline.Workspaces.Store.place_by_id(workspace_id, reader) do
      {:found, place} ->
        scope = Scope.from_place(place)

        case topic do
          :lobby -> {:ok, scope}
          {:thread, id} -> if Store.Threads.thread(scope, id), do: {:ok, scope}, else: :error
        end

      :none ->
        :error
    end
  end

  @impl true
  def handle_in("typing", _payload, socket) do
    now = System.monotonic_time(:millisecond)

    cond do
      LiveRules.typing(socket.assigns[:chat_topic], socket.assigns[:chat_typing_at], now) == :quiet ->
        {:noreply, socket}

      not still_in?(socket) ->
        {:stop, :normal, socket}

      true ->
        reader = socket.assigns.chat_reader
        bucket = {"chat_typing:" <> reader <> ":minute", typing_per_minute(), 60}

        case Limiter.allow([bucket]) do
          :ok ->
            socket = named(socket)
            broadcast_from(socket, "typing", typing(socket, true))
            {:noreply, assign(socket, :chat_typing_at, now)}

          _ ->
            {:noreply, socket}
        end
    end
  end

  def handle_in(_event, _payload, socket), do: {:noreply, socket}

  @impl true
  def handle_out("typing", payload, socket) do
    cond do
      not still_in?(socket) -> {:stop, :normal, socket}
      LiveRules.own_typing?(payload, socket.assigns[:chat_reader]) -> {:noreply, socket}
      true -> pushed(socket, "typing", payload)
    end
  end

  def handle_out(event, payload, socket) do
    if still_in?(socket), do: pushed(socket, event, payload), else: {:stop, :normal, socket}
  end

  @impl true
  def handle_info(:recheck, socket) do
    if still_in?(socket) do
      Process.send_after(self(), :recheck, @recheck_ms)
      {:noreply, socket}
    else
      {:stop, :normal, socket}
    end
  end

  # Who is online, as the page comes; what changes after is a line of the
  # lobby's too (`Aveline.Online`). Its join asked who they are this moment.
  def handle_info(:online, socket) do
    line = Aveline.Online.line(socket.assigns.chat_scope)
    pushed(socket, "online", line |> Live.online_json() |> Aveline.Chat.Json.plain())
  end

  def handle_info({:aveline_reader, _workspace_id, event, payload}, socket) do
    if still_in?(socket), do: pushed(socket, event, payload), else: {:stop, :normal, socket}
  end

  # Their role here changed: removed (or left), the channel leaves at once;
  # still in, the page is told the role now (`role`), so the card buttons
  # appear or go without a reload.
  def handle_info({:aveline_role_changed, _workspace_id}, socket) do
    if still_in?(socket) do
      role = Store.role(socket.assigns.chat_scope, socket.assigns.chat_reader)
      pushed(socket, "role", %{"role" => role})
    else
      {:stop, :normal, socket}
    end
  end

  def handle_info(_other, socket), do: {:noreply, socket}

  @impl true
  def terminate(_reason, socket) do
    if LiveRules.still_typing?(socket.assigns[:chat_typing_at], System.monotonic_time(:millisecond)) do
      Phoenix.Channel.Server.broadcast_from(Aveline.PubSub, self(), socket.topic, "typing", typing(socket, false))
    end

    :ok
  end

  defp pushed(socket, event, payload) do
    push(socket, event, payload)
    {:noreply, socket}
  end

  defp named(socket) do
    if socket.assigns[:chat_name],
      do: socket,
      else: assign(socket, :chat_name, Store.name(socket.assigns.chat_reader) || "Someone")
  end

  defp typing(socket, on?), do: LiveRules.typing_payload(socket.assigns.chat_reader, socket.assigns[:chat_name], on?)

  @doc "Whether the socket's reader is still a member of the channel's workspace (and its thread is still there)."
  @spec still_in?(Phoenix.Socket.t()) :: boolean()
  def still_in?(socket) do
    reader = AvelineWeb.UserSocket.reader_now(socket)

    reader != nil and reader == socket.assigns[:chat_reader] and
      match?({:ok, _}, allowed(socket.assigns.chat_scope.workspace_id, reader, socket.assigns.chat_topic))
  end
end
