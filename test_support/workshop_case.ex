defmodule AvelineWeb.WorkshopCase do
  @moduledoc """
  The Workshop's own test fixtures (`Workshop.ConnCase`, `Workshop.Fixtures`,
  `Workshop.DoorFixtures`), on one workspace, so the Workshop's tests run
  here nearly as written (test/aveline_web/workshop/). Each test gets a
  fresh workspace (its creator's role taken away, so only the accounts a
  test makes hold roles) and its deployer key; the helpers act in that
  workspace (kept in the test process's dictionary: test support only).

    * `account(role)` makes an account and, with a role, a membership;
      `signed_in(user)` is a browser with a live session (`viewing: true`,
      the Workshop's read-only view, is nobody here: a guest);
    * `get`/`post`/`put` take the Workshop's paths: `/papi/workshop/agent`
      becomes `/api/workspaces/<slug>/agent` and `/papi/workshop` becomes
      `/papi/workspaces/<slug>`; `recycle/1` keeps the test session;
    * `token()` is the workspace's deployer key; `unknown_answer/1` is
      `{:unknown, 404}` for a response byte-equal to the unknown answer.
  """
  use ExUnit.CaseTemplate

  alias Aveline.Chat.Scope

  using do
    quote do
      @endpoint AvelineWeb.Endpoint
      import Plug.Conn
      import Phoenix.ConnTest, except: [get: 2, get: 3, post: 2, post: 3, put: 2, put: 3, recycle: 1]
      import AvelineWeb.WorkshopCase
      alias Aveline.Repo
      alias AvelineWeb.WorkshopCase.Store, as: WStore
      alias AvelineWeb.WorkshopCase.DocsStore, as: DStore
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    Aveline.Chat.Limiter.reset()
    Aveline.Limiter.reset()
    Aveline.Chat.Presence.reset()

    host = account(nil, "host")
    slug = "ws-#{System.unique_integer([:positive])}"
    new = %Aveline.Workspaces.NewWorkspace{name: slug, slug: slug}
    {:ok, place} = Aveline.Workspaces.Store.create(new, host.id, DateTime.utc_now())

    Aveline.Repo.query!("DELETE FROM memberships WHERE workspace_id = $1::text::uuid", [place.id])

    scope = Scope.from_place(place)
    {:ok, %{key: key, agent: agent}} = Aveline.Agents.mint_deployer(scope, nil, DateTime.utc_now())
    Process.put(:workshop_case, %{scope: scope, key: key, agent_id: agent.id, fake_s3: file_store(tags)})
    :ok
  end

  # `file_store: :s3` (a module's parameter, or a tag): the instance keeps
  # file bytes in a fake S3 of the test's own (`Aveline.FakeS3`) for the
  # test. The setting is the application's, so only a module that is not
  # async may ask for it.
  defp file_store(%{file_store: :s3} = tags) do
    if tags[:async], do: raise("file_store: :s3 sets the instance's setting: the module must be async: false")
    server = Aveline.FakeS3.start()
    Application.put_env(:aveline, :files, %Aveline.Files.Setting{store: :s3, bucket: server.bucket})

    ExUnit.Callbacks.on_exit(fn ->
      Application.delete_env(:aveline, :files)
      Aveline.FakeS3.stop(server)
    end)

    server
  end

  defp file_store(_tags), do: nil

  @doc "The test's fake S3 (`file_store: :s3`), else nil."
  def fake_s3, do: state().fake_s3

  @endpoint AvelineWeb.Endpoint

  @png Base.decode64!(
         "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg=="
       )

  def png, do: @png

  # The test's workspace: this process's, or (a Task the test started)
  # its caller's.
  defp state do
    Process.get(:workshop_case) ||
      Enum.find_value(Process.get(:"$callers", []), fn pid ->
        {:dictionary, dict} = Process.info(pid, :dictionary)
        Keyword.get(dict, :workshop_case)
      end)
  end

  @doc "The test's workspace."
  def scope, do: state().scope
  def slug, do: scope().slug
  def workspace_id, do: scope().workspace_id
  @doc "The test workspace's deployer key."
  def token, do: state().key
  @doc "The deployer's agent row."
  def deployer_id, do: state().agent_id
  @doc "Where the workspace's page lives (the Workshop's `/workshop`)."
  def page_base, do: "/w/" <> slug()
  @doc "The people's API base (the Workshop's `/papi/workshop`)."
  def papi, do: "/papi/workspaces/" <> slug()
  def lobby_topic, do: "w:" <> workspace_id() <> ":lobby"
  def thread_topic(id), do: "w:" <> workspace_id() <> ":t:" <> to_string(id)

  @doc "The Workshop's path, in this workspace."
  def path("/papi/workshop/agent" <> rest), do: "/api/workspaces/" <> slug() <> "/agent" <> rest
  def path("/papi/workshop" <> rest), do: papi() <> rest
  def path("/workshop" <> rest), do: page_base() <> rest
  def path(other), do: other

  def get(conn, path, params \\ nil), do: Phoenix.ConnTest.dispatch(conn, @endpoint, :get, path(path), params)
  def post(conn, path, params \\ nil), do: dispatch(conn, :post, path, params)
  def put(conn, path, params \\ nil), do: dispatch(conn, :put, path, params)

  defp dispatch(conn, method, path, params) do
    conn =
      if is_map(params) and not files?(params) and Plug.Conn.get_req_header(conn, "content-type") == [],
        do: Plug.Conn.put_req_header(conn, "content-type", "application/json"),
        else: conn

    Phoenix.ConnTest.dispatch(conn, @endpoint, method, path(path), params)
  end

  defp files?(%Plug.Upload{}), do: true
  defp files?(%{} = map), do: Enum.any?(Map.values(map), &files?/1)
  defp files?(list) when is_list(list), do: Enum.any?(list, &files?/1)
  defp files?(_), do: false

  @doc "The browser after an answer, its test session (and so its sign-in and CSRF token) kept."
  def recycle(conn) do
    session = conn.private[:plug_session] || %{}
    skip? = conn.private[:plug_skip_csrf_protection]

    conn
    |> Phoenix.ConnTest.recycle()
    |> Plug.Test.init_test_session(session)
    |> then(fn c -> if skip? == false, do: Plug.Conn.put_private(c, :plug_skip_csrf_protection, false), else: c end)
  end

  @doc "An account (`%{id, name}`), with a role in the test's workspace or none."
  def account(role \\ nil, prefix \\ "ws") do
    n = System.unique_integer([:positive])
    named(role, "#{prefix}#{n}")
  end

  @doc "An account with the name given (any characters), with a role or none."
  def named(role, name) do
    user =
      Aveline.Repo.insert!(%Aveline.Accounts.User{
        email: "u#{System.unique_integer([:positive])}@example.com",
        username: name,
        inserted_at: DateTime.utc_now()
      })

    if role, do: grant(name, role)
    %{id: user.id, name: name}
  end

  @doc "An account row with this id and username (the Workshop's raw `INSERT INTO users`)."
  def insert_user(id, name) do
    Aveline.Repo.query!(
      "INSERT INTO users (id, email, username, inserted_at) VALUES ($1::text::uuid, $2, $3, now())",
      [id, "u#{System.unique_integer([:positive])}@example.com", name]
    )
  end

  @doc "Give the account a username names a role in the test's workspace (the Workshop's `Roles.grant`)."
  def grant(name, role) when role in ["owner", "member"] do
    [[id]] = Aveline.Repo.query!("SELECT id::text FROM users WHERE lower(username) = lower($1)", [name]).rows

    Aveline.Repo.query!(
      "INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) " <>
        "VALUES ($1::text::uuid, $2::text::uuid, $3, now(), now()) " <>
        "ON CONFLICT (workspace_id, user_id) DO UPDATE SET role = EXCLUDED.role",
      [workspace_id(), id, role]
    )

    {:ok, %{username: name, to: role}}
  end

  @doc "Take the account's role in the test's workspace away."
  def revoke(name) do
    Aveline.Repo.query!(
      "DELETE FROM memberships WHERE workspace_id = $1::text::uuid AND user_id = (SELECT id FROM users WHERE lower(username) = lower($2))",
      [workspace_id(), name]
    )

    {:ok, %{username: name, to: nil}}
  end

  @doc """
  A builder for the account a username names, in the test's workspace (the
  Workshop's `Workshop.Agents.mint(name, true)`): builders are PR 5's to
  mint through a door; the row is written directly here. `{:ok, %{token, id}}`.
  """
  def mint_builder(name) do
    key = Aveline.Agents.new_key()

    [[id]] =
      Aveline.Repo.query!(
        "INSERT INTO agents (workspace_id, kind, user_id, token_hash, suffix, inserted_at) " <>
          "SELECT $1::text::uuid, 'builder', u.id, $2, $3, now() FROM users u WHERE lower(u.username) = lower($4) RETURNING id",
        [workspace_id(), Aveline.Agents.hash(key), Aveline.Agents.Rules.suffix(key), name]
      ).rows

    {:ok, %{token: key, id: id}}
  end

  @doc "The Workshop's `Workshop.Agents.mint(name, true)`: `{:ok, %{token, id}}`."
  def mint_builder_compat(name, true), do: mint_builder(name)

  @doc "The test workspace's deployer, as the agent door names it."
  def deployer_agent, do: Aveline.Agents.by_key(scope(), token())

  @doc "A browser signed into the account. `viewing: true` (the Workshop's read-only view) is nobody here."
  def signed_in(user, opts \\ []) do
    if opts[:viewing] do
      guest()
    else
      token = Aveline.SignIn.Secrets.token()
      :ok = Aveline.Accounts.Sessions.create(user.id, Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())
      Plug.Test.init_test_session(Phoenix.ConnTest.build_conn(), %{AvelineWeb.Plugs.Reader.session_key() => token})
    end
  end

  @doc "Sign a browser's session out (its row revoked)."
  def sign_out(conn) do
    token = conn.private[:plug_session][AvelineWeb.Plugs.Reader.session_key()]
    Aveline.Accounts.Sessions.revoke(Aveline.SignIn.Secrets.hash(token), DateTime.utc_now())
  end

  @doc "A browser signed in, and the page's CSRF token, with forgery protection on."
  def page(user, opts \\ []) do
    conn = user |> signed_in(opts) |> get("/")
    [_, token] = Regex.run(~r/name="csrf-token" content="([^"]+)"/, conn.resp_body)
    {conn |> recycle() |> Plug.Conn.put_private(:plug_skip_csrf_protection, false), token}
  end

  def guest, do: Phoenix.ConnTest.build_conn()

  def agent(conn \\ Phoenix.ConnTest.build_conn(), key \\ token()),
    do: Plug.Conn.put_req_header(conn, "authorization", "Bearer " <> key)

  @doc "A user's socket with a live session (the Workshop's `socket(TestSocket, _, %{user_id: id})`)."
  def user_socket(user_id) do
    token = Aveline.SignIn.Secrets.token()
    hash = Aveline.SignIn.Secrets.hash(token)
    :ok = Aveline.Accounts.Sessions.create(user_id, hash, DateTime.utc_now())

    Phoenix.ChannelTest.__socket__(
      AvelineWeb.UserSocket,
      "user_socket:" <> user_id,
      %{user_id: user_id, session_hash: hash},
      @endpoint,
      []
    )
  end

  def png_upload(bytes \\ @png) do
    path = Path.join(System.tmp_dir!(), "avl-#{System.unique_integer([:positive])}.png")
    File.write!(path, bytes)
    %Plug.Upload{path: path, filename: "still.png", content_type: "image/png"}
  end

  @doc "A card the deployer posted (through the store): the message."
  def card(thread_id, ref, title \\ "Ship") do
    AvelineWeb.WorkshopCase.Store.post(%{
      thread_id: thread_id,
      user_id: nil,
      kind: "approval",
      body: "x",
      replies: [],
      card: {title, ref},
      answer_of: nil,
      uploads: []
    })
  end

  @doc "A text (through the store): a person's, or the deployer's for `user_id` nil."
  def text(thread_id, user_id, body \\ "words") do
    AvelineWeb.WorkshopCase.Store.post(%{
      thread_id: thread_id,
      user_id: user_id,
      kind: "text",
      body: body,
      replies: [],
      card: nil,
      answer_of: nil,
      uploads: []
    })
  end

  @doc "The unknown answer's bytes."
  def unknown_bytes do
    conn = Phoenix.ConnTest.dispatch(Phoenix.ConnTest.build_conn(), @endpoint, :get, "/papi/nothing-here", nil)
    {conn.status, conn.resp_body}
  end

  @doc "`{:unknown, 404}` when the request answers as an address that names nothing; else the conn."
  def unknown_answer(fun) do
    case fun.() do
      %Plug.Conn{} = conn -> if unknown?(conn), do: {:unknown, 404}, else: conn
      other -> other
    end
  end

  # The JSON unknown answer byte for byte; for a page (`/w/<slug>/...`),
  # the app's unknown page: a 404 shell that says nothing of the workspace.
  defp unknown?(conn) do
    case Plug.Conn.get_resp_header(conn, "content-type") do
      ["text/html" <> _] -> conn.status == 404 and not String.contains?(conn.resp_body, slug())
      _ -> {conn.status, conn.resp_body} == unknown_bytes()
    end
  end

  @doc "The slot server has heard every holder go, asked again for up to two seconds."
  def none_held(tries \\ 200) do
    case Aveline.Chat.UploadSlots.held() do
      {0, _} ->
        true

      _ when tries > 0 ->
        receive do
        after
          10 -> none_held(tries - 1)
        end

      _ ->
        false
    end
  end

  # ---------- The Workshop's DoorFixtures ----------

  def as_agent(key \\ token()), do: agent(Phoenix.ConnTest.build_conn(), key)

  def agent_get(path, key \\ token()),
    do: Phoenix.ConnTest.dispatch(as_agent(key), @endpoint, :get, path("/papi/workshop/agent" <> path), nil)

  def agent_post(path, body, key \\ token()), do: post(as_agent(key), "/papi/workshop/agent" <> path, body)

  def person_get(user, path),
    do: Phoenix.ConnTest.dispatch(signed_in(user), @endpoint, :get, path("/papi/workshop" <> path), nil)

  def person_post(user, path, body \\ %{}), do: post(signed_in(user), "/papi/workshop" <> path, body)

  def ok!(conn), do: Phoenix.ConnTest.json_response(conn, 200)

  @doc "A thread the deployer started (its words): its id."
  def thread(key \\ token(), title \\ "Notes"),
    do: agent_post("/messages", %{"title" => title, "text" => "Starting."}, key) |> ok!() |> get_in(["thread", "id"])

  def refused(conn), do: {conn.status, Jason.decode!(conn.resp_body)["error"]["code"]}

  @doc "The Workshop's `Workshop.Bell.notes/3`, for a member of the test's workspace."
  def bell_notes(user_id, before_ms \\ 0, limit \\ 50) do
    scope()
    |> Aveline.Chat.Store.Bell.bell_notes(user_id, Aveline.Chat.Bell.Rules.clamp_ms(before_ms), limit)
    |> Enum.map(&Aveline.Chat.Bell.Rules.note(&1, page_base()))
  end

  @doc "The Workshop's `Workshop.Bell.unread/1`."
  def bell_unread(user_id), do: Aveline.Chat.Store.Bell.bell_unread(scope(), user_id)

  @doc "The Workshop's `Workshop.role/1`: the account's role in the test's workspace, or nil."
  def member_role(user_id), do: Aveline.Chat.Store.role(scope(), user_id)

  @doc "The Workshop's `Workshop.me/1`: `%{role, unread}` for a member, nil for anyone else."
  def me(user_id) do
    case member_role(user_id) do
      nil -> nil
      role -> %{role: role, unread: bell_unread(user_id)}
    end
  end

  @doc "The Workshop's `Workshop.Bell.mark/3`."
  def bell_mark(user_id, subject, at_ms) do
    case member_role(user_id) && Aveline.Chat.Rules.parse_bounded(subject) do
      {:ok, id} -> Aveline.Chat.Store.Bell.bell_mark(scope(), user_id, id, Aveline.Chat.Bell.Rules.clamp_ms(at_ms))
      _ -> :ok
    end
  end
