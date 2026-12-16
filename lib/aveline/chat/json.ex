defmodule Aveline.Chat.Json do
  @moduledoc """
  Pure: data in, data out. The JSON every chat door speaks (lifted from
  the Workshop's `Workshop.Json`; the same envelope as
  `AvelineWeb.Envelope`):

      {"ok": true, ...fields}
      {"ok": false, "error": {"code": "...", "message": "..."}}

  A refusal that will pass with time (429) adds `retry_after_s` to the
  error. Objects keep the order their fields are written in, so an answer
  reads the same whichever node wrote it.

  An error here carries its sentence, and only a renderer makes one
  (`Aveline.Refusal` and each area's: `Aveline.Chat.Refusal`,
  `Aveline.Queries.Refusal`, `Aveline.Docs.Refusal`,
  `Aveline.Agents.Refusal`, `Aveline.Workspaces.MemberRefusal`,
  `Aveline.Workspaces.LogoRefusal`, `Aveline.Photos.Refusal`,
  `Aveline.Skills.Refusal`; the
  sign-in and workspace doors use `AvelineWeb.Envelope.explain/1`): every
  other module returns a reason (`test/aveline/refusal_tuples_test.exs`):

      {:not_found, message}                     404, code "not_found"
      {:invalid, code, message}                 422
      {:conflict, code, message}                409
      {:limited, code, message, retry_after_s}  429
      {:forbidden, code, message}               403: an agent at a door its kind
                                                may not use (never a stranger:
                                                they are told 404)
  """

  @type error ::
          {:not_found, String.t()}
          | {:invalid, String.t(), String.t()}
          | {:conflict, String.t(), String.t()}
          | {:conflict, String.t(), String.t(), [{String.t(), term()}]}
          | {:limited, String.t(), String.t(), pos_integer()}
          | {:forbidden, String.t(), String.t()}

  @type answer :: {:ok, String.t()} | {:error, error()}

  @doc "An object whose keys keep this order."
  @spec object([{String.t(), term()}]) :: Jason.OrderedObject.t()
  def object(fields), do: %Jason.OrderedObject{values: fields}

  @doc "A success envelope: `ok` plus the handler's own fields, as JSON text."
  @spec ok([{String.t(), term()}]) :: String.t()
  def ok(fields), do: Jason.encode!(object([{"ok", true} | fields]))

  @spec status(error()) :: pos_integer()
  def status({:not_found, _}), do: 404
  def status({:invalid, _, _}), do: 422
  def status({:conflict, _, _}), do: 409
  def status({:conflict, _, _, _}), do: 409
  def status({:limited, _, _, _}), do: 429
  def status({:forbidden, _, _}), do: 403

  @spec code(error()) :: String.t()
  def code({:not_found, _}), do: "not_found"
  def code({:invalid, code, _}), do: code
  def code({:conflict, code, _}), do: code
  def code({:conflict, code, _, _}), do: code
  def code({:limited, code, _, _}), do: code
  def code({:forbidden, code, _}), do: code

  @spec message(error()) :: String.t()
  def message({:not_found, m}), do: m
  def message({:invalid, _, m}), do: m
  def message({:conflict, _, m}), do: m
  def message({:conflict, _, m, _}), do: m
  def message({:limited, _, m, _}), do: m
  def message({:forbidden, _, m}), do: m

  @doc "How long until the same request could work, where the error says."
  @spec retry_after_s(error()) :: pos_integer() | nil
  def retry_after_s({:limited, _, _, s}), do: s
  def retry_after_s(_), do: nil

  @doc "The status and the body for a failure."
  @spec error(error()) :: {pos_integer(), String.t()}
  def error(err) do
    retry =
      case retry_after_s(err) do
        nil -> []
        s -> [{"retry_after_s", s}]
      end

    body =
      object([
        {"ok", false},
        {"error", object([{"code", code(err)}, {"message", message(err)} | retry ++ extra(err)])}
      ])

    {status(err), Jason.encode!(body)}
  end

  defp extra({:conflict, _, _, fields}), do: fields
  defp extra(_), do: []

  @doc "A JSON-encoded payload as plain maps (what a broadcast carries)."
  @spec plain(term()) :: term()
  def plain(term), do: term |> Jason.encode!() |> Jason.decode!()
end
