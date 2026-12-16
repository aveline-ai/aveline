defmodule Aveline.Agents.BuilderRules do
  @moduledoc """
  Pure: data in, data out. Builder agents and "My agent" (the v2 brief,
  "Agents and approval"; lifted from the Workshop's `Workshop.Agents` and
  `Workshop.Handlers.MyAgent`), the one place it is decided:

    * **one builder a person a workspace**, working for that person;
    * **an owner adds their own** at once; **a member asks**, and any owner
      approves or declines; an approval is good for a day, and the key is
      minted only when the member reveals it (re-checked then: still
      approved, its approver still an owner, the member still in);
    * **revoked** by its person or by any owner; and by the person's
      removal from (or departure from) the workspace. A demotion changes
      nothing: an owner's builder and a member's have the same powers;
    * **a thread** a person starts is owned by their builder while their
      routing choice says so (`route/3`); its starter or an owner may move
      it between the starter's builder and the deployer; never to anyone
      else's;
    * **a few a day**: three adds and three requests an account a
      workspace (`within_day/2`).

  What each kind of agent may call is `Aveline.Agents.Rules.gate/2`.
  """

  @type role :: :owner | :member
  @type refusal ::
          :owners_only
          | :ask_instead
          | :owner_adds
          | :has_agent
          | :request_open
          | :answered
          | :not_approved
          | :approver_gone
          | :no_role
          | :not_found
          | :already
          | :no_builder
          | :over_budget

  @typedoc "A request's state (`agent_requests.state`)."
  @type request_state :: :pending | :approved | :declined | :revealed | :void

  @typedoc "An owner's answer to a request."
  @type answer :: :approved | :declined

  @typedoc "Where a person's new threads go (`route/3`), and where a move sends a thread."
  @type route :: :auto | :mine | :main
  @type move_to :: :mine | :main

  @adds_per_day 3
  @requests_per_day 3
  @approval_hours 24

  @doc "Builders one account may add (its own, or a revealed request) a day, and requests a member may file."
  @spec per_day() :: %{adds: pos_integer(), requests: pos_integer()}
  def per_day, do: %{adds: @adds_per_day, requests: @requests_per_day}

  @doc "How long an approval waits for its member to reveal it."
  @spec approval_hours() :: pos_integer()
  def approval_hours, do: @approval_hours

  @doc "Whether an account that did `done` of a thing today may do one more of `most`."
  @spec within_day(non_neg_integer(), pos_integer()) :: :ok | {:error, :over_budget}
  def within_day(done, most) when done < most, do: :ok
  def within_day(_done, _most), do: {:error, :over_budget}

  @doc "`POST agents/mine`: an owner adds their own builder; a member asks instead."
  @spec add(role(), boolean()) :: :mint | {:error, refusal()}
  def add(:owner, false), do: :mint
  def add(:owner, true), do: {:error, :has_agent}
  def add(:member, _has_agent), do: {:error, :ask_instead}

  @doc "`POST agents/requests`: a member with no builder and no open request asks."
  @spec ask(role(), boolean(), boolean()) :: :file | {:error, refusal()}
  def ask(:owner, _has_agent, _open), do: {:error, :owner_adds}
  def ask(:member, true, _open), do: {:error, :has_agent}
  def ask(:member, false, true), do: {:error, :request_open}
  def ask(:member, false, false), do: :file

  @doc "An owner answers a request, once (`state` its state now)."
  @spec answer(role(), request_state()) :: :answer | {:error, refusal()}
  def answer(:member, _state), do: {:error, :owners_only}
  def answer(:owner, :pending), do: :answer
  def answer(:owner, :approved), do: {:error, :answered}
  def answer(:owner, :declined), do: {:error, :answered}
  def answer(:owner, :revealed), do: {:error, :answered}
  def answer(:owner, :void), do: {:error, :answered}

  @typedoc "What a reveal reads, under the request's row lock."
  @type reveal_facts :: %{
          approved: boolean(),
          approver_role: role() | nil,
          member_role: role() | nil,
          has_agent: boolean()
        }

  @doc """
  A member reveals their approved request: minted now, only while it is
  approved (within its day), its approver is an owner now, the member
  holds a role now, and has no builder. An approver no longer an owner
  voids the approval (`:approver_gone`: ask again).
  """
  @spec reveal(reveal_facts()) :: :mint | {:error, refusal()}
  def reveal(%{approved: false}), do: {:error, :not_approved}
  def reveal(%{approved: true, member_role: nil}), do: {:error, :no_role}
  def reveal(%{approved: true, approver_role: approver}) when approver != :owner, do: {:error, :approver_gone}
  def reveal(%{approved: true, has_agent: true}), do: {:error, :has_agent}
  def reveal(%{approved: true, approver_role: :owner, has_agent: false}), do: :mint

  @doc "Who may revoke a builder: its own person, or any owner."
  @spec revoke(String.t(), role(), String.t() | nil) :: :revoke | {:error, refusal()}
  def revoke(actor_id, _role, actor_id), do: :revoke
  def revoke(_actor_id, :owner, _agent_person), do: :revoke
  def revoke(_actor_id, :member, _agent_person), do: {:error, :owners_only}

  @typedoc "A thread as a move reads it."
  @type thread_facts :: %{
          created_by: String.t() | nil,
          agent_id: pos_integer() | nil,
          starter_builder: pos_integer() | nil
        }

  @doc """
  Move a thread `to` `:mine` (its starter's builder) or `:main` (the
  deployer): its starter or an owner; never to anyone else's builder.
  `{:ok, agent_id}` (nil: the deployer).
  """
  @spec move(String.t(), role(), thread_facts(), move_to()) :: {:ok, pos_integer() | nil} | {:error, refusal()}
  def move(actor_id, role, %{created_by: starter} = thread, to) do
    if role == :owner or (starter != nil and starter == actor_id),
      do: target(thread, to),
      else: {:error, :not_found}
  end

  defp target(%{agent_id: nil}, :main), do: {:error, :already}
  defp target(%{agent_id: _}, :main), do: {:ok, nil}
  defp target(%{starter_builder: nil}, :mine), do: {:error, :no_builder}
  defp target(%{starter_builder: id, agent_id: id}, :mine), do: {:error, :already}
  defp target(%{starter_builder: id}, :mine), do: {:ok, id}

  @doc "Every request state there is."
  @spec request_states() :: [request_state()]
  def request_states, do: [:pending, :approved, :declined, :revealed, :void]

  @doc "A stored request state, read back: only the five the table holds."
  @spec request_state!(String.t()) :: request_state()
  def request_state!("pending"), do: :pending
  def request_state!("approved"), do: :approved
  def request_state!("declined"), do: :declined
  def request_state!("revealed"), do: :revealed
  def request_state!("void"), do: :void

  @doc "A routing choice in a request (`{route}`): one of `routes/0`, else not a request."
  @spec parse_route(term()) :: {:ok, route()} | {:error, :not_a_request}
  def parse_route(%{"route" => "auto"}), do: {:ok, :auto}
  def parse_route(%{"route" => "mine"}), do: {:ok, :mine}
  def parse_route(%{"route" => "main"}), do: {:ok, :main}
  def parse_route(_body), do: {:error, :not_a_request}

  @doc "Where a move sends a thread (`{to}`): mine or main, else not a request."
  @spec parse_move_to(term()) :: {:ok, move_to()} | {:error, :not_a_request}
  def parse_move_to(%{"to" => "mine"}), do: {:ok, :mine}
  def parse_move_to(%{"to" => "main"}), do: {:ok, :main}
  def parse_move_to(_body), do: {:error, :not_a_request}

  @doc "The routing choices a person may make for the threads they start."
  @spec routes() :: [String.t()]
  def routes, do: ~w(auto mine main)

  @doc """
  Which agent owns a thread a person starts: their builder's id, or nil
  for the deployer. No builder: the deployer; `main`: the deployer;
  `mine`: the builder; `auto`: the builder while it is online.
  """
  @spec route(String.t(), pos_integer() | nil, boolean()) :: pos_integer() | nil
  def route(_pref, nil, _online?), do: nil
  def route("main", _builder, _online?), do: nil
  def route("mine", builder, _online?), do: builder
  def route("auto", builder, true), do: builder
  def route("auto", _builder, false), do: nil

  @doc """
  What a role change does to the person's builder here: removed or gone,
  it is revoked; promoted or demoted, it stays (the same powers either way).
  """
  @spec after_role_change(:leave | :remove | :promote | :demote | :unchanged) :: :revoke | :keep
  def after_role_change(:leave), do: :revoke
  def after_role_change(:remove), do: :revoke
  def after_role_change(:promote), do: :keep
  def after_role_change(:demote), do: :keep
  def after_role_change(:unchanged), do: :keep

  @doc """
  Which agent events a person's bell shows: every event someone else
  caused, for an owner; for anyone, the events about them someone else
  caused (their request answered, their agent removed).
  """
  @spec sees_event?(role(), String.t(), %{actor_id: String.t() | nil, subject_id: String.t() | nil}) :: boolean()
  def sees_event?(_role, me, %{actor_id: me}), do: false
  def sees_event?(:owner, _me, _event), do: true
  def sees_event?(:member, me, %{subject_id: subject}), do: subject == me

  @doc "An agent event's line, as the bell says it."
  @spec event_line(String.t(), String.t() | nil, String.t() | nil) :: String.t()
  def event_line("added", actor, subject) when actor == subject, do: "#{actor || "Someone"} added their agent"
  def event_line("added", _actor, subject), do: "#{subject || "Someone"}'s agent was added"
  def event_line("requested", actor, _subject), do: "#{actor || "Someone"} asked for an agent"
  def event_line("approved", actor, subject), do: "#{actor || "Someone"} approved #{subject || "someone"}'s agent"
  def event_line("declined", actor, subject), do: "#{actor || "Someone"} declined #{subject || "someone"}'s agent"
  def event_line("removed", me, me) when is_binary(me), do: "#{me} removed their agent"
  def event_line("removed", actor, subject), do: "#{actor || "Someone"} removed #{subject || "someone"}'s agent"
end