end

defmodule AvelineWeb.WorkshopCase.Store do
  @moduledoc """
  The Workshop's `Workshop.Store` as its tests call it: `Aveline.Chat.Store`
  in the test's workspace, an agent's draft written by its deployer.
  """
  alias Aveline.Chat.Store
  import AvelineWeb.WorkshopCase, only: [scope: 0, deployer_id: 0]

  defp agent_draft(%{user_id: nil} = draft), do: Map.put_new(draft, :agent_id, deployer_id())
  defp agent_draft(draft), do: draft

  def post(draft), do: Store.Messages.post(scope(), agent_draft(draft))
  def post_budgeted(draft, check), do: Store.Messages.post_budgeted(scope(), agent_draft(draft), check)

  def create_thread(title, created_by, named? \\ false, agent_id \\ nil),
    do: Store.Threads.create_thread(scope(), title, created_by, named?, agent_id)

  def latest_id, do: Store.Messages.latest_id(scope())
  def archive_thread(id), do: Store.Threads.archive_thread(scope(), id)
  def usage(user_id), do: Store.Messages.usage(scope(), user_id)
  def thread(id), do: Store.Threads.thread(scope(), id)
  def agent_thread(id), do: Store.Threads.agent_thread(scope(), id)
  def message(id), do: Store.Messages.message(scope(), id)

  def messages(thread_id, before, limit, opts \\ []),
    do: Store.Messages.messages(scope(), thread_id, before, limit, opts)

  def pending_threads(reader), do: Store.Threads.pending_threads(scope(), reader)
  def threads(reader, before, limit, opts \\ []), do: Store.Threads.threads(scope(), reader, before, limit, opts)
  def inbox(cursor, limit, agent_id \\ nil), do: Store.Messages.inbox(scope(), cursor, limit, agent_id)
  def bell_notes(user_id, before, limit), do: Store.Bell.bell_notes(scope(), user_id, before, limit)
  def announce(what), do: Store.Broadcasts.announce(scope(), what)
  def mark_read(user_id, thread_id, message_id), do: Store.Reads.mark_read(scope(), user_id, thread_id, message_id)
  def role_holders, do: Store.role_holders(scope())
  def releases(before, limit), do: Store.Releases.releases(scope(), before, limit)
  def put_release(draft), do: Store.Releases.put_release(scope(), Map.put_new(draft, :agent_id, deployer_id()))
  def answer(id, state, user_id), do: Store.Cards.answer(scope(), id, state, user_id)
  def withdraw(id), do: Store.Cards.withdraw(scope(), id)
  def spend(id), do: Store.Cards.spend(scope(), id)
  def set_status(id, status, agent_id \\ nil), do: Store.Threads.set_status(scope(), id, status, agent_id)

  def toggle_reaction(message_id, user_id, reaction),
    do: Store.Reactions.toggle_reaction(scope(), message_id, user_id, reaction)

  def image(id, opts \\ []), do: Store.Files.image(scope(), id, opts)
  def role(user_id), do: Store.role(scope(), user_id)

  @doc "Set (or, nil, take) the account's role in the test's workspace (the Workshop's `Store.set_role/2`)."
  def set_role(user_id, nil) do
    Aveline.Repo.query!(
      "DELETE FROM memberships WHERE workspace_id = $1::text::uuid AND user_id = $2::text::uuid",
      [scope().workspace_id, user_id]
    )

    :ok
  end

  def set_role(user_id, role) do
    Aveline.Repo.query!(
      "INSERT INTO memberships (workspace_id, user_id, role, inserted_at, updated_at) " <>
        "VALUES ($1::text::uuid, $2::text::uuid, $3, now(), now()) " <>
        "ON CONFLICT (workspace_id, user_id) DO UPDATE SET role = EXCLUDED.role",
      [scope().workspace_id, user_id, role]
    )

    :ok
  end

  def owners_other_than(user_id) do
    [[n]] =
      Aveline.Repo.query!(
        "SELECT count(*) FROM memberships WHERE workspace_id = $1::text::uuid AND role = 'owner' AND user_id <> $2::text::uuid",
        [scope().workspace_id, user_id]
      ).rows

    n
  end

  def subscribe_inbox, do: Store.Broadcasts.subscribe_inbox(scope())
  def unsubscribe_inbox, do: Store.Broadcasts.unsubscribe_inbox(scope())
  def inbox_topic, do: Store.Broadcasts.inbox_topic(scope())
  def reader_topic(user_id), do: Store.Broadcasts.reader_topic(scope(), user_id)
