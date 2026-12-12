defmodule Aveline.Chat.Forms.Form do
  @moduledoc """
  Pure: data in, data out. Questions in the chat as decisions see them
  (`Aveline.Chat.Forms.Rules`): a form is an intro and its questions; a
  question a header, its words, whether it takes several answers, and its
  options; an answer the choices, the person's own words, or skipped.
  `check/1` makes one from an agent's body; `from_row/1` reads one back
  from its row (`Aveline.Chat.Forms.Store`). The question, option and
  answer structs encode as the JSON the row keeps.
  """

  defmodule Option do
    @moduledoc "One option of a question: its label, a description, and whether it is the recommended one (the first alone may be)."
    @derive {Jason.Encoder, only: [:label, :description, :recommended]}
    @enforce_keys [:label, :description, :recommended]
    defstruct @enforce_keys

    @type t :: %__MODULE__{label: String.t(), description: String.t() | nil, recommended: boolean()}
  end

  defmodule Question do
    @moduledoc "One question: a header, the question, whether several options may be chosen, two to four options."
    @derive {Jason.Encoder, only: [:header, :question, :multi, :options]}
    @enforce_keys [:header, :question, :multi, :options]
    defstruct @enforce_keys

    @type t :: %__MODULE__{
            header: String.t(),
            question: String.t(),
            multi: boolean(),
            options: [Aveline.Chat.Forms.Form.Option.t()]
          }
  end

  defmodule Answer do
    @moduledoc "A person's answer to one question: the options chosen and their own words, or skipped."
    @derive {Jason.Encoder, only: [:choices, :other, :skipped]}
    @enforce_keys [:choices, :other, :skipped]
    defstruct @enforce_keys

    @type t :: %__MODULE__{choices: [String.t()], other: String.t() | nil, skipped: boolean()}
  end

  @enforce_keys [:intro, :questions]
  defstruct @enforce_keys

  @type t :: %__MODULE__{intro: String.t() | nil, questions: [Question.t()]}

  @doc "A form's row (`Aveline.Chat.Forms.Store.get/2`) as the form it asked."
  @spec from_row(map()) :: t()
  def from_row(%{intro: intro, questions: questions}) do
    %__MODULE__{
      intro: intro,
      questions:
        Enum.map(questions, fn q ->
          %Question{
            header: q.header,
            question: q.question,
            multi: q.multi,
            options:
              Enum.map(q.options, fn o ->
                %Option{label: o.label, description: o.description, recommended: o.recommended}
              end)
          }
        end)
    }
  end
end
