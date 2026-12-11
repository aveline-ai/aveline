defmodule AvelineWeb.ChatCase do
  @moduledoc """
  Tests of a workspace's chat through its doors (the Workshop's
  `Workshop.ConnCase` and `Workshop.DoorFixtures`, on workspace
  fixtures). `post`/`put` send a map as JSON (the chat's JSON doors read
  JSON alone), except a map holding an upload, which goes as multipart as
  a browser would send it. Each test checks out its own sandboxed
  connection and starts with empty limiters.
  """
  use ExUnit.CaseTemplate

  using do
    quote do
      @endpoint AvelineWeb.Endpoint
      import Plug.Conn
      import Phoenix.ConnTest, except: [post: 2, post: 3, put: 2, put: 3]
      import AvelineWeb.ChatCase
      alias Aveline.Repo
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    Aveline.Chat.Limiter.reset()
    Aveline.Limiter.reset()
    Aveline.Chat.Presence.reset()
    :ok
  end

  @endpoint AvelineWeb.Endpoint

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
       )

  def png, do: @png

  def post(conn, path, params \\ nil), do: dispatch(conn, :post, path, params)
  def put(conn, path, params \\ nil), do: dispatch(conn, :put, path, params)

  defp dispatch(conn, method, path, params) do
    conn =
      if is_map(params) and not files?(params) and Plug.Conn.get_req_header(conn, "content-type") == [],
        do: Plug.Conn.put_req_header(conn, "content-type", "application/json"),
        else: conn

    Phoenix.ConnTest.dispatch(conn, @endpoint, method, path, params)
  end

  defp files?(%Plug.Upload{}), do: true
  defp files?(%{} = map), do: Enum.any?(Map.values(map), &files?/1)
  defp files?(list) when is_list(list), do: Enum.any?(list, &files?/1)
  defp files?(_), do: false

  @doc "An account: `%{id, name, email}`."
  def account(prefix \\ "ws") do
    n = System.unique_integer([:positive])
    name = "#{prefix}#{n}"

    user =
      Aveline.Repo.insert!(%Aveline.Accounts.User{
        email: "#{name}@example.com",
        username: name,
        inserted_at: DateTime.utc_now()
      })

    %{id: user.id, name: name, email: user.email}
  end

  @doc "A workspace owned by `owner`: `%{id, slug, scope}`."
  def workspace(owner, prefix \\ "acme") do
    slug = "#{prefix}-#{System.unique_integer([:positive])}"
    new = %Aveline.Workspaces.NewWorkspace{name: slug, slug: slug}
    {:ok, place} = Aveline.Workspaces.Store.create(new, owner.id, DateTime.utc_now())
    %{id: place.id, slug: place.slug, scope: Aveline.Chat.Scope.from_place(place)}
  end

  @doc "Give `user` a role in the workspace (or change theirs)."
  def member!(ws, user, role) when role in ["owner", "member"] do
    now = DateTime.utc_now()

    Aveline.Repo.insert!(
      %Aveline.Workspaces.Membership{
        workspace_id: ws.id,
        user_id: user.id,
        role: role,
        inserted_at: now,
        updated_at: now
      },
      on_conflict: [set: [role: role]],
      conflict_target: [:workspace_id, :user_id]
    )

    user
  end

  @doc "Take `user`'s role in the workspace away."
  def unmember!(ws, user) do
    Aveline.Repo.query!(
      "DELETE FROM memberships WHERE workspace_id = $1::text::uuid AND user_id = $2::text::uuid",
      [ws.id, user.id]
    )

    user
  end

  @doc "A browser signed in as `user` (a live `sessions` row; its cookie), ready to make requests."
  def signed_in(user) do
    token = Aveline.SignIn.Secrets.token()
    :ok = Aveline.Accounts.Sessions.create(user.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())

    Phoenix.ConnTest.build_conn()
    |> Plug.Test.init_test_session(%{AvelineWeb.Plugs.Reader.session_key() => token})
  end

  def guest, do: Phoenix.ConnTest.build_conn()

  @doc "Mint the workspace's deployer key (rotating any): the key."
  def deployer(ws) do
    {:ok, %{key: key}} = Aveline.Agents.mint_deployer(ws.scope, nil, DateTime.utc_now())
    key
  end

  def as_agent(key), do: Plug.Conn.put_req_header(Phoenix.ConnTest.build_conn(), "authorization", "Bearer " <> key)

  def api(ws), do: "/api/workspaces/#{ws.slug}/agent"
  def papi(ws), do: "/papi/workspaces/#{ws.slug}"

  def agent_get(ws, key, path), do: Phoenix.ConnTest.dispatch(as_agent(key), @endpoint, :get, api(ws) <> path, nil)
  def agent_post(ws, key, path, body), do: post(as_agent(key), api(ws) <> path, body)
  def agent_put(ws, key, path, body), do: put(as_agent(key), api(ws) <> path, body)

  def person_get(ws, user, path), do: Phoenix.ConnTest.dispatch(signed_in(user), @endpoint, :get, papi(ws) <> path, nil)
  def person_post(ws, user, path, body \\ %{}), do: post(signed_in(user), papi(ws) <> path, body)

  def ok!(conn), do: Phoenix.ConnTest.json_response(conn, 200)

  @doc "The error code and status of a refused request."
  def refused(conn), do: {conn.status, Jason.decode!(conn.resp_body)["error"]["code"]}

  @doc "The unknown answer's bytes: what any address that names nothing gets."
  def unknown_body do
    conn = Phoenix.ConnTest.dispatch(Phoenix.ConnTest.build_conn(), @endpoint, :get, "/papi/nothing-here", nil)
    {conn.status, conn.resp_body}
  end

  @doc "Whether a response is the unknown answer, byte for byte."
  def unknown?(conn), do: {conn.status, conn.resp_body} == unknown_body()

  @doc "A thread the deployer started (its words): its id."
  def thread(ws, key, title \\ "Notes") do
    agent_post(ws, key, "/messages", %{"title" => title, "text" => "Starting."}) |> ok!() |> get_in(["thread", "id"])
  end

  @doc "A thread a person started: its id."
  def person_thread(ws, user, text \\ "Hello") do
    person_post(ws, user, "/threads", %{"text" => text}) |> ok!() |> get_in(["thread", "id"])
  end

  @doc "A card the deployer posted: its message id."
  def card(ws, key, thread_id, ref, title \\ "Ship") do
    agent_post(ws, key, "/approvals", %{"thread_id" => thread_id, "title" => title, "body" => "x", "ref" => ref})
    |> ok!()
    |> get_in(["message", "id"])
  end

  def png_upload(bytes \\ @png) do
    path = Path.join(System.tmp_dir!(), "avl-#{System.unique_integer([:positive])}.png")
    File.write!(path, bytes)
    %Plug.Upload{path: path, filename: "still.png", content_type: "image/png"}
  end

  def sha(n \\ 1), do: String.duplicate(Integer.to_string(rem(n, 10)), 40)
end
