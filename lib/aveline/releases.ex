defmodule Aveline.Releases do
  @moduledoc """
  A workspace's releases (lifted from the Workshop's
  `Workshop.Handlers.Releases`; docs/api.md, "Releases"):

      GET  /papi/workspaces/<slug>/releases?before=     a member's: {live, releases, more}
      GET  /api/workspaces/<slug>/agent/releases?before= an agent's: the same
      POST /api/workspaces/<slug>/agent/releases        the deployer writes one: {version, sha,
                                                        text, thread_ids?, shipped_at?}, an upsert by version

  Only the workspace's deployer writes (a builder is refused, 403); no
  people's door writes one. A release is information about a deploy,
  never an approval of anything. Every release records the agent that
  wrote it (`recorded_by`).

  What is live: the instance runs no workspace's build (it never deploys),
  so the newest entry is taken as live (`build` is its own sha): the
  Workshop compared against the host's running commit, which v2 does not
  have.
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1, invalid: 1]

  alias Aveline.Agents.Agent
  alias Aveline.Chat.{AgentDoors, Json, Member, Rules, Scope, Store, Wire}
  alias Aveline.Releases.Rules, as: ReleaseRules

  defp parse_before(raw) do
    case raw && Rules.parse_bounded(raw) do
      {:ok, n} when n > 0 -> n
      _ -> nil
    end
  end

  defp live(newest), do: ReleaseRules.live(newest, newest && newest.sha)

  @doc "A page (newest first, fifty) and what is live. JSON text."
  @spec page_json(Scope.t(), String.t() | nil, boolean()) :: String.t()
  def page_json(scope, before, people? \\ true) do
    before = parse_before(before)
    page = Store.Releases.releases(scope, before, ReleaseRules.page_size() + 1)
    more? = length(page) > ReleaseRules.page_size()
    page = Enum.take(page, ReleaseRules.page_size())
    next = if more? and page != [], do: List.last(page).number

    newest =
      case before do
        nil -> List.first(page)
        _ -> scope |> Store.Releases.releases(nil, 1) |> List.first()
      end

    ok(ReleaseRules.page_fields(page, next, live(newest), before == nil, people?))
  end

  @doc "`GET /papi/workspaces/<slug>/releases?before=`: a member's."
  @spec list_json(Scope.t(), Member.t(), String.t() | nil) :: Json.answer()
  def list_json(scope, %Member{}, before), do: {:ok, page_json(scope, before)}

  @doc "`GET agent/releases?before=`: the same page, for an agent."
  @spec agent_list_json(Scope.t(), String.t() | nil) :: Json.answer()
  def agent_list_json(scope, before), do: {:ok, page_json(scope, before, false)}

  defp decode(%{"version" => version, "sha" => sha, "text" => text} = body)
       when is_binary(version) and is_binary(sha) and is_binary(text) do
    thread_ids = Map.get(body, "thread_ids", [])
    shipped_at = Map.get(body, "shipped_at")

    if is_list(thread_ids) and Enum.all?(thread_ids, &is_integer/1) and (is_nil(shipped_at) or is_binary(shipped_at)) do
      {:ok, {version, sha, text, thread_ids, shipped_at}}
    else
      refused()
    end
  end

  defp decode(_), do: refused()

  defp refused, do: {:error, invalid("A release is {version, sha, text, thread_ids?, shipped_at?}.")}

  defp validated({:ok, value}), do: {:ok, value}
  defp validated({:error, sentence}), do: {:error, invalid(sentence)}

  @doc """
  `POST agent/releases {version, sha, text, thread_ids?, shipped_at?}`:
  write the deploy's entry, or replace the one with that version (a
  correction). Every open page of this workspace hears it (the lobby's
  `release`), and the approved card whose ref is `deploy-<sha>` is pushed
  again to its thread (`card`), now live in this version. Threads it
  names must be this workspace's. `{release, live}`.
  """
  @spec post_json(Scope.t(), Agent.t(), term(), integer()) :: Json.answer()
  def post_json(scope, agent, body, now_ms) do
    with :ok <- AgentDoors.deployer_only(agent),
         {:ok, {version, sha, text, thread_ids, shipped_at}} <- decode(body),
         {:ok, {version, number}} <- validated(ReleaseRules.check_version(version)),
         {:ok, sha} <- validated(ReleaseRules.check_sha(sha)),
         {:ok, text} <- validated(ReleaseRules.check_body(text)),
         {:ok, thread_ids} <- validated(ReleaseRules.check_thread_ids(thread_ids)),
         {:ok, shipped_ms} <- validated(ReleaseRules.check_time(shipped_at, now_ms)),
         :ok <- threads_exist(scope, thread_ids) do
      written =
        Store.Releases.put_release(scope, %{
          version: version,
          number: number,
          sha: sha,
          body: text,
          thread_ids: thread_ids,
          shipped_ms: shipped_ms,
          agent_id: agent.id
        })

      Store.Broadcasts.announce(scope, {:lobby, object([{"kind", "release"}, {"version", written.version}])})

      for card <- Store.Messages.deploy_cards(scope, written.sha) do
        Store.Broadcasts.announce(scope, {:thread, card.thread_id, "card", Wire.message_json(card, nil)})
      end

      newest = scope |> Store.Releases.releases(nil, 1) |> List.first()
      live = live(newest)
      live? = live.matches and newest != nil and newest.id == written.id

      {:ok, ok([{"release", ReleaseRules.release_json(written, live?, false)}, {"live", ReleaseRules.live_json(live)}])}
    end
  end

  # Threads the agent can see in this workspace: one holding only asides,
  # and another workspace's, is not there for it.
  defp threads_exist(scope, ids) do
    if Enum.all?(ids, &Store.Threads.agent_thread(scope, &1)),
      do: :ok,
      else: {:error, invalid("No thread has that id.")}
  end
end