end

defmodule AvelineWeb.WorkshopCase.DocsStore do
  @moduledoc """
  The Workshop's `Workshop.Docs.Store` as its tests call it:
  `Aveline.Docs.Store` in the test's workspace; the actor `:deployer` is
  the workspace's deployer.
  """
  alias Aveline.Docs.Store
  import AvelineWeb.WorkshopCase, only: [scope: 0, deployer_agent: 0]

  defp actor(:deployer), do: {:agent, deployer_agent()}
  defp actor(other), do: other

  def next(slug, base, actor, cap, change), do: Store.next(scope(), slug, base, actor(actor), cap, change)
  def create(fields, actor, cap), do: Store.create(scope(), fields, actor(actor), cap)
  def current(slug), do: Store.current(scope(), slug)
  def tags, do: Store.Tags.tags(scope())
  def tag_slugs, do: Store.Tags.tag_slugs(scope())
  def orientation, do: Store.orientation(scope())
  def ensure_orientation, do: Store.ensure_orientation(scope())
  def history(slug, before, limit), do: Store.history(scope(), slug, before, limit)
  def delete_tag(slug), do: Store.Tags.delete_tag(scope(), slug)

  @doc "The Workshop's `create_tag(slug, description, color, user_id, position)`: the user an owner of the test's workspace."
  def create_tag(slug, description, color, user_id, position \\ nil),
    do: Store.Tags.create_tag(scope(), slug, description, color, {:user, user_id, "owner"}, position)
end
