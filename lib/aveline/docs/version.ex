defmodule Aveline.Docs.Version do
  @moduledoc """
  One version of a doc as the doors and decisions see it (a row of `docs`,
  `Aveline.Docs.Store`): its address, words, tags and questions, whether
  it is the orientation or deleted, and who wrote it, when and why
  (`by`: `Aveline.Docs.Rules.by/5`). `latest` is the doc's current
  version number.
  """

  @enforce_keys [
    :id,
    :base_id,
    :version,
    :superseded,
    :slug,
    :title,
    :summary,
    :body,
    :tags,
    :orientation,
    :why,
    :by,
    :deleted,
    :at_ms,
    :latest,
    :questions
  ]
  defstruct @enforce_keys

  @type t :: %__MODULE__{
          id: integer(),
          base_id: integer(),
          version: pos_integer(),
          superseded: boolean(),
          slug: String.t(),
          title: String.t(),
          summary: String.t() | nil,
          body: String.t(),
          tags: [String.t()],
          orientation: boolean(),
          why: String.t(),
          by: map(),
          deleted: boolean(),
          at_ms: integer(),
          latest: pos_integer() | nil,
          questions: [String.t()]
        }
end
