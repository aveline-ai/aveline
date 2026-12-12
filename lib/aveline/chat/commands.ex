defmodule Aveline.Chat.Commands do
  @moduledoc """
  Pure: data in, data out. The parse and decide steps of the chat's
  people's doors (`Aveline.Chat.People`; docs/api.md): a request's raw
  values become typed commands here or a reason (`Aveline.Chat.Refusal`),
  and what a message, a rename, a read, a reaction or a mark on the bell
  comes to is decided here from typed facts (`Aveline.Chat.Facts`). The
  door loads what a decision reads and writes what it decides.

      POST threads, threads/:id/messages
        parse id -> load the thread -> limits (IO) -> images (`Aveline.Chat.Uploads`)
        -> parse_text/2 -> the budget's first look (load, `Rules.budget/2`)
        -> decide_post/4 (whom it tags, the new thread's title) -> write -> render
  """

  alias Aveline.Chat.Facts.{Message, Thread}
  alias Aveline.Chat.{Rules, Text, Uploads}

  @typedoc "A people's chat door's refusal (a subset of `Aveline.Chat.Refusal.t/0`)."
  @type refusal :: Aveline.Chat.Refusal.t()

  defmodule NewMessage do
    @moduledoc """
    What a person's post writes: its words, its images, whom it tags (an
    aside when anyone), and for a new thread its title and whether a
    person named it (a title typed, not taken from the words).
    """
    @enforce_keys [:text, :uploads, :tags, :aside?, :title, :named?]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            text: String.t(),
            uploads: [Uploads.upload()],
            tags: [{String.t(), String.t()}],
            aside?: boolean(),
            title: String.t(),
            named?: boolean()
          }
  end

  defmodule BellRead do
    @moduledoc "A mark on the bell: each thread read up to its moment, and the newest agent event read (nil: none)."
    @enforce_keys [:threads, :agent_event]
    defstruct @enforce_keys

    @type t :: %__MODULE__{threads: [{non_neg_integer(), integer()}], agent_event: pos_integer() | nil}
  end

  @doc "An id from the path: a whole number above zero, else not there."
  @spec parse_id(term()) :: {:ok, pos_integer()} | {:error, :not_found}
  def parse_id(raw) do
    case Rules.parse_bounded(raw) do
      {:ok, id} when id > 0 -> {:ok, id}
      _ -> {:error, :not_found}
    end
  end

  @doc """
  A field of a JSON body, of the type `ok?` accepts; anything else
  (missing, another type, a body that is not an object) is not a request.
  """
  @spec field(term(), String.t(), (term() -> boolean())) :: {:ok, term()} | {:error, :not_a_request}
  def field(%{} = body, key, ok?) do
    case Map.fetch(body, key) do
      {:ok, value} -> if ok?.(value), do: {:ok, value}, else: {:error, :not_a_request}
      :error -> {:error, :not_a_request}
    end
  end

  def field(_body, _key, _ok?), do: {:error, :not_a_request}

  # ---------- Cursors ----------

  @doc """
  A page cursor on the wire: `<order_us>_<id>` (the agent's), or
  `<pinned 0|1>_<order_us>_<id>` (a person's, whose pins lead).
  """
  @spec cursor_to_string(tuple()) :: String.t()
  def cursor_to_string({us, id}), do: "#{us}_#{id}"
  def cursor_to_string({p, us, id}), do: "#{p}_#{us}_#{id}"

  @doc "A cursor from the wire; anything else is the first page (nil)."
  @spec parse_cursor(term()) :: tuple() | nil
  def parse_cursor(raw) when is_binary(raw) do
    case Text.split(raw, "_") do
      [us, id] ->
        with {:ok, us} <- Rules.parse_bounded(us),
             {:ok, id} when id > 0 <- Rules.parse_bounded(id) do
          {us, id}
        else
          _ -> nil
        end

      [p, us, id] when p in ["0", "1"] ->
        with {:ok, us} <- Rules.parse_bounded(us),
             {:ok, id} when id > 0 <- Rules.parse_bounded(id) do
          {String.to_integer(p), us, id}
        else
          _ -> nil
        end

      _ ->
        nil
    end
  end

  def parse_cursor(_), do: nil

  @doc "A thread page's `before`: a message id, else from the newest (0)."
  @spec parse_before(term()) :: non_neg_integer()
  def parse_before(raw) do
    case raw && Rules.parse_bounded(raw) do
      {:ok, n} -> n
      _ -> 0
    end
  end

  # ---------- Who may ----------

  @doc "Rename and archive: the thread's maker or an owner; anyone else is told it is not there."
  @spec may_manage(String.t(), Aveline.Workspaces.Rules.role(), Thread.t()) :: :ok | {:error, :not_found}
  def may_manage(user_id, role, %Thread{created_by: created_by}) do
    if Rules.may_manage?(user_id, role, created_by), do: :ok, else: {:error, :not_found}
  end

  # ---------- Posting ----------

  @doc """
  The optimistic id a client sends with a message, echoed on its copy: a
  ref (`Aveline.Chat.Rules.check_ref/1`) of at most 40 bytes, else nil.
  """
  @spec clean_client_ref(term()) :: String.t() | nil
  def clean_client_ref(ref) when is_binary(ref) do
    case Rules.check_ref(ref) do
      {:ok, r} when r != "" and byte_size(r) <= 40 -> r
      _ -> nil
    end
  end

  def clean_client_ref(_), do: nil

  @doc """
  What a person's post writes, from its checked words and images, the
  title typed (nil: none) and the members now (`[{id, name}]`, whom it may
  tag). A message that tags anyone is an aside; a new thread is named by
  the title typed, else "Aside" for an aside, else from the words (a
  title from the words is a default the agent may change).
  """
  @spec decide_post(String.t(), [Uploads.upload()], String.t() | nil, [{String.t() | nil, String.t() | nil}]) ::
          NewMessage.t()
  def decide_post(text, uploads, title, people) do
    tags = Rules.tags(text, people)
    aside? = tags != []
    named = title && Rules.check_title(title)
    title_for = named || if(aside?, do: Rules.aside_title(), else: Rules.title_from(text))

    %NewMessage{text: text, uploads: uploads, tags: tags, aside?: aside?, title: title_for, named?: named != nil}
  end

  @doc "A rename's body: `{title}`, one line that is not a kept name."
  @spec parse_title(term()) :: {:ok, String.t()} | {:error, refusal()}
  def parse_title(body) do
    with {:ok, title} <- field(body, "title", &is_binary/1), do: Rules.rename_title(title)
  end

  # ---------- Reads, reactions ----------

  @doc "A read mark's body: `{message_id}`, a whole number."
  @spec parse_read(term()) :: {:ok, integer()} | {:error, :not_a_request}
  def parse_read(body), do: field(body, "message_id", &is_integer/1)

  @doc "Whether a mark moves the reader's mark (a message of the thread), or says nothing (`:skip`)."
  @spec decide_read(Thread.t(), integer()) :: :mark | :skip
  def decide_read(%Thread{last_message_id: last}, message_id) do
    if message_id > 0 and message_id <= last, do: :mark, else: :skip
  end

  @doc """
  A reaction: on a text or a card alone (any other message is not
  there), its body `{reaction}` one of `Aveline.Chat.Rules.reactions/0`.
  Asked in this order.
  """
  @spec parse_reaction(Message.t(), term()) :: {:ok, String.t()} | {:error, refusal()}
  def parse_reaction(%Message{kind: kind}, body) do
    with :ok <- reactable(kind),
         {:ok, reaction} <- field(body, "reaction", &is_binary/1) do
      if Rules.reaction?(reaction), do: {:ok, reaction}, else: {:error, {:invalid, :reaction, :unknown}}
    end
  end

  defp reactable(kind) do
    if Rules.reactable?(Atom.to_string(kind)), do: :ok, else: {:error, :not_found}
  end

  @doc "Whose bell a reaction rings: a person's text's author, never for their own reaction; nobody's on the agent's words or a card."
  @spec reaction_note(Message.t(), String.t()) :: {:note, String.t()} | :none
  def reaction_note(%Message{kind: :text, author: {:person, author}}, user_id) when author != user_id,
    do: {:note, author}

  def reaction_note(%Message{}, _user_id), do: :none

  # ---------- Forms ----------

  @doc "A form's answers' body: `{answers}` (anything else is `nil`, which the form's rules refuse)."
  @spec answers_field(term()) :: term()
  def answers_field(%{} = body), do: body["answers"]
  def answers_field(_), do: nil

  # ---------- The bell ----------

  @doc "Entries one `POST bell/read` may name."
  @spec bell_read_most() :: pos_integer()
  def bell_read_most, do: 50

  @doc "The bell's `before` (epoch ms): none is the newest (0); anything but a bounded whole number names nothing."
  @spec bell_before(String.t() | nil) :: {:ok, non_neg_integer()} | :error
  def bell_before(nil), do: {:ok, 0}
  def bell_before(raw), do: Rules.parse_bounded(raw)

  @doc """
  A mark on the bell: `{items: [{subject, at_ms}]}`, at most fifty. A
  subject that is a thread's id marks the thread; `agent:<id>` marks the
  agent events up to the newest named; any other subject is let be.
  """
  @spec parse_bell_read(term()) :: {:ok, BellRead.t()} | {:error, :not_a_request}
  def parse_bell_read(body) do
    with {:ok, items} <- field(body, "items", &(is_list(&1) and length(&1) <= bell_read_most())),
         {:ok, marks} <- bell_marks(items) do
      threads = for {subject, at_ms} <- marks, {:ok, id} <- [Rules.parse_bounded(subject)], do: {id, at_ms}

      events =
        for {"agent:" <> raw, _at_ms} <- marks, {:ok, id} <- [Rules.parse_bounded(raw)], id > 0, do: id

      {:ok, %BellRead{threads: threads, agent_event: if(events != [], do: Enum.max(events))}}
    end
  end

  defp bell_marks(items) do
    marks =
      Enum.map(items, fn
        %{"subject" => subject, "at_ms" => at_ms} when is_binary(subject) and is_integer(at_ms) -> {subject, at_ms}
        _ -> nil
      end)

    if Enum.member?(marks, nil), do: {:error, :not_a_request}, else: {:ok, marks}
  end
end
