defmodule AvelineWeb.ErrorHTML do
  @moduledoc "A crash's HTML answer: the status's own words, nothing more."
  @spec render(String.t(), map()) :: String.t()
  def render(template, _assigns), do: Phoenix.Controller.status_message_from_template(template)
end
