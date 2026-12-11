defmodule AvelineWeb.ErrorJSON do
  @moduledoc "A crash's JSON answer, in the envelope's shape."
  @spec render(String.t(), map()) :: map()
  def render(template, _assigns) do
    %{ok: false, error: %{code: "server_error", message: Phoenix.Controller.status_message_from_template(template)}}
  end
end
