defmodule Aveline.Chat.Forms.Store do
  @moduledoc """
  The rows of questions in the chat (lifted from the Workshop's
  `Workshop.Forms`; the rules are `Aveline.Chat.Forms.Rules`). Every
  statement is scoped to the workspace. A form rides on an agent's text
  message; its answer is a person's text message; neither is ever an
  approval.
  """

  alias Aveline.Chat.Forms.Rules
  alias Aveline.Chat.{Scope, Store}
  alias Aveline.Repo

  @now "(now() AT TIME ZONE 'UTC')"

  @doc """
  Post a form: in one transaction, holding the thread's transaction lock,
  the open forms counted (`{:error, :full}` at the most), the message
  posted (`post`) and the form made, so a failure anywhere leaves neither.
  `{:ok, form, message}`.
  """
  @spec ask(Scope.t(), integer(), map(), (-> {:ok, map()} | {:error, term()})) ::
          {:ok, map(), map()} | {:error, term()}
  def ask(scope, thread_id, form, post) do
    Repo.transaction(fn ->
      Repo.query!("SELECT pg_advisory_xact_lock($1)", [:erlang.phash2({:aveline_forms, scope.workspace_id, thread_id})])

      if open_count(scope, thread_id) >= Rules.max_open(), do: Repo.rollback(:full)

      case post.() do
        {:ok, message} -> {create(scope, thread_id, message.id, form), message}
        {:error, e} -> Repo.rollback(e)
      end
    end)
    |> case do
      {:ok, {made, message}} -> {:ok, made, message}
      error -> error
    end
  end

  @doc "A new open form on a message. Answers the form."
  @spec create(Scope.t(), integer(), integer(), map()) :: map()
  def create(scope, thread_id, message_id, %{intro: intro, questions: questions}) do
    [[id]] =
      Store.run!(
        scope,
        "INSERT INTO forms (workspace_id, thread_id, message_id, intro, questions, inserted_at) " <>
          "VALUES ($W, $1, $2, $3, $4, #{@now}) RETURNING id",
        [thread_id, message_id, intro, questions]
      ).rows

    get(scope, id)
  end

  @doc "How many open forms a thread holds."
  @spec open_count(Scope.t(), integer()) :: non_neg_integer()
  def open_count(scope, thread_id) do
    [[n]] =
      Store.run!(
        scope,
        "SELECT count(*) FROM forms WHERE workspace_id = $W AND thread_id = $1 AND state = 'open'",
        [thread_id]
      ).rows

    n
  end

  @cols "f.id, f.thread_id, f.message_id, f.intro, f.questions, f.state, f.answer_message_id, f.answers, " <>
          "(extract(epoch from f.answered_at) * 1000)::bigint, " <>
          "(SELECT u.username FROM messages m JOIN users u ON u.id = m.user_id " <>
          "WHERE m.workspace_id = f.workspace_id AND m.id = f.answer_message_id), " <>
          "(SELECT m.author_role FROM messages m WHERE m.workspace_id = f.workspace_id AND m.id = f.answer_message_id), " <>
          "(SELECT m.user_id::text FROM messages m WHERE m.workspace_id = f.workspace_id AND m.id = f.answer_message_id)"

  @doc "A form of the workspace by id, or nil."
  @spec get(Scope.t(), integer()) :: map() | nil
  def get(scope, id) do
    Store.run!(scope, "SELECT #{@cols} FROM forms f WHERE f.workspace_id = $W AND f.id = $1", [id]).rows
    |> Enum.map(&row/1)
    |> List.first()
  end

  @doc "The forms on these messages, as asked (`message_id`) or as answered (`answer_message_id`)."
  @spec of_messages(Scope.t(), [integer()]) :: [map()]
  def of_messages(_scope, []), do: []

  def of_messages(scope, ids) do
    Store.run!(
      scope,
      "SELECT #{@cols} FROM forms f WHERE f.workspace_id = $W " <>
        "AND (f.message_id = ANY($1) OR f.answer_message_id = ANY($1))",
      [ids]
    ).rows
    |> Enum.map(&row/1)
  end

  defp row([id, thread_id, message_id, intro, questions, state, answer_id, answers, answered_ms, by, role, by_id]) do
    %{
      id: id,
      thread_id: thread_id,
      message_id: message_id,
      intro: intro,
      questions: Enum.map(decode(questions), &question_row/1),
      state: state,
      answer_message_id: answer_id,
      answers: if(answers, do: Enum.map(decode(answers), &answer_row/1)),
      answered_ms: answered_ms,
      answered_by: by && %{name: by, role: role, id: by_id}
    }
  end

  defp decode(v) when is_binary(v), do: Jason.decode!(v)
  defp decode(v), do: v

  defp question_row(q) do
    %{
      header: q["header"],
      question: q["question"],
      multi: q["multi"] == true,
      options:
        Enum.map(q["options"], fn o ->
          %{label: o["label"], description: o["description"], recommended: o["recommended"] == true}
        end)
    }
  end

  defp answer_row(a), do: %{choices: a["choices"] || [], other: a["other"], skipped: a["skipped"] == true}

  @doc """
  Answer an open form: in one transaction, the form locked and still open
  (`{:error, :closed}` otherwise), `post` run, and the form marked
  answered. `{:ok, form, message}`.
  """
  @spec record_answer(Scope.t(), integer(), [map()], (-> {:ok, map()} | {:error, term()})) ::
          {:ok, map(), map()} | {:error, term()}
  def record_answer(scope, form_id, answers, post) do
    Repo.transaction(fn ->
      case Store.run!(scope, "SELECT state FROM forms WHERE workspace_id = $W AND id = $1 FOR UPDATE", [form_id]).rows do
        [["open"]] ->
          case post.() do
            {:ok, message} ->
              Store.run!(
                scope,
                "UPDATE forms SET state = 'answered', answers = $2, answer_message_id = $3, " <>
                  "answered_at = #{@now} WHERE workspace_id = $W AND id = $1",
                [form_id, answers, message.id]
              )

              {get(scope, form_id), message}

            {:error, e} ->
              Repo.rollback(e)
          end

        [[_]] ->
          Repo.rollback(:closed)

        [] ->
          Repo.rollback(:not_found)
      end
    end)
    |> case do
      {:ok, {form, message}} -> {:ok, form, message}
      error -> error
    end
  end

  @doc "Withdraw an open form. `:ok`, or `{:error, :closed}`."
  @spec withdraw(Scope.t(), integer()) :: :ok | {:error, :closed}
  def withdraw(scope, form_id) do
    case Store.run!(
           scope,
           "UPDATE forms SET state = 'withdrawn', withdrawn_at = #{@now} WHERE workspace_id = $W AND id = $1 AND state = 'open'",
           [form_id]
         ).num_rows do
      1 -> :ok
      _ -> {:error, :closed}
    end
  end
end
