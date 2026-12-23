defmodule AvelineWeb.Api.ChatController do
  @moduledoc """
  A workspace's chat, for people (docs/api.md; lifted from the Workshop's
  `Workshop.Web.PeopleController`). Every decision is `Aveline.Chat.People`'s
  (and `Aveline.Releases`' for the page of releases); this hands it the
  workspace and the member the workspace door let in, the path, the body
  and the uploads' bytes, and writes the answer.
  """
  use AvelineWeb, :controller

  import AvelineWeb.Chat.Reply

  alias Aveline.Chat.{People, Refusal}
  alias AvelineWeb.Chat.Conn

  defp workspace(conn), do: AvelineWeb.Who.place(conn.assigns.place)

  # The render step: a door's refusal (a reason) said by the chat's renderer.
  defp said(conn, result), do: reply(conn, Refusal.answer(result))
  defp image(conn, {:error, reason}), do: send_image(conn, {:error, Refusal.render(reason)})
  defp image(conn, stored), do: send_image(conn, stored)

  @spec index(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def index(conn, %{"archived" => "1"} = params),
    do:
      said(
        conn,
        People.archived_json(
          Conn.scope(conn),
          Conn.member(conn),
          workspace(conn),
          opt_string(params["before"]),
          now_ms()
        )
      )

  def index(conn, %{"archived" => "all"} = params),
    do:
      said(
        conn,
        People.all_json(Conn.scope(conn), Conn.member(conn), workspace(conn), opt_string(params["before"]), now_ms())
      )

  def index(conn, params),
    do:
      said(
        conn,
        People.threads_json(
          Conn.scope(conn),
          Conn.member(conn),
          workspace(conn),
          opt_string(params["before"]),
          now_ms()
        )
      )

  @spec agent_search(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def agent_search(conn, %{"id" => id}), do: said(conn, People.agent_search_json(Conn.scope(conn), id))

  @spec search(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def search(conn, params),
    do: said(conn, People.search_json(Conn.scope(conn), Conn.member(conn), params, now_ms()))

  @spec show(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def show(conn, %{"id" => id} = params),
    do:
      said(
        conn,
        People.thread_json(Conn.scope(conn), Conn.member(conn), id, opt_string(params["before"]), now_ms(), %{
          around: opt_string(params["around"]),
          after: opt_string(params["after"])
        })
      )

  @doc "The one search over docs, threads and messages (`Aveline.Search`)."
  @spec search_all(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def search_all(conn, params),
    do: said(conn, Aveline.Search.search_json(Conn.scope(conn), Conn.member(conn), params, now_ms()))

  @doc "A thread's messages a search matches, in order (`Aveline.Search`)."
  @spec matches(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def matches(conn, %{"id" => id} = params),
    do: said(conn, Aveline.Search.matches_json(Conn.scope(conn), Conn.member(conn), id, params))

  @spec releases(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def releases(conn, params),
    do: said(conn, Aveline.Releases.list_json(Conn.scope(conn), Conn.member(conn), opt_string(params["before"])))

  @spec create(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def create(conn, params), do: post(conn, nil, params)

  @spec post_message(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def post_message(conn, %{"id" => id} = params), do: post(conn, id, params)

  defp post(conn, thread, params) do
    files = upload_list(params["images"])

    # The sizes on disk are judged before a byte is read into memory.
    case People.sizes(Enum.map(files, &File.stat!(&1.path).size)) do
      :ok ->
        said(
          conn,
          People.post_json(
            Conn.scope(conn),
            Conn.member(conn),
            thread,
            string(params["text"]),
            opt_string(params["title"]),
            opt_string(params["client_ref"]),
            Enum.map(files, &File.read!(&1.path)),
            now_ms()
          )
        )

      {:error, reason} ->
        error(conn, Refusal.render(reason))
    end
  end

  @spec rename(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def rename(conn, %{"id" => id}),
    do: said(conn, People.rename_json(Conn.scope(conn), Conn.member(conn), id, conn.body_params, now_ms()))

  @spec archive(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def archive(conn, %{"id" => id}), do: said(conn, People.archive_json(Conn.scope(conn), Conn.member(conn), id))

  @spec unarchive(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unarchive(conn, %{"id" => id}),
    do: said(conn, People.unarchive_json(Conn.scope(conn), Conn.member(conn), id, now_ms()))

  @spec pin(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def pin(conn, %{"id" => id}), do: said(conn, People.pin_json(Conn.scope(conn), Conn.member(conn), id, true))

  @spec unpin(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def unpin(conn, %{"id" => id}), do: said(conn, People.pin_json(Conn.scope(conn), Conn.member(conn), id, false))

  @spec answer_form(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def answer_form(conn, %{"id" => id, "form_id" => form_id}),
    do: said(conn, People.answer_form_json(Conn.scope(conn), Conn.member(conn), id, form_id, conn.body_params))

  @spec archive_ask(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def archive_ask(conn, %{"id" => id}),
    do: said(conn, People.archive_ask_json(Conn.scope(conn), Conn.member(conn), id))

  @spec archive_answer(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def archive_answer(conn, %{"id" => id, "card_id" => card_id}),
    do:
      said(
        conn,
        People.archive_answer_json(Conn.scope(conn), Conn.member(conn), id, card_id, conn.body_params, now_ms())
      )

  @spec record(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def record(conn, %{"id" => id}),
    do: said(conn, People.record_json(Conn.scope(conn), Conn.member(conn), id, conn.body_params))

  @spec review_grid(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def review_grid(conn, %{"id" => id, "message_id" => message_id}),
    do: said(conn, People.review_grid_json(Conn.scope(conn), Conn.member(conn), id, message_id, conn.body_params))

  @spec read(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def read(conn, %{"id" => id}),
    do: said(conn, People.read_json(Conn.scope(conn), Conn.member(conn), id, conn.body_params))

  @spec answer(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def answer(conn, %{"id" => id}),
    do: said(conn, People.answer_json(Conn.scope(conn), Conn.member(conn), id, conn.body_params))

  @spec react(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def react(conn, %{"id" => id}),
    do: said(conn, People.react_json(Conn.scope(conn), Conn.member(conn), id, conn.body_params))

  @spec file(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def file(conn, %{"id" => id}), do: image(conn, People.file(Conn.scope(conn), Conn.member(conn), id))

  @spec bell(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bell(conn, params),
    do: said(conn, People.bell_json(Conn.scope(conn), Conn.member(conn), opt_string(params["before"])))

  @spec bell_read(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def bell_read(conn, _params),
    do: said(conn, People.bell_read_json(Conn.scope(conn), Conn.member(conn), conn.body_params))

  @doc """
  `POST /agents/deployer`: an owner mints (or rotates) the workspace's
  deployer key. `{agent: {id, kind, suffix, minted_by, minted_at_ms},
  key, revoked}`: the key is in this answer alone (`private, no-store`),
  the old key revoked. A member is told the address is not there.
  """
  @spec mint_deployer(Plug.Conn.t(), map()) :: Plug.Conn.t()
  def mint_deployer(conn, _params) do
    said(conn, Aveline.Agents.Doors.mint_deployer_json(Conn.scope(conn), Conn.member(conn), DateTime.utc_now()))
  end
end
