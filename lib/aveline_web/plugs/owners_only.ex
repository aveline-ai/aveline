defmodule AvelineWeb.Plugs.OwnersOnly do
  @moduledoc """
  An owner's door that takes an upload, shut to a member before anything
  is spent on them (after the workspace door and forgery protection,
  before `AvelineWeb.Plugs.ChatUploads` and `AvelineWeb.Plugs.ChatBody`):
  on a route that carries `private: %{owners_only: true}`, a member gets
  the unknown answer (`AvelineWeb.Unknown.json/1`) with no upload counted
  against their minute, no upload slot taken and no byte of their body
  read, however many times they ask and whatever the body says it is.
  Every other route passes untouched.

  This is the door's first look, not the decision: the controller's door
  asks the rule again, and the store once more at the write.
  """

  @behaviour Plug

  alias AvelineWeb.Chat.Conn

  @impl true
  def init(opts), do: opts

  @impl true
  def call(%Plug.Conn{private: %{owners_only: true}} = conn, _opts) do
    case Conn.member(conn).role do
      :owner -> conn
      :member -> AvelineWeb.Unknown.json(conn)
    end
  end

  def call(conn, _opts), do: conn
end
