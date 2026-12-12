defmodule Aveline.Agents.MyAgentDoors do
  @moduledoc """
  The people's doors for builder agents, "My agent" (docs/agents.md,
  "Builder agents"; lifted from the Workshop's `Workshop.Handlers.MyAgent`),
  under `/papi/workspaces/<slug>`, behind the workspace door and forgery
  protection on every write:

      GET  agents                         the panel: the reader's builder, routing, request;
                                          an owner's open requests and every builder
      POST agents/mine                    an owner adds their own builder: the key, once
      POST agents/requests                a member asks for one
      POST agents/requests/:id/approve    an owner approves a member's request
      POST agents/requests/:id/decline    an owner declines it
      POST agents/reveal                  a member with an approved request: minted now, the key once
      POST agents/mine/revoke             the reader revokes their own builder
      POST agents/:id/revoke              an owner revokes anyone's
      POST agents/route {route}           auto | mine | main, for the threads the reader starts
      POST threads/:id/agent {to}         move a thread: "mine" (its starter's builder) or "main"

  and, for the account, `revoke_all_json/2` ("Revoke my agent keys", every
  workspace). Decided by `Aveline.Agents.BuilderRules`; written through
  `Aveline.Agents.Builders`. A key is in the answer that made it alone
  (`private, no-store`), never stored but as its hash, never logged.
  Every add, request, answer and removal is an agent event in the same
  transaction, ringing every owner's bell (and the person it is about).
  """

  import Aveline.Chat.Json, only: [object: 1, ok: 1, invalid: 1]

  alias Aveline.Agents
  alias Aveline.Agents.{BuilderRules, Builders}
  alias Aveline.Chat.{Json, Member, People, Rules, Scope, Store, Wire}
  alias Aveline.Repo

  @doc "Moves one account may make a minute."
  @spec moves_per_minute() :: pos_integer()
  def moves_per_minute, do: 6

  # ---------- The panel ----------

  @doc """
  `GET agents`: `{me: {id, role, agent, route, request}, deployer:
  {name, online, last_seen_ms}, requests, agents}`; `requests` and
  `agents` are an owner's (empty for a member). No key is ever here.
  """
  @spec panel_json(Scope.t(), Member.t(), integer()) :: Json.answer()
  def panel_json(%Scope{} = scope, %Member{user_id: me, role: role}, now_ms) do
    owner? = role == :owner
    seen = Store.Presence.seen_ms(scope, "deployer")

    {:ok,
     ok([
       {"me",
        object([
          {"id", me},
          {"role", Atom.to_string(role)},
          {"agent", agent_json(Builders.builder_of(scope, me), now_ms)},
          {"route", Builders.route_pref(scope, me)},
          {"request", request_json(Builders.open_request(scope, me))}
        ])},
       {"deployer",
        object([{"name", Wire.agent_label()}, {"online", Rules.online?(seen, now_ms)}, {"last_seen_ms", seen}])},
       {"requests", if(owner?, do: Enum.map(Builders.open_requests(scope), &request_json/1), else: [])},
       {"agents", if(owner?, do: Enum.map(Builders.unrevoked(scope), &listed_json(&1, now_ms)), else: [])}
     ])}
  end

  # ---------- Adding ----------

  @doc "`POST agents/mine`: an owner adds their own builder (`BuilderRules.add/2`). `{agent, key}`."
  @spec mine_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def mine_json(%Scope{} = scope, %Member{user_id: me, role: role}, now) do
    with :ok <- acting(me),
         :mint <- refused(BuilderRules.add(role, Builders.unrevoked_of(scope, me) != nil)),
         :ok <- refused(BuilderRules.within_day(Builders.events_today(scope, me, ["added"], now), per_day(:adds))),
         {:ok, {agent, key}} <-
           evented(scope, "added", me, now, fn ->
             key = Agents.new_key()

             case still_owner(scope, me) && Builders.insert(scope, me, me, key, now) do
               {:ok, agent} -> {:ok, {{agent, key}, me, agent.id}}
               {:error, :has_agent} -> {:error, :has_agent}
               false -> {:error, :not_found}
             end
           end) do
      key_answer(agent, key)
    end
  end

  @doc "`POST agents/requests`: a member asks for a builder (`BuilderRules.ask/3`). `{request}`."
  @spec ask_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def ask_json(%Scope{} = scope, %Member{user_id: me, role: role}, now) do
    has_agent = Builders.unrevoked_of(scope, me) != nil
    open = Builders.open_request(scope, me) != nil

    with :ok <- acting(me),
         :file <- refused(BuilderRules.ask(role, has_agent, open)),
         :ok <-
           refused(BuilderRules.within_day(Builders.events_today(scope, me, ["requested"], now), per_day(:requests))),
         {:ok, request} <-
           evented(scope, "requested", me, now, fn ->
             case Builders.insert_request(scope, me, now) do
               {:ok, request} -> {:ok, {request, me, nil}}
               {:error, reason} -> {:error, reason}
             end
           end) do
      {:ok, ok([{"request", request_json(request)}])}
    end
  end

  @doc "`POST agents/requests/:id/approve` and `/decline`: an owner answers a pending request, once. `{request}`."
  @spec answer_json(Scope.t(), Member.t(), term(), String.t(), DateTime.t()) :: Json.answer()
  def answer_json(%Scope{} = scope, %Member{user_id: me, role: role}, raw_id, state, now)
      when state in ["approved", "declined"] do
    with :ok <- acting(me),
         {:ok, id} <- parse_id(raw_id),
         %{} = request <- Builders.request(scope, id) || {:error, Rules.not_found()},
         :answer <- refused(BuilderRules.answer(role, String.to_existing_atom(request.state))),
         {:ok, _} <-
           evented(scope, state, me, now, fn ->
             if Builders.decide_request(scope, id, state, me, now),
               do: {:ok, {id, request.user_id, nil}},
               else: {:error, :answered}
           end) do
      {:ok, ok([{"request", request_json(Builders.request(scope, id))}])}
    end
  end

  @doc "`POST agents/reveal`: the member's approved request, minted now (`BuilderRules.reveal/1`). `{agent, key}`."
  @spec reveal_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def reveal_json(%Scope{} = scope, %Member{user_id: me}, now) do
    key = Agents.new_key()

    with :ok <- acting(me),
         :ok <- refused(BuilderRules.within_day(Builders.events_today(scope, me, ["added"], now), per_day(:adds))),
         {:ok, agent} <- refused(Builders.reveal(scope, me, key, now)) do
      rang(scope)
      key_answer(agent, key)
    end
  end

  # ---------- Revoking ----------

  @doc "`POST agents/mine/revoke`: the reader's own builder. `{revoked: agent_id}`; 409 with none."
  @spec revoke_mine_json(Scope.t(), Member.t(), DateTime.t()) :: Json.answer()
  def revoke_mine_json(%Scope{} = scope, %Member{user_id: me} = member, now) do
    case Builders.unrevoked_of(scope, me) do
      nil -> {:error, {:conflict, "no_agent", "You have no agent here."}}
      agent -> revoke(scope, member, agent, now)
    end
  end

  @doc "`POST agents/:id/revoke`: an owner revokes anyone's builder (its person their own). `{revoked: agent_id}`."
  @spec revoke_json(Scope.t(), Member.t(), term(), DateTime.t()) :: Json.answer()
  def revoke_json(%Scope{} = scope, %Member{} = member, raw_id, now) do
    with {:ok, id} <- parse_id(raw_id),
         %{} = agent <- Builders.unrevoked_by_id(scope, id) || {:error, Rules.not_found()} do
      revoke(scope, member, agent, now)
    end
  end

  defp revoke(scope, %Member{user_id: me, role: role}, agent, now) do
    with :ok <- acting(me),
         :revoke <- refused(BuilderRules.revoke(me, role, agent.user_id)),
         {:ok, _} <-
           evented(scope, "removed", me, now, fn ->
             if Builders.revoke(scope, agent.id, now),
               do: {:ok, {agent.id, agent.user_id, agent.id}},
               else: {:error, :not_found}
           end) do
      {:ok, ok([{"revoked", agent.id}])}
    end
  end

  @doc """
  "Revoke my agent keys" (`POST /papi/me/agents/revoke`): every builder of
  the reader's, in every workspace, revoked now; each an agent event in
  its workspace. Log out everywhere does not do this: agent keys are not
  sessions. `{revoked: n}`.
  """
  @spec revoke_all_json(String.t(), DateTime.t()) :: Json.answer()
  def revoke_all_json(user_id, now) do
    {:ok, revoked} =
      Repo.transaction(fn ->
        user_id
        |> Builders.revoke_all_of(now)
        |> Enum.map(fn {workspace_id, agent_id} ->
          scope = Scope.of(workspace_id, "")
          Builders.add_event(scope, "removed", user_id, user_id, agent_id, now)
          scope
        end)
      end)

    Enum.each(revoked, &rang/1)
    {:ok, ok([{"revoked", length(revoked)}])}
  end

  # ---------- Routing and moving ----------

  @doc "`POST agents/route {route}`: auto, mine or main, for the threads the reader starts here. `{route}`."
  @spec route_json(Scope.t(), Member.t(), term(), DateTime.t()) :: Json.answer()
  def route_json(%Scope{} = scope, %Member{user_id: me}, body, now) do
    with :ok <- acting(me),
         {:ok, route} <- People.field(body, "route", &(&1 in BuilderRules.routes())) do
      :ok = Builders.put_route_pref(scope, me, route, now)
      {:ok, ok([{"route", route}])}
    end
  end

  @doc """
  `POST threads/:id/agent {to: "mine" | "main"}`: move a thread between
  its starter's builder and the deployer, from now on (`BuilderRules.move/4`):
  its starter or an owner (anyone else: the thread is not there). A
  visible line ("Moved to Ann's agent by Bob") the new owner's inbox
  hears; a move is information, never an approval. `{message, thread}`.
  """
  @spec move_json(Scope.t(), Member.t(), term(), term(), integer()) :: Json.answer()
  def move_json(%Scope{} = scope, %Member{user_id: me, role: role}, raw_id, body, now_ms) do
    with {:ok, id} <- parse_id(raw_id),
         %{} = thread <- Store.Threads.thread(scope, id) || {:error, Rules.not_found()},
         {:ok, to} <- People.field(body, "to", &(&1 in ["mine", "main"])),
         facts = %{
           created_by: thread.created_by,
           agent_id: thread.agent && thread.agent.id,
           starter_builder: thread.starter_agent && thread.starter_agent.id
         },
         {:ok, target} <- refused(BuilderRules.move(me, role, facts, to)),
         :ok <- for_an_agent(scope, id),
         :ok <- allow([{"agent_move:" <> me <> ":minute", moves_per_minute(), 60}]),
         target_name = if(target, do: thread.starter_agent.name, else: "the main agent"),
         {:ok, message} <-
           moved(
             Builders.move_thread(scope, id, target, me, "Moved to #{target_name} by #{Store.name(me) || "Someone"}")
           ) do
      thread = Store.Threads.thread(scope, id) || thread
      People.announce_message(scope, thread, message, nil)
      Store.Broadcasts.announce(scope, {:thread, id, "thread", Wire.thread_json(thread, 0, now_ms)})
      Store.Broadcasts.announce(scope, :inbox)

      {:ok,
       ok([
         {"message", Wire.message_json(message, nil)},
         {"thread", Wire.thread_json(thread, 0, now_ms, starter: true)}
       ])}
    end
  end

  # A thread of asides only is no agent's: a move must not make it one.
  defp for_an_agent(scope, id) do
    if Store.Threads.agent_thread(scope, id), do: :ok, else: {:error, invalid("Nothing here is for an agent yet.")}
  end

  defp moved({:ok, message}), do: {:ok, message}
  defp moved({:error, :gone}), do: {:error, invalid("That agent is no longer there.")}

  # ---------- The bell ----------

  @doc """
  The reader's agent events as bell entries (`Aveline.Chat.People.bell_json/3`
  merges them with the threads'): `subject` is `agent:<event id>`, `path`
  the workspace's agents panel.
  """
  @spec bell_items(Scope.t(), String.t(), non_neg_integer(), pos_integer()) :: [map()]
  def bell_items(%Scope{} = scope, user_id, before_ms, limit) do
    scope
    |> Builders.bell_notes(user_id, before_ms, limit)
    |> Enum.map(fn e ->
      %{
        kind: "agent",
        subject: "agent:" <> Integer.to_string(e.id),
        note: BuilderRules.event_line(e.kind, e.actor, e.subject),
        line: nil,
        excerpt: nil,
        sub: nil,
        path: Scope.page_base(scope) <> "/agent",
        latest_ms: e.latest_ms,
        unread: e.unread,
        card: false
      }
    end)
  end

  # ---------- Plumbing ----------

  # An act and its event, in one transaction: an agent (or an answer)
  # never exists without its event; the owners' lobbies hear it after.
  # `fun` answers {:ok, {value, subject_id, agent_id}} or {:error, reason}.
  defp evented(scope, kind, actor, now, fun) do
    case Repo.transaction(fn ->
           case fun.() do
             {:ok, {value, subject, agent_id}} ->
               Builders.add_event(scope, kind, actor, subject, agent_id, now)
               value

             {:error, reason} ->
               Repo.rollback(reason)
           end
         end) do
      {:ok, value} ->
        rang(scope)
        {:ok, value}

      {:error, reason} ->
        refused({:error, reason})
    end
  end

  # Every lobby of the workspace hears that agents changed (each bell asks
  # again); nothing of a key rides on it.
  defp rang(scope), do: Store.Broadcasts.announce(scope, {:lobby, object([{"thread_id", 0}, {"kind", "agents"}])})

  defp still_owner(scope, user_id), do: Store.role(scope, user_id) == "owner"

  defp key_answer(agent, key) do
    {:ok,
     ok([
       {"agent", object([{"id", agent.id}, {"name", agent.name}, {"suffix", Agents.Rules.suffix(key)}])},
       # This answer alone carries it: shown once, never stored in clear.
       {"key", key}
     ])}
  end

  defp per_day(which), do: Map.fetch!(BuilderRules.per_day(), which)

  defp acting(user_id), do: People.acting(user_id)

  defp allow(buckets) do
    case Aveline.Chat.Limiter.allow(buckets) do
      :ok -> :ok
      refused -> {:error, People.limited(refused)}
    end
  end

  defp parse_id(raw) do
    case Rules.parse_bounded(raw) do
      {:ok, id} when id > 0 -> {:ok, id}
      _ -> {:error, Rules.not_found()}
    end
  end

  # A rule's refusal as the API's error; anything else passes through.
  defp refused({:error, reason}) when is_atom(reason), do: {:error, refusal(reason)}
  defp refused(other), do: other

  @spec refusal(BuilderRules.refusal()) :: Json.error()
  defp refusal(:owners_only), do: Rules.not_found()
  defp refusal(:not_found), do: Rules.not_found()
  defp refusal(:ask_instead), do: {:conflict, "ask_instead", "A member asks for an agent: an owner approves it."}
  defp refusal(:owner_adds), do: {:conflict, "owner_adds", "An owner adds their own agent: no request needed."}
  defp refusal(:has_agent), do: {:conflict, "has_agent", "You have an agent: remove it first."}
  defp refusal(:request_open), do: {:conflict, "request_open", "You have asked already: an owner will answer."}
  defp refusal(:answered), do: {:conflict, "answered", "That request was answered already."}
  defp refusal(:not_approved), do: {:conflict, "not_approved", "No approved request to reveal."}

  defp refusal(:approver_gone),
    do: {:conflict, "approver_gone", "The owner who approved it is no longer one: ask again."}

  defp refusal(:no_role), do: Rules.not_found()
  defp refusal(:already), do: {:conflict, "already", "That agent has this thread already."}

  defp refusal(:no_builder),
    do: invalid("Only a thread whose starter has an agent of their own moves to that agent.")

  defp refusal(:over_budget),
    do: {:limited, "agent_budget", "That's enough agents for one day. Try again tomorrow.", 3600}

  # ---------- JSON ----------

  defp agent_json(nil, _now_ms), do: nil

  defp agent_json(a, now_ms) do
    object([
      {"id", a.id},
      {"name", a.name},
      {"online", Rules.online?(a.seen_ms, now_ms)},
      {"last_seen_ms", a.seen_ms},
      {"threads", a.threads}
    ])
  end

  defp listed_json(a, now_ms) do
    object([
      {"id", a.id},
      {"name", a.name},
      {"person", named(a.user_id)},
      {"active", a.active},
      {"online", Rules.online?(a.seen_ms, now_ms)},
      {"last_seen_ms", a.seen_ms},
      {"threads", a.threads}
    ])
  end

  defp request_json(nil), do: nil

  defp request_json(r) do
    object([
      {"id", r.id},
      {"state", r.state},
      {"user", named(r.user_id)},
      {"at_ms", r.at_ms},
      {"decided_by", named(r.decided_by)}
    ])
  end

  defp named(nil), do: nil
  defp named(id), do: object([{"id", id}, {"name", Store.name(id) || "Someone"}])
end
