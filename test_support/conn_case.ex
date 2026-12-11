defmodule AvelineWeb.ConnCase do
  @moduledoc """
  Tests that make requests, as a browser does: the CSRF token read off a
  served page and sent back in `x-csrf-token`, the cookies carried from
  one answer to the next request (`carry_on/1`). Each test checks out its
  own sandboxed connection.
  """
  use ExUnit.CaseTemplate

  import Phoenix.ConnTest
  import Plug.Conn

  @endpoint AvelineWeb.Endpoint

  using do
    quote do
      @endpoint AvelineWeb.Endpoint
      import Plug.Conn
      import Phoenix.ConnTest
      import AvelineWeb.ConnCase
    end
  end

  setup tags do
    pid = Ecto.Adapters.SQL.Sandbox.start_owner!(Aveline.Repo, shared: not tags[:async])
    on_exit(fn -> Ecto.Adapters.SQL.Sandbox.stop_owner(pid) end)
    {:ok, conn: build_conn()}
  end

  @doc "Forgery protection on, as a real request has it (ConnTest skips it by default)."
  def csrf_checked(conn), do: put_private(conn, :plug_skip_csrf_protection, false)

  @doc "Load a page, then send its CSRF token with the next request, as the Elm client does."
  def with_csrf(conn) do
    page = get(conn, "/")
    [_, token] = Regex.run(~r/name="csrf-token" content="([^"]+)"/, html_response(page, 200))

    page
    |> recycle()
    |> csrf_checked()
    |> put_req_header("x-csrf-token", token)
  end

  @doc "The browser after an answer: its cookies, and a fresh page's CSRF token."
  def carry_on(conn), do: conn |> recycle() |> with_csrf()

  @doc "Ask for a sign-in and read the link's token and the code out of the mail that went."
  def start_sign_in(conn, email, params \\ %{}) do
    conn = post(conn, "/papi/auth/start", Map.merge(%{"email" => email}, params))
    %{"ok" => true} = json_response(conn, 200)

    receive do
      {:email, mail} ->
        [_, token] = Regex.run(~r{/login/([A-Za-z0-9_-]+)}, mail.text_body)
        [_, spaced] = Regex.run(~r/code: (\d{3} \d{3})/, mail.text_body)
        %{conn: conn, token: token, code: String.replace(spaced, " ", ""), mail: mail}
    after
      2_000 -> raise "no sign-in mail was sent"
    end
  end

  @doc "A browser signed in as `email` by the mailed link: carries on, ready for its next request."
  def signed_in(conn, email) do
    browser = with_csrf(conn)
    %{conn: asked, token: token} = start_sign_in(browser, email)
    asked |> carry_on() |> post("/papi/auth/link", %{"token" => token}) |> carry_on()
  end

  @doc "The session cookie's name in this build (`__Host-avl_session` where it is Secure)."
  def session_cookie, do: AvelineWeb.Endpoint.session_options()[:key]

  @doc "A `<meta>` tag's content in a page, unescaped."
  def meta(html, name) do
    case Regex.run(~r/<meta name="#{name}" content="([^"]*)"/, html) do
      [_, content] -> content |> String.replace("&quot;", "\"") |> String.replace("&amp;", "&")
      nil -> nil
    end
  end

  @doc "Run with SIGNUP set to `mode`, put back after the test."
  def with_signup(mode) do
    previous = Application.get_env(:aveline, :signup)
    Application.put_env(:aveline, :signup, mode)
    ExUnit.Callbacks.on_exit(fn -> Application.put_env(:aveline, :signup, previous) end)
  end
end
