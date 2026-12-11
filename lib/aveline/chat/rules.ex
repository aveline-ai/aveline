defmodule Aveline.Chat.Rules do
  @moduledoc """
  Pure: data in, data out. What the chat allows (lifted from the
  Workshop's `Workshop.Rules`; docs/api.md): what a message, a title, a
  quick reply and a status may hold, the budgets, how long a status
  lasts, whom a message tags and which threads it references. Who may
  enter is the workspace door's (`Aveline.Workspaces.Rules.door/2`), and
  the reader's role arrives as `Aveline.Chat.Member`; the doors ask here
  and `Aveline.Chat.Store` does the IO.
  """

  alias Aveline.Chat.Text

  @doc "The longest message, in characters."
  @spec max_text() :: pos_integer()
  def max_text, do: 8000
  @doc "The most bytes a message may take (graphemes can be many bytes)."
  @spec max_text_bytes() :: pos_integer()
  def max_text_bytes, do: 32_000
  @doc "The longest title, in characters."
  @spec max_title() :: pos_integer()
  def max_title, do: 80
  @doc "A title made from a first message is cut to this many characters."
  @spec auto_title() :: pos_integer()
  def auto_title, do: 48
  @spec max_replies() :: pos_integer()
  def max_replies, do: 4
  @spec max_reply() :: pos_integer()
  def max_reply, do: 40
  @spec max_card_title() :: pos_integer()
  def max_card_title, do: 120
  @spec max_ref() :: pos_integer()
  def max_ref, do: 64
  @spec max_status() :: pos_integer()
  def max_status, do: 120
  @doc "A status not said again for this long is gone (fifteen minutes)."
  @spec status_ttl_ms() :: pos_integer()
  def status_ttl_ms, do: 900_000

  @doc """
  The states a status may say. `idle` clears it. `building` is the work
  being done for the thread now; `queued` is work taken on but held
  behind other work (its words say behind what): it does not expire.
  """
  @spec states() :: [String.t()]
  def states, do: ~w(idle thinking building gate deploying waiting queued)
  @doc "Images on a person's message."
  @spec max_images() :: pos_integer()
  def max_images, do: 4
  @doc "Images on one of the agent's messages or cards (under a person's bytes)."
  @spec max_agent_images() :: pos_integer()
  def max_agent_images, do: 10
  @spec max_image_bytes() :: pos_integer()
  def max_image_bytes, do: 6_000_000

  @doc """
  The most one message's images may weigh together, a person's or the
  agent's: four at their largest, inside the 25 MB a multipart body may be
  (`Workshop.Web.Body`).
  """
  @spec max_message_image_bytes() :: pos_integer()
  def max_message_image_bytes, do: 24_000_000

  @spec empty_message() :: String.t()
  def empty_message, do: "Say something."
  @spec long_message() :: String.t()
  def long_message, do: "Keep it under 8,000 characters."
  @spec not_found_message() :: String.t()
  def not_found_message, do: "Not found"
  @spec withdrawn_message() :: String.t()
  def withdrawn_message, do: "That card was withdrawn."

  @doc """
  The one answer for anybody the Workshop does not exist for, and for
  anything in it that is not there: the same as an unknown address.
  """
  @spec not_found() :: {:not_found, String.t()}
  def not_found, do: {:not_found, not_found_message()}

  @doc """
  The largest number a cursor or an id from a request may be (2^62): an id
  is a bigint and a cursor becomes a timestamp, and a number past either
  would be a 500, not a "nothing there".
  """
  @spec max_number() :: pos_integer()
  def max_number, do: 4_611_686_018_427_387_904

  @doc """
  A whole number from a request, at most `max_number/0`; anything else
  (words, a negative number, a number past the bound) is :error.
  """
  @spec parse_bounded(term()) :: {:ok, non_neg_integer()} | :error
  def parse_bounded(raw) when is_binary(raw) do
    case {Text.length(raw) <= 19, Text.parse_int(raw)} do
      {true, {:ok, n}} when n >= 0 and n <= 4_611_686_018_427_387_904 -> {:ok, n}
      _ -> :error
    end
  end

  def parse_bounded(_), do: :error

  @doc "A role as stored, or nil for anything else."
  @spec role_from_string(term()) :: String.t() | nil
  def role_from_string("owner"), do: "owner"
  def role_from_string("member"), do: "member"
  def role_from_string(_), do: nil

  @doc """
  The chips over the composer, by role: `{:send, words}` sends the words
  as the reader's message, `{:attach, label}` opens the image picker.
  """
  @spec shortcuts(Aveline.Workspaces.Rules.role()) :: [{:send | :attach, String.t()}]
  def shortcuts(:owner) do
    [
      {:send, "Status?"},
      # Words can ask for cards; only a tap on a card approves.
      {:send, "What's ready?"},
      {:send, "Show me stills"},
      {:send, "Mock it first"},
      {:attach, "New nit"}
    ]
  end

  def shortcuts(:member),
    do: [{:send, "Status?"}, {:send, "Show me stills"}, {:attach, "New nit"}]

  @doc "What one account may send a day: messages, and image bytes."
  @spec day_messages() :: pos_integer()
  def day_messages, do: 2000
  @spec day_bytes() :: pos_integer()
  def day_bytes, do: 200_000_000
  @doc "Every image one workspace stores, together."
  @spec total_bytes() :: pos_integer()
  def total_bytes, do: 2_000_000_000

  @spec day_full_message() :: String.t()
  def day_full_message, do: "That's a lot for one day. Try again tomorrow."

  @spec store_full_message() :: String.t()
  def store_full_message,
    do: "This workspace is out of room for images. Ask an owner to clear some."

  @doc """
  The budgets, counted in Postgres (the same on every machine): one more
  message carrying `bytes` of images fits the account's day and the
  Workshop's store, or the sentence that says which does not.
  `usage` is `%{day_messages, day_bytes, total_bytes}`.
  """
  @spec budget(
          %{day_messages: non_neg_integer(), day_bytes: non_neg_integer(), total_bytes: non_neg_integer()},
          non_neg_integer()
        ) :: :ok | {:error, String.t()}
  def budget(usage, bytes) do
    day_over =
      usage.day_messages + 1 > day_messages() or usage.day_bytes + bytes > day_bytes()

    store_over = bytes > 0 and usage.total_bytes + bytes > total_bytes()

    cond do
      day_over -> {:error, day_full_message()}
      store_over -> {:error, store_full_message()}
      true -> :ok
    end
  end

  @doc "Who may rename or archive a thread: whoever made it, and every owner."
  @spec may_manage?(String.t(), Aveline.Workspaces.Rules.role(), String.t() | nil) :: boolean()
  def may_manage?(user_id, role, created_by) do
    role == :owner or (created_by != nil and created_by == user_id)
  end

  @doc """
  A message's words, trimmed of surrounding blank lines and spaces: may be
  empty only when `may_be_empty?` (images carry it); never longer than
  `max_text/0`, never a NUL (Postgres text refuses it). Line breaks are
  `\\n` whatever the door sent (`newlines/1`: a multipart form's CRLF).
  """
  @spec check_text(String.t(), boolean()) :: {:ok, String.t()} | {:error, String.t()}
  def check_text(text, may_be_empty?) do
    trimmed = text |> newlines() |> Text.trim()
    n = Text.length(trimmed)

    cond do
      n == 0 and not may_be_empty? -> {:error, empty_message()}
      n > max_text() -> {:error, long_message()}
      byte_size(trimmed) > max_text_bytes() -> {:error, long_message()}
      Text.contains?(trimmed, <<0>>) -> {:error, empty_message()}
      true -> {:ok, trimmed}
    end
  end

  @doc """
  Line breaks as one character: a multipart form (a browser's, curl's)
  sends CRLF, JSON usually LF. Matched on grapheme clusters, so a lone CR
  directly before a CRLF stays as written.
  """
  @spec newlines(String.t()) :: String.t()
  def newlines(text), do: text |> Text.replace("\r\n", "\n") |> Text.replace("\r", "\n")

  @doc """
  One line, trimmed and cut: what a title, a reply or a status holds.
  Newlines, tabs and NUL become spaces.
  """
  @spec one_line(String.t(), non_neg_integer()) :: String.t()
  def one_line(text, limit) do
    text
    |> Text.graphemes()
    |> Enum.map(fn
      g when g in ["\n", "\r", "\t", "\r\n", <<0>>] -> " "
      g -> g
    end)
    |> Enum.join()
    |> Text.trim()
    |> Text.slice(0, limit)
    |> Text.trim()
  end

  @doc """
  A title as typed: one line of at most `max_title/0`; empty is nil, and so
  is a name kept for correction threads (`reserved_title?/1`).
  """
  @spec check_title(String.t()) :: String.t() | nil
  def check_title(title) do
    case one_line(title, max_title()) do
      "" -> nil
      t -> if reserved_title?(t), do: nil, else: t
    end
  end

  @doc """
  Whether a title is `wrong-<number>` (any case, trimmed): the name the
  server gives a correction thread (docs/workshop.md, "The correction
  flow"), kept for them, so no agent or person can make a thread pass for
  one. Only the store names a thread so.
  """
  @spec reserved_title?(term()) :: boolean()
  def reserved_title?(title) when is_binary(title),
    do: Regex.match?(~r/\Awrong-\d+\z/i, Text.trim(title))

  def reserved_title?(_), do: false

  @doc "Why a rename's title is refused: a kept name, or no words."
  @spec title_refusal(String.t()) :: String.t()
  def title_refusal(title) do
    if reserved_title?(title),
      do: "wrong-<number> is kept for correction threads.",
      else: "Give it a name."
  end

  @doc """
  The title a thread takes from its first message: its first line, cut at
  a word to `auto_title/0` characters with an ellipsis; "New thread" when
  it has no words (images only).
  """
  @spec title_from(String.t()) :: String.t()
  def title_from(text) do
    first =
      text
      |> Text.trim()
      |> Text.split("\n")
      |> List.first("")
      |> one_line(max_title())

    n = Text.length(first)

    cond do
      n == 0 or reserved_title?(first) ->
        "New thread"

      n <= auto_title() ->
        first

      true ->
        cut = Text.slice(first, 0, auto_title())

        at_word =
          case cut |> Text.split(" ") |> Enum.reverse() do
            [_ | rest] when rest != [] -> rest |> Enum.reverse() |> Enum.join(" ")
            _ -> cut
          end

        Text.trim(at_word) <> "…"
    end
  end

  @doc """
  The agent's quick replies: at most four, each one line of 1 to 40
  characters; any other list is refused whole.
  """
  @spec check_replies([String.t()]) :: {:ok, [String.t()]} | {:error, String.t()}
  def check_replies(replies) do
    cleaned = Enum.map(replies, &one_line(&1, max_reply() + 1))

    cond do
      length(replies) > max_replies() ->
        {:error, "At most 4 replies."}

      Enum.all?(cleaned, fn r -> Text.length(r) >= 1 and Text.length(r) <= max_reply() end) ->
        {:ok, cleaned}

      true ->
        {:error, "A reply is 1 to 40 characters."}
    end
  end

  @ref_chars "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:/#@"

  @doc """
  A card's `ref`: 1 to 64 of letters, digits and `-_.:/#@`, or exactly
  `deploy-` or `merge-` and a full commit id, 40 or 64 lowercase hex
  (docs/workshop.md, "Approvals"). Those two shapes with a SHA-256 commit
  (70 and 71 characters) are the only refs over 64.
  """
  @spec check_ref(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_ref(ref) do
    if ref_chars?(ref, max_ref()) or commit_ref?(ref),
      do: {:ok, ref},
      else: {:error, "A ref is 1 to 64 letters, digits or -_.:/#@, or deploy- or merge- and a full commit."}
  end

  defp commit_ref?(ref) when is_binary(ref),
    do: Regex.match?(~r/\A(?:deploy|merge)-(?:[0-9a-f]{40}|[0-9a-f]{64})\z/, ref)

  defp commit_ref?(_ref), do: false

  @doc "The longest ref a handover may carry (a pull request and a full SHA-256 commit fit)."
  @spec max_handover_ref() :: pos_integer()
  def max_handover_ref, do: 120

  @doc "A handover's `ref`: 1 to 120 of letters, digits and `-_.:/#@`."
  @spec check_handover_ref(term()) :: {:ok, String.t()} | {:error, String.t()}
  def check_handover_ref(ref) do
    if ref_chars?(ref, max_handover_ref()),
      do: {:ok, ref},
      else: {:error, "A handover's ref is 1 to 120 letters, digits or -_.:/#@."}
  end

  defp ref_chars?(ref, most) when is_binary(ref) do
    len = Text.length(ref)

    len >= 1 and len <= most and
      Enum.all?(Text.graphemes(ref), &Text.contains?(@ref_chars, &1))
  end

  defp ref_chars?(_ref, _most), do: false

  @doc """
  A status as the agent sends it: a known state and a line, as
  `%{state, text, at_ms}`; `idle` is nil (the line goes).
  """
  @spec check_status(String.t(), String.t(), integer()) :: {:ok, map() | nil} | {:error, String.t()}
  def check_status(state, text, now_ms) do
    cond do
      state not in states() ->
        {:error, "A state is one of idle, thinking, building, gate, deploying, waiting, queued."}

      state == "idle" ->
        {:ok, nil}

      true ->
        {:ok, %{state: state, text: one_line(text, max_status()), at_ms: now_ms}}
    end
  end

  @doc """
  Whom a message tags (docs/workshop.md, "Asides"): `@` followed by the
  name of one of `people` (`[{user_id, name}]`, the current role-holders),
  matched without regard to case, the longest name first (a name may hold
  spaces: "@Ann Lee" is Ann Lee before Ann). The `@` starts the text or
  follows a character that is not a letter, digit or `_` (so `a@b.c` tags
  nobody), and the name ends the text or is followed by one that is not
  (so `@Annie` is not Ann). Anything else after an `@` is plain text.

  `[{user_id, written}]`, each person once, in the order first tagged;
  `written` is the tag as it stands in the text (`"@ann"`). Tagging
  yourself is a tag (the message is an aside); it notifies nobody.
  """
  @spec tags(String.t(), [{String.t() | nil, String.t() | nil}]) :: [{String.t(), String.t()}]
  def tags(text, people) when is_binary(text) do
    names =
      people
      |> Enum.reject(fn {id, name} -> id in [nil, ""] or name in [nil, ""] end)
      |> Enum.map(fn {id, name} -> {id, Text.lowercase(name), Text.length(name)} end)
      |> Enum.sort_by(fn {_, _, n} -> -n end)

    if names == [] do
      []
    else
      ~r/(?<![\p{L}\p{N}_])@/u
      |> Regex.scan(text, return: :index)
      |> Enum.flat_map(fn [{at, 1}] ->
        rest = binary_part(text, at + 1, byte_size(text) - at - 1)
        tag_at(rest, names)
      end)
      |> Enum.uniq_by(fn {id, _} -> id end)
    end
  end

  defp tag_at(rest, names) do
    Enum.find_value(names, [], fn {id, lower, n} ->
      said = Text.slice(rest, 0, n)

      if Text.lowercase(said) == lower and not word_char?(Text.slice(rest, n, 1)),
        do: [{id, "@" <> said}]
    end)
  end

  defp word_char?(""), do: false
  defp word_char?(g), do: Regex.match?(~r/^[\p{L}\p{N}_]/u, g)

  @doc "The most thread references one message resolves."
  @spec max_refs() :: pos_integer()
  def max_refs, do: 20

  @doc """
  The threads a message's words reference (docs/workshop.md, "Thread
  references"): `#` and a thread's id, as digits without a leading zero
  (`#12`). The `#` starts the text or follows a character that is not a
  letter, digit or `_`, and the digits end the text or are followed by one
  that is not (so `a#12` and `#12b` are plain text, as are `#0`, `#012`
  and a number past `max_number/0`). The ids, each once, in the order
  first written, at most `max_refs/0`. Whether a thread by that id exists
  is the store's to say; a reference is never a tag, an aside or a note.
  """
  @spec refs(term()) :: [pos_integer()]
  def refs(text) when is_binary(text) do
    ~r/(?<![\p{L}\p{N}_])#([1-9][0-9]{0,18})(?![\p{L}\p{N}_])/u
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.flat_map(fn [digits] ->
      case parse_bounded(digits) do
        {:ok, id} -> [id]
        :error -> []
      end
    end)
    |> Enum.uniq()
    |> Enum.take(max_refs())
  end

  def refs(_), do: []

  @doc """
  The docs, views and saved queries a text references (docs/workshop.md,
  "Docs in the chat"): `#doc:<slug>`, `#view:<slug>` and `#query:<name>`,
  the `#` where a thread reference's may stand (the start of the text, or
  after a character that is not a letter, digit or `_`), the slug in
  lowercase letters, digits and hyphens, ending where those do (a
  trailing hyphen is not the slug's). `[{kind, key}]` (`kind`: "doc",
  "view" or "query"), each once, in the order first written, at most
  `max_refs/0`. Whether each exists is the store's to say.
  """
  @spec links(term()) :: [{String.t(), String.t()}]
  def links(text) when is_binary(text) do
    ~r/(?<![\p{L}\p{N}_])#(doc|view|query):([a-z0-9]+(?:-[a-z0-9]+)*)(?![\p{L}\p{N}_])/u
    |> Regex.scan(text, capture: :all_but_first)
    |> Enum.map(fn [kind, key] -> {kind, key} end)
    |> Enum.filter(fn {_, key} -> String.length(key) <= 60 end)
    |> Enum.uniq()
    |> Enum.take(max_refs())
  end

  def links(_), do: []

  @doc "The most charts one message draws (docs/workshop.md, \"A chart in a message\")."
  @spec max_charts() :: pos_integer()
  def max_charts, do: 3

  @doc """
  Words for a one-line preview (a list's, the bell's, Telegram's): each
  fenced `chart` block as `[chart: <query>]` (its `query:` line's name),
  never the fence; each `#doc:`, `#view:` or `#query:` reference as its
  title when `titles` (`%{{kind, key} => title}`) has it, else its bare
  slug, never the raw reference.
  """
  @spec preview_words(term(), map()) :: term()
  def preview_words(text, titles \\ %{})

  def preview_words(text, titles) when is_binary(text) do
    text
    |> charts_as_labels()
    |> then(
      &Regex.replace(
        ~r/(?<![\p{L}\p{N}_])#(doc|view|query):([a-z0-9]+(?:-[a-z0-9]+)*)(?![\p{L}\p{N}_])/u,
        &1,
        fn _, kind, key -> Map.get(titles, {kind, key}, key) end
      )
    )
  end

  def preview_words(other, _), do: other

  defp charts_as_labels(text) do
    Regex.replace(~r/```chart[ \t]*\n(.*?)(?:\n```|\z)/s, text, fn _, block ->
      name =
        case Regex.run(~r/^\s*query:\s*([a-z][a-z0-9-]{0,39})\s*$/m, block) do
          [_, n] -> n
          _ -> "?"
        end

      "[chart: " <> name <> "]"
    end)
  end

  @reactions [
    {"up", "\u{1F44D}", "Thumbs up"},
    {"down", "\u{1F44E}", "Thumbs down"},
    {"laugh", "\u{1F602}", "Laughing"},
    {"heart", "\u{2764}\u{FE0F}", "Heart"},
    {"fire", "\u{1F525}", "Fire"},
    {"eyes", "\u{1F440}", "Eyes"},
    {"skull", "\u{1F480}", "Skull"}
  ]

  @doc """
  The reactions a person may leave on a message, in the order they are
  shown: `[{key, glyph, label}]`. The one definition of the set (stored by
  `key`; the glyphs travel to the client on the thread's answer). The
  glyphs are written as escapes, so no source file carries a pictograph.
  """
  @spec reactions() :: [{String.t(), String.t(), String.t()}]
  def reactions, do: @reactions

  @doc "Whether `key` names one of `reactions/0`."
  @spec reaction?(term()) :: boolean()
  def reaction?(key), do: Enum.any?(@reactions, fn {k, _, _} -> k == key end)

  @doc "The kinds of message a reaction may go on: a text (a person's or the agent's) and a card."
  @spec reactable?(term()) :: boolean()
  def reactable?(kind), do: kind in ["text", "approval"]

  @doc "The title a thread takes when its first message is an aside: never its words (the agent may later read the title)."
  @spec aside_title() :: String.t()
  def aside_title, do: "Aside"

  @doc """
  The status to show at `now_ms`: nil once older than fifteen minutes,
  but `queued`, which stays until the agent says otherwise (or the thread
  is archived): a queue can be long.
  """
  @spec live_status(map() | nil, integer()) :: map() | nil
  def live_status(%{state: "queued"} = status, _now_ms), do: status

  def live_status(%{state: state, at_ms: at_ms} = status, now_ms)
      when now_ms - at_ms < 900_000 and state != "idle",
      do: status

  def live_status(_status, _now_ms), do: nil

  @doc """
  How recently an agent's loop must have checked in to be online: sixty
  seconds (the Workshop's default `online_window_s`).
  """
  @spec online_window_ms() :: pos_integer()
  def online_window_ms, do: 60_000

  @doc "Online at `now_ms`: seen within the window."
  @spec online?(integer() | nil, integer()) :: boolean()
  def online?(nil, _now_ms), do: false
  def online?(seen_ms, now_ms) when is_integer(seen_ms), do: now_ms - seen_ms < online_window_ms()

  @controls ~r/[\x{0000}-\x{001F}\x{007F}-\x{009F}\x{2028}\x{2029}\x{200E}\x{200F}\x{202A}-\x{202E}\x{2066}-\x{2069}]/u

  @doc """
  One line of plain text, `what` naming it in the sentence (lifted from
  the Workshop's `Workshop.Docs.check_line/3`: a form's header and
  options, a grid's names): trimmed, not empty, one line, no control
  character, separator or bidirectional mark, at most `max` characters.
  """
  @spec check_line(String.t(), pos_integer(), String.t()) :: {:ok, String.t()} | {:error, String.t()}
  def check_line(raw, max, what) when is_binary(raw) do
    words = raw |> newlines() |> Text.trim()

    cond do
      words == "" ->
        {:error, what <> " cannot be empty."}

      String.contains?(words, "\n") ->
        {:error, what <> " is one line."}

      Text.contains?(words, <<0>>) ->
        {:error, "Plain text only."}

      not String.valid?(words) or Regex.match?(@controls, words) ->
        {:error, what <> " is plain text on one line: no tabs or control characters."}

      Text.length(words) > max ->
        {:error, what <> " is #{max} characters at most."}

      true ->
        {:ok, words}
    end
  end
end
