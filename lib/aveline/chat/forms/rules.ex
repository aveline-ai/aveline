defmodule Aveline.Chat.Forms.Rules do
  @moduledoc """
  Pure: data in, data out. Questions in the chat (lifted from the
  Workshop's `Workshop.Forms`; docs/api.md, "Questions in the chat"): an
  agent asks one to ten questions at once, each with a short header, two
  to four options and always a free answer of a person's own; a person
  with a role answers the form once.

  A form rides on an agent's text message (its words a plain-text copy, so
  a client that does not know forms still reads it, and the bell, unread
  counts and Telegram treat it as the agent's message it is). Its answer
  is a person's text message (its words a plain-text summary) that reaches
  the agent's `wait` as a line of kind `form_answers`, with the person's role
  and id as any message. Neither is ever an approval: only a card is.
  """

  @doc "The most questions a form asks; options a question offers; open forms a thread holds."
  @spec max_questions() :: pos_integer()
  def max_questions, do: 10
  @spec max_open() :: pos_integer()
  def max_open, do: 3

  @doc "Forms an agent posts an hour."
  @spec per_hour() :: pos_integer()
  def per_hour, do: 20

  alias Aveline.Chat.Forms.Form
  alias Aveline.Chat.Forms.Form.{Answer, Option, Question}

  # Words an option may not be: a card's own buttons (a form is never a card).
  @card_words ["ship it", "approve", "approved", "decline", "declined"]

  # ---------- Checks ----------

  @typedoc "A form refused, as data (`Aveline.Chat.Refusal` says it)."
  @type refusal :: {:invalid, :form, Aveline.Chat.Refusal.form_reason()}
  @typedoc "Answers refused, as data."
  @type answers_refusal :: {:invalid, :answers, Aveline.Chat.Refusal.answers_reason()}

  @doc """
  An agent's form: `%{"intro" => text?, "questions" => [%{"header",
  "question", "multi"?, "options" => [%{"label", "description"?,
  "recommended"?}]}]}`. `{:ok, %Form{}}` or `{:error,
  reason}`. Headers 1 to 16 characters, questions 1 to 280, labels 1 to
  60, descriptions to 140, the intro to 280, all one line of plain text;
  2 to 4 options with distinct labels; `recommended` only on the first.
  """
  @spec check(term()) :: {:ok, Form.t()} | {:error, refusal()}
  def check(%{} = body) do
    with {:ok, intro} <- intro(body["intro"]),
         {:ok, questions} <- questions(body["questions"]) do
      {:ok, %Form{intro: intro, questions: questions}}
    end
  end

  def check(_), do: form(:shape)

  defp form(reason), do: {:error, {:invalid, :form, reason}}

  defp intro(nil), do: {:ok, nil}
  defp intro(""), do: {:ok, nil}
  defp intro(raw), do: line(raw, 280, &form({:intro, &1}))

  defp questions(list) when is_list(list) and list != [] and length(list) <= 10 do
    list
    |> Enum.with_index(1)
    |> Enum.reduce_while({:ok, []}, fn {q, n}, {:ok, acc} ->
      case question(q, n) do
        {:ok, q} -> {:cont, {:ok, acc ++ [q]}}
        error -> {:halt, error}
      end
    end)
  end

  defp questions(_), do: form(:count)

  defp question(%{} = q, n) do
    with {:ok, header} <- line(q["header"], 16, &form({:question, n, :header, &1})),
         {:ok, text} <- line(q["question"], 280, &form({:question, n, :question, &1})),
         {:ok, options} <- options(q["options"], n),
         {:ok, multi} <- flag(q["multi"], n) do
      {:ok, %Question{header: header, question: text, multi: multi, options: options}}
    end
  end

  defp question(_, n), do: form({:question, n, :shape})

  defp flag(nil, _), do: {:ok, false}
  defp flag(b, _) when is_boolean(b), do: {:ok, b}
  defp flag(_, n), do: form({:question, n, :multi})

  defp options(list, n) when is_list(list) and length(list) in 2..4 do
    result =
      list
      |> Enum.with_index()
      |> Enum.reduce_while({:ok, []}, fn {o, i}, {:ok, acc} ->
        case option(o, n, i) do
          {:ok, o} -> {:cont, {:ok, acc ++ [o]}}
          error -> {:halt, error}
        end
      end)

    case result do
      {:ok, opts} ->
        labels = Enum.map(opts, &String.downcase(&1.label))

        if length(Enum.uniq(labels)) == length(labels),
          do: {:ok, opts},
          else: form({:question, n, :labels})

      error ->
        error
    end
  end

  defp options(_, n), do: form({:question, n, :options})

  defp option(%{} = o, n, i) do
    with {:ok, label} <- line(o["label"], 60, &form({:option, n, :label, &1})),
         :ok <- not_card(label, n),
         {:ok, description} <- description(o["description"], n),
         {:ok, recommended} <- recommended(o["recommended"], i, n) do
      {:ok, %Option{label: label, description: description, recommended: recommended}}
    end
  end

  defp option(_, n, _), do: form({:option, n, :shape})

  defp not_card(label, n) do
    if String.downcase(label) in @card_words,
      do: form({:option, n, {:card_word, label}}),
      else: :ok
  end

  defp description(nil, _), do: {:ok, nil}
  defp description("", _), do: {:ok, nil}
  defp description(raw, n), do: line(raw, 140, &form({:option, n, :description, &1}))

  defp recommended(nil, _, _), do: {:ok, false}
  defp recommended(false, _, _), do: {:ok, false}
  defp recommended(true, 0, _), do: {:ok, true}
  defp recommended(true, _, n), do: form({:option, n, :recommended_first})
  defp recommended(_, _, n), do: form({:option, n, :recommended})

  # One line of plain text (`Aveline.Line`), or the refusal `refuse` makes of its reason.
  defp line(raw, max, refuse) when is_binary(raw) do
    case Aveline.Line.check(raw, max) do
      {:ok, words} -> {:ok, words}
      {:error, reason} -> refuse.(reason)
    end
  end

  defp line(_, _, refuse), do: refuse.(:not_words)

  @doc """
  A person's answers to a form's questions, one a question in order:
  `%{"skipped" => true}` or `%{"choices" => [label], "other" => text?}`
  (a single-select question: one choice or the other text, not both).
  `{:ok, answers}` (`[%Answer{}]`) or `{:error,
  reason}`. At least one question answered; the other text at most 500
  characters of plain text.
  """
  @spec check_answers(Form.t(), term()) :: {:ok, [Answer.t()]} | {:error, answers_refusal()}
  def check_answers(%Form{} = form, list) when is_list(list) do
    if length(list) != length(form.questions) do
      answers(:count)
    else
      result =
        form.questions
        |> Enum.zip(list)
        |> Enum.with_index(1)
        |> Enum.reduce_while({:ok, []}, fn {{q, a}, n}, {:ok, acc} ->
          case answer(q, a, n) do
            {:ok, a} -> {:cont, {:ok, acc ++ [a]}}
            error -> {:halt, error}
          end
        end)

      case result do
        {:ok, answers} ->
          if Enum.all?(answers, & &1.skipped),
            do: answers(:none),
            else: {:ok, answers}

        error ->
          error
      end
    end
  end

  def check_answers(_, _), do: answers(:shape)

  defp answers(reason), do: {:error, {:invalid, :answers, reason}}

  defp answer(_q, %{"skipped" => true}, _n), do: {:ok, %Answer{choices: [], other: nil, skipped: true}}

  defp answer(q, %{} = a, n) do
    choices = a["choices"] || []
    labels = Enum.map(q.options, & &1.label)

    with true <- is_list(choices) || answers({n, :choices}),
         true <- Enum.all?(choices, &(&1 in labels)) || answers({n, :unknown_choice}),
         {:ok, other} <- other(a["other"], n) do
      choices = Enum.uniq(choices)
      picked = length(choices) + if(other, do: 1, else: 0)

      cond do
        picked == 0 -> {:ok, %Answer{choices: [], other: nil, skipped: true}}
        not q.multi and picked > 1 -> answers({n, :one})
        true -> {:ok, %Answer{choices: choices, other: other, skipped: false}}
      end
    end
  end

  defp answer(_, _, n), do: answers({n, :shape})

  defp other(nil, _), do: {:ok, nil}

  # One line, so it can never pass for another line of the summary.
  defp other(raw, n) when is_binary(raw) do
    if String.trim(raw) == "",
      do: {:ok, nil},
      else: line(raw, 500, &answers({n, :other, &1}))
  end

  defp other(_, n), do: answers({n, :other, :not_words})

  # ---------- Words for a client that does not know forms ----------

  @doc "A form as plain words: the message's own text."
  @spec words(Form.t()) :: String.t()
  def words(%Form{intro: intro, questions: questions}) do
    head =
      intro ||
        "#{length(questions)} question#{if length(questions) == 1, do: "", else: "s"} from the agent"

    body =
      questions
      |> Enum.with_index(1)
      |> Enum.map(fn {q, n} ->
        "#{n}. #{q.header}: #{q.question} (#{Enum.map_join(q.options, " / ", & &1.label)})"
      end)

    Enum.join([head | body], "\n")
  end

  @doc "A form's answers as plain words: the answering message's own text."
  @spec answer_words(Form.t(), [Answer.t()]) :: String.t()
  def answer_words(%Form{} = form, answers) do
    lines =
      form.questions
      |> Enum.zip(answers)
      |> Enum.map(fn {q, a} -> q.header <> ": " <> answer_line(a) end)

    Enum.join(["Answered:" | lines], "\n")
  end

  @doc "One answer in words: the choices, the person's own words in quotes, or Skipped."
  @spec answer_line(Answer.t()) :: String.t()
  def answer_line(%Answer{skipped: true}), do: "Skipped"

  def answer_line(%Answer{} = a) do
    (a.choices ++ if(a.other, do: ["\"" <> a.other <> "\""], else: []))
    |> Enum.join(", ")
  end
end
