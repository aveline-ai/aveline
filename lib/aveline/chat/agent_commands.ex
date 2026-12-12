defmodule Aveline.Chat.AgentCommands do
  @moduledoc """
  Pure: data in, data out. The parse and decide steps of the agents' chat
  doors (`Aveline.Chat.AgentDoors`; docs/api.md, docs/agents.md): which
  kind of agent may use a door and write in a thread, a request's body as
  a typed command or a reason (`Aveline.Chat.Refusal`), and the budget an
  agent's images meet. The door loads, writes and renders.

      POST agent/messages
        parse_post/1 -> load the thread (scoped; an agent's view) -> owns/2
        -> post_kind/1 -> images (`Aveline.Chat.Uploads`) -> the grid's layout
        -> the words and replies -> the store's room (load, store_budget/2) -> write -> render
  """

  alias Aveline.Chat.Facts.{Actor, Thread}
  alias Aveline.Chat.{Rules, Uploads}

  @type refusal :: Aveline.Chat.Refusal.t()

  defmodule Post do
    @moduledoc "An agent's message as sent: a thread (nil: a new one), a title for a new one, words, quick replies, a kind word."
    @enforce_keys [:thread_id, :title, :text, :replies, :kind]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            thread_id: non_neg_integer() | nil,
            title: String.t() | nil,
            text: String.t(),
            replies: [String.t()],
            kind: String.t()
          }
  end

  defmodule SetStatus do
    @moduledoc "A status as sent: the thread, the state's word and its line."
    @enforce_keys [:thread_id, :state, :text]
    defstruct @enforce_keys

    @type t :: %__MODULE__{thread_id: integer(), state: String.t(), text: String.t()}
  end

  defmodule Handover do
    @moduledoc "A builder's handover as sent: the thread, the ref of the work, the words."
    @enforce_keys [:thread_id, :ref, :text]
    defstruct @enforce_keys

    @type t :: %__MODULE__{thread_id: integer(), ref: String.t(), text: String.t()}
  end

  defmodule InboxRead do
    @moduledoc "An inbox read: lines after `after`, waiting up to `wait_s` seconds when there are none."
    @enforce_keys [:after, :wait_s]
    defstruct @enforce_keys

    @type t :: %__MODULE__{after: non_neg_integer(), wait_s: non_neg_integer()}
  end

  @doc "The longest an inbox read waits, in seconds."
  @spec max_wait_s() :: pos_integer()
  def max_wait_s, do: 25

  # ---------- Who may ----------

  @doc "`:ok` for the deployer; a builder is refused (403)."
  @spec deployer_only(Actor.t()) :: :ok | {:error, :deployer_only}
  def deployer_only(%Actor{kind: :deployer}), do: :ok
  def deployer_only(%Actor{kind: :builder}), do: {:error, :deployer_only}

  @doc "`:ok` for a builder; the deployer is refused (403)."
  @spec builder_only(Actor.t()) :: :ok | {:error, :builder_only}
  def builder_only(%Actor{kind: :builder}), do: :ok
  def builder_only(%Actor{kind: :deployer}), do: {:error, :builder_only}

  @doc "Whether the agent may write in the thread: the deployer in any; a builder only in a thread it owns now."
  @spec owns(Actor.t(), Thread.t()) :: :ok | {:error, :not_your_thread}
  def owns(%Actor{kind: :deployer}, %Thread{}), do: :ok
  def owns(%Actor{kind: :builder, id: id}, %Thread{owner: {:builder, id}}), do: :ok
  def owns(%Actor{kind: :builder}, %Thread{}), do: {:error, :not_your_thread}

  @doc "Which builder a thread's rows name for this agent: its id, or nil for the deployer."
  @spec builder_id(Actor.t()) :: pos_integer() | nil
  def builder_id(%Actor{kind: :builder, id: id}), do: id
  def builder_id(%Actor{kind: :deployer}), do: nil

  # ---------- Parse ----------

  @doc "A whole number from a request, else `fallback`."
  @spec parse_int(term(), integer()) :: integer()
  def parse_int(raw, fallback) do
    case raw && Rules.parse_bounded(raw) do
      {:ok, n} -> n
      _ -> fallback
    end
  end

  @doc "An inbox read's `after` and `wait` (seconds, 0 to 25)."
  @spec parse_inbox(String.t() | nil, String.t() | nil) :: InboxRead.t()
  def parse_inbox(raw_after, wait) do
    %InboxRead{
      after: max(parse_int(raw_after, 0), 0),
      wait_s: parse_int(wait, 0) |> max(0) |> min(max_wait_s())
    }
  end

  @doc """
  `POST messages {thread_id | title, text, replies?, kind?}`: each field of
  its type, or not a request. A `thread_id` written as words that are not
  a number names no thread (0).
  """
  @spec parse_post(term()) :: {:ok, Post.t()} | {:error, :not_a_request}
  def parse_post(%{} = body) do
    with {:ok, thread_id} <- thread_id_field(body),
         {:ok, title} <- optional(body, "title", nil, &(is_nil(&1) or is_binary(&1))),
         {:ok, text} <- optional(body, "text", "", &is_binary/1),
         {:ok, replies} <- optional(body, "replies", [], &strings?/1),
         {:ok, kind} <- optional(body, "kind", "text", &is_binary/1) do
      {:ok, %Post{thread_id: thread_id, title: title, text: text, replies: replies, kind: kind}}
    else
      _ -> {:error, :not_a_request}
    end
  end

  def parse_post(_), do: {:error, :not_a_request}

  @doc "Whether an agent's post carries a mock grid."
  @spec grid?(term()) :: boolean()
  def grid?(body), do: is_map(body) and Map.get(body, "grid") not in [nil, ""]

  defp thread_id_field(body) do
    case Map.fetch(body, "thread_id") do
      :error -> {:ok, nil}
      {:ok, nil} -> {:ok, nil}
      {:ok, id} when is_integer(id) -> {:ok, id}
      {:ok, raw} when is_binary(raw) -> {:ok, parse_int(raw, 0)}
      _ -> :error
    end
  end

  defp optional(body, key, default, ok?) do
    case Map.fetch(body, key) do
      :error -> {:ok, default}
      {:ok, value} -> if ok?.(value), do: {:ok, value}, else: :error
    end
  end

  defp strings?(list), do: is_list(list) and Enum.all?(list, &is_binary/1)

  @doc "A post's kind: `text` or `status`."
  @spec post_kind(String.t()) :: {:ok, String.t()} | {:error, {:invalid, :kind, :unknown}}
  def post_kind("text"), do: {:ok, "text"}
  def post_kind("status"), do: {:ok, "status"}
  def post_kind(_), do: {:error, {:invalid, :kind, :unknown}}

  @doc "The title of a thread an agent starts: the one sent, else from the words."
  @spec new_thread_title(String.t() | nil, String.t()) :: String.t()
  def new_thread_title(title, text), do: (title && Rules.check_title(title)) || Rules.title_from(text)

  @doc "A form's thread id: a number, its digits, else none (0)."
  @spec form_thread_id(term()) :: integer()
  def form_thread_id(n) when is_integer(n), do: n
  def form_thread_id(raw) when is_binary(raw), do: parse_int(raw, 0)
  def form_thread_id(_), do: 0

  @doc "`PUT status {thread_id, state, text?}`: the shape, before the thread is looked up."
  @spec parse_status(term()) :: {:ok, SetStatus.t()} | {:error, :not_a_request}
  def parse_status(%{"thread_id" => id, "state" => state} = body) when is_integer(id) and is_binary(state) do
    case optional(body, "text", "", &is_binary/1) do
      {:ok, text} -> {:ok, %SetStatus{thread_id: id, state: state, text: text}}
      :error -> {:error, :not_a_request}
    end
  end

  def parse_status(_), do: {:error, :not_a_request}

  @doc "An agent's rename's body: `{title}`, one line that is not a kept name."
  @spec parse_title(term()) :: {:ok, String.t()} | {:error, refusal()}
  def parse_title(%{"title" => title}) when is_binary(title), do: Rules.rename_title(title)
  def parse_title(_), do: {:error, :not_a_request}

  @doc "`POST handover {thread_id, ref, text}`: the shape; the ref and the words are checked once the thread is the builder's (`check_handover/1`)."
  @spec parse_handover(term()) :: {:ok, Handover.t()} | {:error, {:invalid, :handover, :shape}}
  def parse_handover(%{"thread_id" => id, "ref" => ref, "text" => text})
      when is_integer(id) and is_binary(ref) and is_binary(text),
      do: {:ok, %Handover{thread_id: id, ref: ref, text: text}}

  def parse_handover(_), do: {:error, {:invalid, :handover, :shape}}

  @doc "A handover's ref and words, checked."
  @spec check_handover(Handover.t()) :: {:ok, Handover.t()} | {:error, refusal()}
  def check_handover(%Handover{} = h) do
    with {:ok, ref} <- Rules.check_handover_ref(h.ref),
         {:ok, text} <- Rules.check_text(h.text, false) do
      {:ok, %Handover{h | ref: ref, text: text}}
    end
  end

  # ---------- Budget ----------

  @doc "An agent has no day's budget: its images count against the workspace's whole store."
  @spec store_budget(map(), [Uploads.upload()]) :: :ok | {:error, Rules.over_budget()}
  def store_budget(usage, uploads), do: Rules.budget(%{usage | day_messages: 0, day_bytes: 0}, Uploads.bytes(uploads))

  @doc "The images an agent's post may carry: ten, or a grid's twenty-four."
  @spec image_cap(boolean()) :: Uploads.cap()
  def image_cap(true), do: :grid
  def image_cap(false), do: :agent
end
