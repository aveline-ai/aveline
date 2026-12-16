defmodule AvelineWeb.SpaController do
  @moduledoc """
  Serves the Elm shell (`AvelineWeb.Shell`). The app owns every URL; the
  server says only what the head needs and who is reading.

      /             home: your workspaces, or signing in; a redirect to the
                    reader's default workspace when they have one
      /new          a new workspace
      /w/<slug>     a workspace (behind the door: `Plugs.WorkspaceDoor`)
      /invite/<t>   an invite link (behind the door: `Plugs.InviteDoor`)
      anything else the unknown page: the same shell, 404, noindex
  """
  use AvelineWeb, :controller

  alias AvelineWeb.{Shell, Title, Who}

  @spec home(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def home(conn, _params) do
    # A fresh load of `/` by someone with a default workspace they still
    # hold a role in opens it (a redirect, so no list is ever painted).
    # Inside the app, going home is no page load: the list shows.
    case Aveline.Workspaces.Rules.arrival(Aveline.Workspaces.places(conn.assigns[:reader])) do
      {:open, slug} ->
        conn
        |> put_resp_header("cache-control", "private, no-store")
        |> redirect(to: "/w/" <> slug)

      :list ->
        render_shell(conn, 200, %{title: Title.home()})
    end
  end

  @spec new_workspace(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def new_workspace(conn, _params), do: render_shell(conn, 200, %{title: Title.new_workspace()})

  @doc """
  A valid invite link's page (`/invite/<token>`, behind the invite door):
  the workspace's name (and the reader's role there) in `<meta
  name="invite">`; the page joins with a POST, never this GET.
  """
  @spec invite(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def invite(conn, _params) do
    reader = conn.assigns[:reader]
    info = Aveline.Workspaces.MemberDoors.invite_info(conn.assigns.invite, reader && reader.user_id)
    render_shell(conn, 200, %{title: Title.join(info.workspace.name), no_index: true, invite: info})
  end

  @spec workspace(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def workspace(conn, params) do
    # Only a member is here (the door), so the name is theirs to read.
    title = Title.workspace(conn.assigns.place.name, Map.get(params, "rest", []))
    render_shell(conn, 200, %{title: title, no_index: true})
  end

  @doc """
  The unknown page. No CSRF token rides on it (the app asks /papi/me for
  one before any write), so every unknown answer to one reader is the same
  bytes (`AvelineWeb.Unknown`).
  """
  @spec not_found(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def not_found(conn, _params),
    do: render_shell(conn, 404, %{title: Title.not_found(), no_index: true, csrf: false})

  @doc false
  # The page a mailed link opens renders through here too (LoginController).
  @spec render_shell(Plug.Conn.t(), 100..599, map()) :: Plug.Conn.t()
  def render_shell(conn, status, opts) do
    conn = fetch_cookies(conn)
    reader = conn.assigns[:reader]

    html =
      Shell.render(%{
        title: opts.title,
        me:
          Who.shell(
            reader,
            Aveline.Workspaces.places(reader),
            reader && Aveline.Photos.version(reader.user_id),
            Aveline.Settings.signup_mode()
          ),
        csrf: if(Map.get(opts, :csrf, true), do: get_csrf_token()),
        login: Map.get(opts, :login),
        invite: Map.get(opts, :invite),
        no_index: Map.get(opts, :no_index, false),
        css: AvelineWeb.Endpoint.static_path("/assets/css/app.css"),
        js: AvelineWeb.Endpoint.static_path("/assets/js/app.js")
      })

    conn
    |> put_resp_header("cache-control", "private, no-store")
    |> put_resp_content_type("text/html")
    |> send_resp(status, html)
  end
end
